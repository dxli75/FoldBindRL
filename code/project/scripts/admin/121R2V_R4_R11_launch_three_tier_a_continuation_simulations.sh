#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r4_r11_tier_a_continuation.py"
PID_FILE="$OUT/121R2V_R4_R11.pid"
NOHUP_LOG="$OUT/121R2V_R4_R11.nohup"
SUMMARY="$OUT/121R2V_R4_R11_LAUNCH_SUMMARY.txt"

cd "$PROJECT"

cat >"$RUNNER" <<'PY'
from __future__ import annotations
import json, os, sys
from pathlib import Path
import numpy as np

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import collate_packing_policy_value_inputs
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree, snapshot_tree
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

CHECKPOINT_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
SCHEDULE_SHA="650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae"

def main():
    project=Path(os.environ["PROJECT"]);out=Path("/tmp/a_x")
    receipt=json.loads((out/"121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json").read_text())
    preflight=json.loads((out/"121R2V_R4_R10_lossless_restore_preflight.json").read_text())
    if receipt.get("status")!="PASS" or preflight.get("status")!="PASS":raise RuntimeError("R9/R10 authority is not PASS")
    cfg=json.loads((project/"configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json").read_text());a=cfg["artifacts"];pc=cfg["on_demand_packing"]
    source_path=project/a["context"];verified_path=project/"cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
    source=json.loads(source_path.read_text());contexts={str(x["context_id"]):x for x in source["contexts"]};statics={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}
    resolver=StaticGeometryResolver(project_root=project,context_artifact=source_path,verified_context_artifact=verified_path,field_artifact=project/a["field"],scaffold_root=project/a["scaffold_root"],receptor_path=pc["receptor"])
    packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=source_path,verified_context_artifact=verified_path,index_artifact=pc["rotamer_index_artifact"],geometry_audit_artifact=pc["geometry_audit"],config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,cumulative_probability=.995))
    # Reuse the exact R7 native initial-sample builder; it is the audited Generation-4 tensor authority.
    import importlib.util
    r7_path=project/"scripts/diagnostics/run_r2v_r4_r7_native_tier_a_gpu_canary.py"
    spec=importlib.util.spec_from_file_location("r7_native",r7_path);r7=importlib.util.module_from_spec(spec);spec.loader.exec_module(r7)
    manifest=json.loads((project/"cache/generation4_policy_value_model_inputs/0018686d0b98306a4f11163022ca0736c1b81a4624de39f520a4d63ff0bb7b17.json").read_text())
    # R7 exposes no public sample factory, so consume its persisted, fingerprint-bound initial samples.
    sample_path=out/"121R2V_R4_R11_initial_samples.pt"
    if not sample_path.exists():
        raise RuntimeError("R11 initial sample bundle absent; run the R11 sample materialization companion")
    import torch
    samples=torch.load(sample_path,map_location="cpu",weights_only=False)
    sample_by_root={str(x.base.root_id):x for x in samples}
    if len(sample_by_root)!=4:raise RuntimeError("R11 initial sample inventory differs")
    trees=[]
    for row in receipt["snapshots"]:
        doc=json.loads(Path(row["rebound_snapshot_path"]).read_text());cid=str(doc["context_id"]);ctx=contexts[cid];static=statics[str(ctx["scaffold_static_id"])];root_row=next(x for x in doc["nodes"] if x["parent_node_id"] is None)
        state={"context_id":cid,"sequence":str(root_row["sequence"]),"mutation_history":[list(x) for x in root_row["mutation_history"]],"remaining_budget":int(root_row["remaining_budget"]),"viable_packing_fingerprints":list(root_row["viable_packing_fingerprints"]),"rotamer_assignments":[list(x) for x in root_row["rotamer_assignments"]]}
        task={"task_id":str(doc["task_id"]),"root_id":str(doc["root_id"]),"context_id":cid,"scaffold_id":str(static["scaffold_id"]),"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0};root={"root_id":str(doc["root_id"]),"parent_sequence":str(root_row["sequence"]),"initial_mcts_state":state}
        tree=restore_tree(doc,task=task,root_record=root,verified_context={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]},expected_search_workplan_sha256=SCHEDULE_SHA,expected_checkpoint_sha256=CHECKPOINT_SHA,packing_provider=packing,static_geometry=resolver.resolve(cid));trees.append(tree)
    model=load_production_policy_value_provider(project/f"checkpoints/mcts_policy_value/{CHECKPOINT_SHA}.pt",device="cuda:0");encoder=DynamicPackingSampleEncoder(on_demand_mode=True)
    before={str(t.task["root_id"]):(t.root.visits,t.total_leaf_backup_count) for t in trees}
    for _ in range(3):
        pending=[];immediate=[]
        for tree in trees:
            leaf,path=tree.select_leaf();sample=encoder.encode(initial_sample=sample_by_root[str(tree.task["root_id"])],parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=leaf,initial_budget=4)
            if sample is None:
                value=leaf.cached_value if leaf.cached_value is not None else float(tree.task["known_root_value_target"]);immediate.append((tree,path,value))
            else:pending.append((tree,leaf,path,sample))
        for tree,path,value in immediate:tree.backup(path,float(value),source="INHERITED_TERMINAL_FALLBACK")
        if pending:
            batch=collate_packing_policy_value_inputs([x[3] for x in pending]);pred=model.predict(batch);policies=pred["policy_probability"].detach().cpu().numpy();values=pred["value"].detach().cpu().tolist()
            for (tree,leaf,path,sample),policy,value in zip(pending,policies,values,strict=True):leaf.cached_value=float(value);tree.expand(leaf,policy,inference_sample=sample,inference_value=float(value));tree.backup(path,float(value),source="NEURAL_FORWARD")
    store=project/"cache/generation4_resumable_puct_tree_snapshots";store.mkdir(parents=True,exist_ok=True);rows=[]
    for tree in trees:
        root_id=str(tree.task["root_id"]);bv,bb=before[root_id]
        if tree.root.visits-bv!=3 or tree.total_leaf_backup_count-bb!=3 or tree.root.visits!=4 or tree.total_leaf_backup_count!=4:raise RuntimeError(f"continuation ledger differs:{root_id}")
        snap=snapshot_tree(tree=tree,target_id="pdl1_generic_v1",cycle_id="generation4",run_id="121R2V",wave_index=0,search_workplan_sha256=SCHEDULE_SHA,checkpoint_sha256=CHECKPOINT_SHA);path=store/f"{snap['snapshot_fingerprint']}.json";path.write_text(json.dumps(snap,sort_keys=True,separators=(",",":"))+"\n");rows.append({"root_id":root_id,"snapshot_path":str(path),"snapshot_fingerprint":snap["snapshot_fingerprint"],"root_visits":4,"total_backups":4,"node_count":len(tree.nodes)})
    packing.close();result={"status":"PASS","contract":"stage121r2v-r4-r11-tier-a-three-simulation-continuation-v1","tree_count":4,"added_simulation_count_per_tree":3,"final_simulation_count_per_tree":4,"total_added_simulation_count":12,"snapshots":rows,"terminal_evaluation_executed":False,"native_backup_executed":False,"replay_built":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2V_R5_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS"};(out/"121R2V_R4_R11_tier_a_continuation.json").write_text(json.dumps(result,sort_keys=True)+"\n");(out/"121R2V_R4_R11_SUMMARY.txt").write_text("STAGE_121R2V_R4_R11_STATUS=PASS\nTIER_A_CONTINUATION_COMPLETE=true\nTREE_COUNT=4\nADDED_SIMULATIONS_PER_TREE=3\nFINAL_SIMULATIONS_PER_TREE=4\nTOTAL_ADDED_SIMULATION_COUNT=12\nTERMINAL_EVALUATION_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R2V_R5_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS\n")
if __name__=="__main__":main()
PY

"$PYTHON" -m py_compile "$RUNNER"

# Materialize the exact four R7 Generation-4 native samples without rerunning search.
MATERIALIZER="$PROJECT/scripts/diagnostics/materialize_r2v_r4_r11_initial_samples.py"
cp "$PROJECT/scripts/diagnostics/run_r2v_r4_r7_native_tier_a_gpu_canary.py" "$MATERIALIZER"
"$PYTHON" - "$MATERIALIZER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
s=s.replace('for record in query["records"][:2]:','for record in query["records"]:')
anchor='batch=collate_packing_policy_value_inputs(samples);out=model.predict(batch);policies=out["policy_probability"].detach().cpu().numpy();values=out["value"].detach().cpu().tolist();snaps=[]'
replacement='import torch; torch.save(samples, a.output); packing.close(); return'
if anchor not in s: raise RuntimeError('R7 sample materialization anchor absent')
p.write_text(s.replace(anchor,replacement))
PY
"$PYTHON" -m py_compile "$MATERIALIZER"
"$PYTHON" - "$PROJECT" "$OUT" "$MATERIALIZER" <<'PY'
import json,os,subprocess,sys
from pathlib import Path
p=Path(sys.argv[1]);out=Path(sys.argv[2]);runner=Path(sys.argv[3]);cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];pc=cfg['on_demand_packing']
records=[]
for name in ('121R2V_R4_R7_batch0.json','121R2V_R4_R7_batch1.json'):records.extend(json.loads((out/name).read_text())['records'])
q=out/'121R2V_R4_R11_all_tier_a_records.json';q.write_text(json.dumps({'records':records})+'\n')
cmd=[os.environ['PYTHON'],str(runner),'--project',str(p),'--source',str(p/a['context']),'--queryable',str(q),'--verified',str(p/'cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json'),'--mask',str(p/'cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json'),'--field',str(p/a['field']),'--scaffold',str(p/a['scaffold_root']),'--receptor',pc['receptor'],'--index',pc['rotamer_index_artifact'],'--audit',pc['geometry_audit'],'--checkpoint',str(p/'checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt'),'--native_feature',str(p/'cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json'),'--output',str(out/'121R2V_R4_R11_initial_samples.pt')]
r=subprocess.run(cmd,env={**os.environ,'CUDA_VISIBLE_DEVICES':'3'},text=True,capture_output=True)
if r.returncode: raise RuntimeError(r.stderr)
PY

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 \
  "$PYTHON" "$RUNNER" >"$NOHUP_LOG" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

cat >"$SUMMARY" <<EOF
STAGE_121R2V_R4_R11_LAUNCH_STATUS=PASS
BACKGROUND_TIER_A_CONTINUATION_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
TREE_COUNT=4
ADDED_SIMULATIONS_PER_TREE=3
EXPECTED_FINAL_SIMULATIONS_PER_TREE=4
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$SUMMARY"
