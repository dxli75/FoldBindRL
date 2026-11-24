#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
ROOTS="$PROJECT/cache/packing_bound_seed_roots/894c388071d03c22a1c0a3b280f11194e577595e5e1f00e71b6629c65e104195.json"
FEATURES="$PROJECT/cache/packing_policy_features/e6ab83f6abe6aa055c5357be25e38ca15c3d782c026a5e95898c88e2b72e6c33.json"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
POINTER="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
WORKPLAN_RESULT="$TMP_ROOT/121R2O_R4_fresh_workplan.json"
LAUNCHER="$PROJECT/scripts/run/launch_r2o_r4_fresh_search_only_gpu_canary.sh"
SUMMARY="$TMP_ROOT/121R2O_R4_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2O_R4_build_fresh_workplan_and_launch_search_only_gpu_canary.log"

mkdir -p "$TMP_ROOT" "$PROJECT/cache/production_mcts_workplans" "$(dirname "$LAUNCHER")"
: >"$LOG"

fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2O_R4_LAUNCH_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "NO_FOREIGN_PROCESS_TERMINATED=true"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }

for p in "$PYTHON" "$ROOTS" "$FEATURES" "$CONTEXT" "$VERIFIED" "$MASK" "$CONFIG" "$RUNNER" "$POINTER"; do test -f "$p" || fail 143 "MISSING:$p"; done

CHECKPOINT_SHA="$($PYTHON -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$POINTER")"
CHECKPOINT="$(find "$PROJECT/checkpoints" -type f -name "$CHECKPOINT_SHA.pt" -print -quit)"
test -n "$CHECKPOINT" && test -f "$CHECKPOINT" || fail 143 "ACTIVE_CHECKPOINT_FILE_NOT_FOUND:$CHECKPOINT_SHA"
ACTUAL_SHA="$(sha256sum "$CHECKPOINT" | awk '{print $1}')"
test "$ACTUAL_SHA" = "$CHECKPOINT_SHA" || fail 143 "ACTIVE_CHECKPOINT_SHA_DIFFERS"

WORKPLAN="$($PYTHON - "$PROJECT" "$ROOTS" "$CHECKPOINT_SHA" "$WORKPLAN_RESULT" <<'PY'
import hashlib,json,os,sys,tempfile
from pathlib import Path
project,roots_path,checkpoint_sha,result=Path(sys.argv[1]),Path(sys.argv[2]),sys.argv[3],Path(sys.argv[4])
roots=json.loads(roots_path.read_text(encoding="utf-8"))
selected=sorted(roots["roots"],key=lambda x:str(x["root_id"]))[:2]
config={"physical_gpu_id":3,"simulations_per_root":4,"maximum_branching":16,"c_puct":2.5,"inference_batch_size":4,"maximum_pending_terminal_requests_per_root":2}
cfg_fp=hashlib.sha256(json.dumps(config,sort_keys=True,separators=(",",":")).encode()).hexdigest()
tasks=[]
for root in selected:
 identity={"contract":"generation4-fresh-search-task-identity-v1","root_id":root["root_id"],"checkpoint_sha256":checkpoint_sha,"search_config_fingerprint":cfg_fp}
 task_id=hashlib.sha256(json.dumps(identity,sort_keys=True,separators=(",",":")).encode()).hexdigest()
 tasks.append({"contract":"production-mcts-search-task-v1","task_id":task_id,"root_id":root["root_id"],"context_id":root["context_id"],"scaffold_id":root["scaffold_id"],"pose_id":root["pose_id"],"initial_state":root["initial_mcts_state"],"known_root_value_target":0.0,"known_root_value_semantics":"NEUTRAL_UNLABELED_FRESH_ROOT_BOOTSTRAP_NOT_TERMINAL_TRUTH","policy_source":"ACTIVE_POLICY_VALUE_CANARY_ONLY","leaf_value_source":"NEURAL_FORWARD_OR_NEUTRAL_EXHAUSTED_NODE_FALLBACK","dynamic_packing_transition_required":True,"novel_terminal_structure_evaluation_required":True,"execution_status":"PENDING"})
