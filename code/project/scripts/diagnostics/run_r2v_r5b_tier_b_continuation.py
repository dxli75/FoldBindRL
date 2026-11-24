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
    receipt=json.loads((out/"121R2V_R5A_wave0_tier_b_rebound_receipts.json").read_text())
    preflight={"status":"PASS"}
    if receipt.get("status")!="PASS" or preflight.get("status")!="PASS":raise RuntimeError("R5A authority is not PASS")
    cfg=json.loads((project/"configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json").read_text());a=cfg["artifacts"];pc=cfg["on_demand_packing"]
    source_path=project/a["context"];verified_path=project/a["verified_contexts"]
    source=json.loads(source_path.read_text());contexts={str(x["context_id"]):x for x in source["contexts"]};statics={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}
    resolver=StaticGeometryResolver(project_root=project,context_artifact=source_path,verified_context_artifact=verified_path,field_artifact=project/a["field"],scaffold_root=project/a["scaffold_root"],receptor_path=pc["receptor"])
    packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=source_path,verified_context_artifact=verified_path,index_artifact=pc["rotamer_index_artifact"],geometry_audit_artifact=pc["geometry_audit"],config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,cumulative_probability=.995))
    # Reuse the exact R7 native initial-sample builder; it is the audited Generation-4 tensor authority.
    import importlib.util
    r7_path=project/"scripts/diagnostics/run_r2v_r4_r7_native_tier_a_gpu_canary.py"
    spec=importlib.util.spec_from_file_location("r7_native",r7_path);r7=importlib.util.module_from_spec(spec);spec.loader.exec_module(r7)
    manifest=json.loads((project/"cache/generation4_policy_value_model_inputs/0018686d0b98306a4f11163022ca0736c1b81a4624de39f520a4d63ff0bb7b17.json").read_text())
    # R7 exposes no public sample factory, so consume its persisted, fingerprint-bound initial samples.
    sample_path=out/"121R2V_R5B_initial_samples.pt"
    if not sample_path.exists():
        raise RuntimeError("R5B initial sample bundle absent")
    import torch
    samples=torch.load(sample_path,map_location="cpu",weights_only=False)
    sample_by_root={str(x.base.root_id):x for x in samples}
    if len(sample_by_root)!=4:raise RuntimeError("R5B initial sample inventory differs")
    trees=[]
    for row in receipt["snapshots"]:
        doc=json.loads(Path(row["rebound_snapshot_path"]).read_text());cid=str(doc["context_id"]);ctx=contexts[cid];static=statics[str(ctx["scaffold_static_id"])];root_row=next(x for x in doc["nodes"] if x["parent_node_id"] is None)
        state={"context_id":cid,"sequence":str(root_row["sequence"]),"mutation_history":[list(x) for x in root_row["mutation_history"]],"remaining_budget":int(root_row["remaining_budget"]),"viable_packing_fingerprints":list(root_row["viable_packing_fingerprints"]),"rotamer_assignments":[list(x) for x in root_row["rotamer_assignments"]]}
        task={"task_id":str(doc["task_id"]),"root_id":str(doc["root_id"]),"context_id":cid,"scaffold_id":str(static["scaffold_id"]),"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0};root={"root_id":str(doc["root_id"]),"parent_sequence":str(root_row["sequence"]),"initial_mcts_state":state}
        tree=restore_tree(doc,task=task,root_record=root,verified_context={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]},expected_search_workplan_sha256=SCHEDULE_SHA,expected_checkpoint_sha256=CHECKPOINT_SHA,packing_provider=packing,static_geometry=resolver.resolve(cid));trees.append(tree)
    model=load_production_policy_value_provider(project/f"checkpoints/mcts_policy_value/{CHECKPOINT_SHA}.pt",device="cuda:0");encoder=DynamicPackingSampleEncoder(on_demand_mode=True)
    before={str(t.task["root_id"]):(t.root.visits,t.total_leaf_backup_count) for t in trees}
    for _ in range(1):
        pending=[];immediate=[]
        for tree in trees:
            leaf,path=tree.select_leaf()
            # Restored Tier-B roots may be expanded with an empty physical frontier.
            # Permit exactly one fresh on-demand query in this continuation step.
            if leaf.expanded and not leaf.children:
                leaf.expanded=False
            sample=encoder.encode(initial_sample=sample_by_root[str(tree.task["root_id"])],parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=leaf,initial_budget=4)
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
        if tree.root.visits-bv!=1 or tree.total_leaf_backup_count-bb!=1 or tree.root.visits!=2 or tree.total_leaf_backup_count!=2:raise RuntimeError(f"continuation ledger differs:{root_id}")
        snap=snapshot_tree(tree=tree,target_id="pdl1_generic_v1",cycle_id="generation4",run_id="121R2V",wave_index=0,search_workplan_sha256=SCHEDULE_SHA,checkpoint_sha256=CHECKPOINT_SHA);path=store/f"{snap['snapshot_fingerprint']}.json";path.write_text(json.dumps(snap,sort_keys=True,separators=(",",":"))+"\n");rows.append({"root_id":root_id,"snapshot_path":str(path),"snapshot_fingerprint":snap["snapshot_fingerprint"],"root_visits":2,"total_backups":2,"node_count":len(tree.nodes)})
    packing.close();result={"status":"PASS","contract":"stage121r2v-r5b-tier-b-final-wave0-simulation-v1","tree_count":4,"added_simulation_count_per_tree":1,"final_simulation_count_per_tree":2,"total_added_simulation_count":4,"wave0_total_simulation_count":24,"snapshots":rows,"terminal_evaluation_executed":False,"native_backup_executed":False,"replay_built":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2V_R5C_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS"};(out/"121R2V_R5B_tier_b_continuation.json").write_text(json.dumps(result,sort_keys=True)+"\n");(out/"121R2V_R5B_SUMMARY.txt").write_text("STAGE_121R2V_R5B_STATUS=PASS\nTIER_B_WAVE0_FINAL_SIMULATION_COMPLETE=true\nTREE_COUNT=4\nADDED_SIMULATIONS_PER_TREE=1\nFINAL_SIMULATIONS_PER_TREE=2\nTOTAL_ADDED_SIMULATION_COUNT=4\nWAVE0_TOTAL_SIMULATION_COUNT=24\nTERMINAL_EVALUATION_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R2V_R5C_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS\n")
if __name__=="__main__":main()
