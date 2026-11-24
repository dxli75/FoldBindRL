#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SOURCE="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
QUERYABLE="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
POINTER="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
PROVIDER="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
RUNNER="$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"
LAUNCHER="$PROJECT/scripts/run/launch_r2s_mixed_tier_gpu_canary.sh"
SUMMARY="$TMP_ROOT/121R2S_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2S_patch_queryable_provider_and_launch_mixed_tier_gpu_canary.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2s_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP" "$(dirname "$RUNNER")" "$(dirname "$LAUNCHER")"
: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2S_LAUNCH_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "ROLLBACK_APPLIED=false";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$SOURCE" "$QUERYABLE" "$VERIFIED" "$MASK" "$CONFIG" "$POINTER" "$PROVIDER";do test -f "$p"||fail 148 "MISSING:$p";done
cp -a "$PROVIDER" "$BACKUP/"

# Permit a Generation-4 source context to be queried directly.  This only
# resolves geometry documents; evaluate() still performs the complete BBDep,
# atom-level geometry and simultaneous-packing decision.
"$PYTHON" - "$PROVIDER" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding="utf-8")
old='''        verified = self._verified.get(request.context_id)\n        if verified is None:\n            raise OnDemandRotamerPackingError("request does not reference a verified context")\n        source_id = str(verified.get("source_context_id", ""))\n        source = self._sources.get(source_id)\n'''
new='''        verified = self._verified.get(request.context_id)\n        if verified is None:\n            source = self._sources.get(request.context_id)\n            if source is None:\n                raise OnDemandRotamerPackingError("request references neither a verified nor source context")\n            source_id = request.context_id\n            verified = {\n                "context_id": request.context_id,\n                "source_context_id": request.context_id,\n                "packing_alternatives": [],\n                "runtime_queryable_only": True,\n            }\n        else:\n            source_id = str(verified.get("source_context_id", ""))\n            source = self._sources.get(source_id)\n'''
if new in s: print("QUERYABLE_SOURCE_CONTEXT_PROVIDER_PATCH=ALREADY_PRESENT")
elif old in s: p.write_text(s.replace(old,new,1),encoding="utf-8");print("QUERYABLE_SOURCE_CONTEXT_PROVIDER_PATCH=PASS")
else: raise RuntimeError("provider document-resolution anchor differs")
PY
"$PYTHON" -m py_compile "$PROVIDER" >>"$LOG" 2>&1 || fail 148 "PROVIDER_SYNTAX_FAILED"

cat >"$RUNNER" <<'PY'
from __future__ import annotations
import argparse,hashlib,json,sys
from pathlib import Path
import numpy as np
from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample,collate_packing_policy_value_inputs
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.pose.rigid_transform import Matrix3,RigidTransform
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