core={"contract":"production-mcts-workplan-v1","target_id":roots["target_id"],"generation":4,"data_namespace":"generation4_fresh_canary","source_packing_root_artifact_sha256":roots_path.stem,"checkpoint_sha256":checkpoint_sha,"search_config":config,"search_config_fingerprint":cfg_fp,"task_count":len(tasks),"root_count":len(tasks),"context_count":len({x["context_id"] for x in tasks}),"scaffold_count":len({x["scaffold_id"] for x in tasks}),"planned_simulation_count":8,"tasks":tasks,"fresh_root_terminal_label_required":False,"neutral_fallback_is_terminal_truth":False,"workplan_status":"READY","execution_status":"PENDING","native_terminal_tree_backup_count":0,"policy_supervision_record_count":0,"rl_replay_record_count":0,"production_mcts_eligible":False,"production_rl_training_eligible":False}
core["workplan_fingerprint"]=hashlib.sha256(json.dumps(core,sort_keys=True,separators=(",",":")).encode()).hexdigest()
payload=json.dumps(core,sort_keys=True,separators=(",",":")).encode(); digest=hashlib.sha256(payload).hexdigest(); out=project/"cache/production_mcts_workplans"/(digest+".json"); out.write_bytes(payload)
result.write_text(json.dumps({"status":"PASS","cache_path":str(out),"artifact_sha256":digest,"root_count":2,"planned_simulation_count":8},sort_keys=True)+"\n")
print(out)
PY
)"
test -f "$WORKPLAN" || fail 143 "FRESH_WORKPLAN_BUILD_FAILED"

cat >"$LAUNCHER" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:?}"; PYTHON="${PYTHON:?}"; TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
RESULT="$TMP_ROOT/121R2O_R4_fresh_gpu_canary.json"; STDERR="$TMP_ROOT/121R2O_R4_fresh_gpu_canary.stderr"; SUMMARY="$TMP_ROOT/121R2O_R4_SUMMARY.txt"
FREE=$(nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits -i 3 | head -n1 | tr -d ' ')
if [ -z "$FREE" ] || [ "$FREE" -lt 4096 ]; then echo 'STAGE_121R2O_R4_STATUS=FAIL' >"$SUMMARY"; echo 'REASON=GPU3_FREE_MEMORY_BELOW_4096_MIB' >>"$SUMMARY"; exit 143; fi
CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" "$R2O_RUNNER" \
 --project-root "$PROJECT" --workplan "$R2O_WORKPLAN" --checkpoint "$R2O_CHECKPOINT" \
 --context-artifact "$R2O_CONTEXT" --verified-context-artifact "$R2O_VERIFIED" \
 --packing-root-artifact "$R2O_ROOTS" --packing-feature-artifact "$R2O_FEATURES" \
 --geometry-design-mask-artifact "$R2O_MASK" --field-artifact "$R2O_FIELD" \
 --scaffold-root "$R2O_SCAFFOLD" --physical-gpu-id 3 --task-limit 2 --simulation-limit 4 \
 --on-demand-packing --rotamer-index-artifact "$R2O_INDEX" --geometry-audit "$R2O_AUDIT" \
 --receptor "$R2O_RECEPTOR" --on-demand-candidate-limit 16 --on-demand-cumulative-probability 0.99 \
 --on-demand-proposal-multiplier 4 --write >"$RESULT" 2>"$STDERR"