AA="ACDEFGHIKLMNPQRSTVWY"
def digest(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def ca_positions(structure,chain):
 out=[]
 for residue in structure.first_model[chain].get_residues():
  if "CA" in residue: out.append(Vector3(*(float(x) for x in residue["CA"].coord)))
 return tuple(out)
def main():
 p=argparse.ArgumentParser();
 for x in ("project","source","queryable","verified","mask","field","scaffold","receptor","index","audit","checkpoint","output"):p.add_argument("--"+x,required=True)
 a=p.parse_args(); project=Path(a.project); source=json.load(open(a.source)); query=json.load(open(a.queryable)); masks=json.load(open(a.mask))
 contexts={str(x["context_id"]):x for x in source["contexts"]}; statics={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}; mask_by={str(x["context_id"]):x for x in masks["records"]}
 field=FieldCache(Path(a.field).parent).load(Path(a.field).stem)
 anchors=[{"interaction_kind":x.interaction_kind.value,"partner_amino_acids":list(x.partner_amino_acids),"position":list(x.position.as_tuple()),"direction":list(x.direction.as_tuple()) if x.direction else None,"weight":x.weight,"distance_tolerance":x.distance_tolerance,"angular_tolerance_degrees":x.angular_tolerance_degrees} for x in field.anchors]
 resolver=StaticGeometryResolver(project_root=project,context_artifact=a.source,verified_context_artifact=a.verified,field_artifact=a.field,scaffold_root=a.scaffold,receptor_path=a.receptor)
 packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=a.source,verified_context_artifact=a.verified,index_artifact=a.index,geometry_audit_artifact=a.audit,config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=16,cumulative_probability=.99))
 model=load_production_policy_value_provider(a.checkpoint,device="cuda:0"); loader=StructureLoader(); encoder=PolicyValueInputEncoder(); cache={}; samples=[];trees=[]
 for record in query["records"][:2]:
  cid=str(record["context_id"]); ctx=contexts[cid]; static=statics[str(ctx["scaffold_static_id"])]; sid=str(static["scaffold_id"]); seq=str(record["initial_sequence"])
  if sid not in cache:
   path=(Path(a.scaffold)/str(static["relative_path"])).resolve()
   if sha256_file(path)!=str(static["structure_sha256"]):raise RuntimeError("scaffold identity differs")
   cache[sid]=ca_positions(loader.load(path),str(static["chain_id"]))
  rigid=ctx["rigid_body_transform"]; transform=RigidTransform(Matrix3(tuple(tuple(float(v) for v in r) for r in rigid["rotation"])),Vector3(*(float(v) for v in rigid["translation"])))
  coords=[list(transform.apply_position(v).as_tuple()) for v in cache[sid]]; qmask=np.asarray(record["unknown_queryable_action_mask"],dtype=np.bool_)
  base=encoder.encode(sequence=seq,parent_sequence=seq,residue_roles=static["residue_roles"],legal_action_mask=static["legal_action_mask"],interaction_opportunity=ctx["interaction_opportunity"],binder_coordinates=coords,target_anchors=anchors,rotation=rigid["rotation"],translation=rigid["translation"],interface_separation=float(ctx["interface_separation"]),minimum_distance=float(ctx["minimum_distance"]),contacting_scaffold_atom_count=int(ctx["contacting_scaffold_atom_count"]),normalized_coarse_score=float(ctx["normalized_coarse_score"]),remaining_budget=4,initial_budget=4,mutation_history=[])
  qmask &= base.legal_action_mask
  if not qmask.any():raise RuntimeError("Tier B sample has no topology-and-geometry queryable action")
  zeros4=np.zeros((*qmask.shape,4),dtype=np.float32); zeros7=np.zeros((7,),dtype=np.float32); pfp=digest({"contract":"unknown-queryable-packing-feature-v1","context_id":cid,"sequence":seq})
  root_id=str(record["portfolio_root_id"]); sample=PackingAwarePolicyValueSample(base=PolicyValueSample(root_id,cid,sid,str(ctx["pose_id"]),base),packing_action_mask=np.zeros_like(qmask),packing_action_features=zeros4,packing_state_features=zeros7,packing_feature_fingerprint=pfp,proposal_action_mask=qmask,packing_features_current=False,policy_action_view_fingerprint=str(record["unknown_queryable_action_mask_fingerprint"]));samples.append(sample)
  state={"context_id":cid,"sequence":seq,"mutation_history":[],"remaining_budget":4,"viable_packing_fingerprints":[],"rotamer_assignments":[]};task={"task_id":digest({"root_id":root_id,"context_id":cid}),"root_id":root_id,"context_id":cid,"scaffold_id":sid,"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0};root={"root_id":root_id,"parent_sequence":seq,"initial_mcts_state":state}
  trees.append(PackingPUCTTree(task=task,root_record=root,verified_context={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]},maximum_branching=4,c_puct=2.5,packing_provider=packing,static_geometry=resolver.resolve(cid),maximum_on_demand_proposals=16,geometry_designable_positions=tuple(int(x) for x in mask_by[cid]["designable_interface_positions"]),geometry_design_mask_sha256=Path(a.mask).stem))
 batch=collate_packing_policy_value_inputs(samples);out=model.predict(batch);policies=out["policy_probability"].detach().cpu().numpy();values=out["value"].detach().cpu().tolist();snaps=[]
 for tree,sample,policy,value in zip(trees,samples,policies,values,strict=True):
  tree.root.cached_value=float(value);tree.expand(tree.root,policy,inference_sample=sample,inference_value=float(value));tree.backup((tree.root,),float(value),source="NEURAL_FORWARD");snaps.append(snapshot_tree(tree=tree,target_id="pdl1_generic_v1",cycle_id="generation4",run_id="121R2S",wave_index=0,search_workplan_sha256="0"*64,checkpoint_sha256=Path(a.checkpoint).stem))
 result={"status":"PASS","contract":"generation4-mixed-tier-gpu-canary-v1","tier_b_tree_count":2,"gpu_forward_count":2,"simulation_count":2,"on_demand_request_count":sum(t.on_demand_request_count for t in trees),"feasible_action_count":sum(t.on_demand_feasible_count for t in trees),"rejection_count":sum(t.on_demand_rejection_count for t in trees),"child_count":sum(len(t.root.children) for t in trees),"snapshot_count":len(snaps),"unknown_action_is_negative":False,"model_features_fabricated":False,"terminal_evaluation_executed":False,"replay_built":False,"training_resumed":False,"snapshots":snaps}
 Path(a.output).write_text(json.dumps(result,sort_keys=True)+"\n");print(json.dumps({k:v for k,v in result.items() if k!="snapshots"},sort_keys=True));packing.close()
if __name__=="__main__":main()
PY
"$PYTHON" -m py_compile "$RUNNER" >>"$LOG" 2>&1 || fail 148 "CANARY_RUNNER_SYNTAX_FAILED"

CHECKPOINT_SHA="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$POINTER")"
CHECKPOINT="$(find "$PROJECT/checkpoints" -type f -name "$CHECKPOINT_SHA.pt" -print -quit)";test -f "$CHECKPOINT"||fail 148 "ACTIVE_CHECKPOINT_MISSING"
mapfile -t V < <("$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]);c=json.load(open(sys.argv[2]));q=lambda v:str((pathlib.Path(v) if pathlib.Path(v).is_absolute() else p/v).resolve())
for v in (c["artifacts"]["field"],c["artifacts"]["scaffold_root"],c["on_demand_packing"]["rotamer_index_artifact"],c["on_demand_packing"]["geometry_audit"],c["on_demand_packing"]["receptor"]):print(q(v))
PY
)
test "${#V[@]}" -eq 5||fail 148 "RUNTIME_ASSET_RESOLUTION_FAILED"
cat >"$LAUNCHER" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
FREE=$(nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits -i 3|head -n1|tr -d ' ')
RESULT=/tmp/a_x/121R2S_mixed_tier_gpu_canary.json; STDERR=/tmp/a_x/121R2S_mixed_tier_gpu_canary.stderr; SUMMARY=/tmp/a_x/121R2S_SUMMARY.txt
if [ -z "$FREE" ]||[ "$FREE" -lt 4096 ];then printf 'STAGE_121R2S_STATUS=FAIL\nREASON=GPU3_FREE_MEMORY_BELOW_4096_MIB\n' >"$SUMMARY";exit 148;fi
CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" --project "$PROJECT" --source "$SOURCE" --queryable "$QUERYABLE" --verified "$VERIFIED" --mask "$MASK" --field "$FIELD" --scaffold "$SCAFFOLD" --receptor "$RECEPTOR" --index "$INDEX" --audit "$AUDIT" --checkpoint "$CHECKPOINT" --output "$RESULT" > /tmp/a_x/121R2S_mixed_tier_gpu_canary.nohup.result 2>"$STDERR";RC=$?
"$PYTHON" - "$RESULT" "$SUMMARY" "$RC" <<'PY'
import json,sys
from pathlib import Path
try:v=json.load(open(sys.argv[1]))
except Exception as e:v={"status":"FAIL","reason":str(e)}
ok=int(sys.argv[3])==0 and v.get("status")=="PASS";lines=[f"STAGE_121R2S_STATUS={'PASS' if ok else 'FAIL'}","MIXED_TIER_GPU_CANARY_COMPLETE="+str(ok).lower(),f"TIER_B_TREE_COUNT={v.get('tier_b_tree_count',0)}",f"GPU_FORWARD_COUNT={v.get('gpu_forward_count',0)}",f"ON_DEMAND_REQUEST_COUNT={v.get('on_demand_request_count',0)}",f"FEASIBLE_ACTION_COUNT={v.get('feasible_action_count',0)}",f"REJECTION_COUNT={v.get('rejection_count',0)}",f"CHILD_COUNT={v.get('child_count',0)}",f"SNAPSHOT_COUNT={v.get('snapshot_count',0)}","UNKNOWN_ACTION_IS_NEGATIVE=false","TERMINAL_EVALUATION_EXECUTED=false","REPLAY_BUILT=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY"]
if v.get("reason"):
    lines.append("REASON="+str(v["reason"]))
Path(sys.argv[2]).write_text("\n".join(lines)+"\n")
print("\n".join(lines))
raise SystemExit(0 if ok else 148)
PY
SH
chmod 750 "$LAUNCHER"
NOHUP="$TMP_ROOT/121R2S_mixed_tier_gpu_canary.nohup";PID_FILE="$TMP_ROOT/121R2S_mixed_tier_gpu_canary.pid";rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2S_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" RUNNER="$RUNNER" SOURCE="$SOURCE" QUERYABLE="$QUERYABLE" VERIFIED="$VERIFIED" MASK="$MASK" FIELD="${V[0]}" SCAFFOLD="${V[1]}" INDEX="${V[2]}" AUDIT="${V[3]}" RECEPTOR="${V[4]}" CHECKPOINT="$CHECKPOINT" bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!;echo "$PID">"$PID_FILE";sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2S_SUMMARY.txt";then fail 148 "BACKGROUND_CANARY_DID_NOT_START";fi
{ echo "STAGE_121R2S_LAUNCH_STATUS=PASS";echo "QUERYABLE_SOURCE_CONTEXT_PROVIDER_READY=true";echo "REAL_GEOMETRY_MODEL_INPUT_READY=true";echo "MIXED_TIER_GPU_CANARY_LAUNCHED=true";echo "PID=$PID";echo "PID_FILE=$PID_FILE";echo "NOHUP_LOG=$NOHUP";echo "RUN_SUMMARY=$TMP_ROOT/121R2S_SUMMARY.txt";echo "NO_FOREIGN_PROCESS_TERMINATED=true";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "NEXT_STAGE_AFTER_PASS=121R2T_WIRE_MIXED_TIER_WAVE_SCHEDULER_AND_EXECUTE_CONTINUATION_CANARY";}|tee "$SUMMARY"