RC=$?
"$PYTHON" - "$RESULT" "$SUMMARY" "$RC" <<'PY'
import json,sys
from pathlib import Path
try:v=json.load(open(sys.argv[1]))
except Exception as e:v={"status":"FAIL","reason":str(e)}
ok=int(sys.argv[3])==0 and v.get("status")=="PASS"
lines=[f"STAGE_121R2O_R4_STATUS={'PASS' if ok else 'FAIL'}","FRESH_SEARCH_ONLY_GPU_CANARY_COMPLETE="+str(ok).lower(),f"SEARCH_COUNT={v.get('search_count',0)}",f"TOTAL_SIMULATION_COUNT={v.get('total_simulation_count',0)}",f"NOVEL_TERMINAL_REQUEST_COUNT={v.get('novel_terminal_request_count',0)}","TERMINAL_TRUTH_LEDGER_USED=false","NEUTRAL_FALLBACK_IS_TERMINAL_TRUTH=false","REPLAY_BUILT=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE=121R2P_WIRE_TIER_B_UNKNOWN_QUERYABLE_AND_RESUMABLE_TREE_SNAPSHOTS"]
if v.get("reason"):lines.append("REASON="+str(v["reason"]))
Path(sys.argv[2]).write_text("\n".join(lines)+"\n");print("\n".join(lines));raise SystemExit(0 if ok else 143)
PY
SH
chmod 750 "$LAUNCHER"

mapfile -t V < <($PYTHON - "$PROJECT" "$CONFIG" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]);c=json.load(open(sys.argv[2]))
def q(v):x=pathlib.Path(v);return str(x if x.is_absolute() else p/x)
for v in (q(c["artifacts"]["field"]),q(c["artifacts"]["scaffold_root"]),q(c["on_demand_packing"]["rotamer_index_artifact"]),q(c["on_demand_packing"]["geometry_audit"]),q(c["on_demand_packing"]["receptor"])):print(v)
PY
)
test "${#V[@]}" -eq 5 || fail 143 "CONFIG_RUNTIME_RESOLUTION_FAILED"

NOHUP="$TMP_ROOT/121R2O_R4_fresh_gpu_canary.nohup"; PID_FILE="$TMP_ROOT/121R2O_R4_fresh_gpu_canary.pid"; rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2O_R4_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" R2O_RUNNER="$RUNNER" R2O_WORKPLAN="$WORKPLAN" R2O_CHECKPOINT="$CHECKPOINT" R2O_CONTEXT="$CONTEXT" R2O_VERIFIED="$VERIFIED" R2O_ROOTS="$ROOTS" R2O_FEATURES="$FEATURES" R2O_MASK="$MASK" R2O_FIELD="${V[0]}" R2O_SCAFFOLD="${V[1]}" R2O_INDEX="${V[2]}" R2O_AUDIT="${V[3]}" R2O_RECEPTOR="${V[4]}" bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!; echo "$PID" >"$PID_FILE"; sleep 1
if ! kill -0 "$PID" 2>/dev/null && [ ! -f "$TMP_ROOT/121R2O_R4_SUMMARY.txt" ]; then fail 143 "BACKGROUND_FRESH_CANARY_DID_NOT_START"; fi
{
 echo "STAGE_121R2O_R4_LAUNCH_STATUS=PASS"; echo "FRESH_UNLABELED_WORKPLAN_READY=true"; echo "TERMINAL_TRUTH_LEDGER_USED=false"; echo "NEUTRAL_FALLBACK_VALUE=0.0"; echo "NEUTRAL_FALLBACK_IS_TERMINAL_TRUTH=false"; echo "GPU_CANARY_ROOT_COUNT=2"; echo "GPU_CANARY_SIMULATION_LIMIT=4"; echo "PID=$PID"; echo "PID_FILE=$PID_FILE"; echo "NOHUP_LOG=$NOHUP"; echo "RUN_SUMMARY=$TMP_ROOT/121R2O_R4_SUMMARY.txt"; echo "WORKPLAN=$WORKPLAN"; echo "CHECKPOINT=$CHECKPOINT"; echo "NO_FOREIGN_PROCESS_TERMINATED=true"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false";
} | tee "$SUMMARY"
