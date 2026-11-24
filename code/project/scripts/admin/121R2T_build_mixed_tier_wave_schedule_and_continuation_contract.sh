#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
PORTFOLIO="$PROJECT/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
QUERYABLE="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
R2S_RESULT="$TMP_ROOT/121R2S_mixed_tier_gpu_canary.json"
R2S_AUDIT="$TMP_ROOT/121R2S_R2_action_level_physics_support.json"
OUT_ROOT="$PROJECT/cache/generation4_mixed_tier_wave_schedules"
CSV="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/mixed_tier_wave_schedule.csv"
RESULT="$TMP_ROOT/121R2T_mixed_tier_wave_schedule.json"
SUMMARY="$TMP_ROOT/121R2T_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2T_mixed_tier_wave_schedule.stderr"
LOG="$TMP_ROOT/121R2T_build_mixed_tier_wave_schedule_and_continuation_contract.log"
mkdir -p "$TMP_ROOT" "$OUT_ROOT" "$(dirname "$CSV")";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2T_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
for p in "$PYTHON" "$PORTFOLIO" "$QUERYABLE" "$R2S_RESULT" "$R2S_AUDIT";do test -f "$p"||fail 153 "MISSING:$p";done

set +e
"$PYTHON" - "$PORTFOLIO" "$QUERYABLE" "$R2S_RESULT" "$R2S_AUDIT" "$OUT_ROOT" "$CSV" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import csv,hashlib,json,sys
from pathlib import Path
portfolio,queryable,r2s,audit=map(lambda p:json.loads(Path(p).read_text(encoding="utf-8")),sys.argv[1:5]);out_root,csv_path,result_path=map(Path,sys.argv[5:])
if r2s.get("status")!="PASS" or r2s.get("tier_b_tree_count")!=2 or r2s.get("snapshot_count")!=2:raise RuntimeError("R2S mixed-tier runtime evidence differs")
if r2s.get("feasible_action_count")!=0 or r2s.get("child_count")!=0:raise RuntimeError("R2S evidence no longer matches audited bounded-negative canary")
if audit.get("terminal_information_used") is not False or audit.get("physical_thresholds_changed") is not False:raise RuntimeError("R2S selection audit differs")
roots=list(portfolio["roots"]);tier_a=sorted((r for r in roots if r["root_tier"]=="TIER_A_VERIFIED_PRIMARY"),key=lambda r:str(r["root_id"]));tier_b=sorted((r for r in roots if r["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"),key=lambda r:str(r["root_id"]))
if len(tier_a)!=10 or len(tier_b)!=502:raise RuntimeError("root tier inventory differs")
schedule=[]
for wave in range(2):
 active_a=tier_a[:4]
 active_b=tier_b[wave*4:(wave+1)*4]
 for root in active_a: schedule.append({"wave_index":wave,"root_id":root["root_id"],"context_id":root["source_context_id"],"root_tier":"TIER_A_VERIFIED_PRIMARY","tree_policy":"RESUME_SAME_ROOT_TREE" if wave else "INITIALIZE_ROOT_TREE","simulation_budget":4,"packing_mode":"VERIFIED_PLUS_ON_DEMAND","empty_frontier_policy":"KEEP_SNAPSHOT_NO_FORCED_CHILD"})
 for root in active_b: schedule.append({"wave_index":wave,"root_id":root["root_id"],"context_id":root["source_context_id"],"root_tier":"TIER_B_UNVERIFIED_QUERYABLE","tree_policy":"INITIALIZE_ROOT_TREE","simulation_budget":2,"packing_mode":"UNKNOWN_QUERYABLE_ON_DEMAND","empty_frontier_policy":"ROTATE_AFTER_SNAPSHOT_NO_FORCED_CHILD"})
core={"contract":"generation4-mixed-tier-wave-schedule-v1","status":"PASS","target_id":portfolio["target_id"],"generation":4,"total_root_count":512,"verified_primary_root_count":10,"unknown_queryable_root_count":502,"scheduled_wave_count":2,"active_tree_count_per_wave":8,"persistent_tier_a_tree_count_per_wave":4,"rotating_tier_b_tree_count_per_wave":4,"simulation_budget_per_wave":24,"one_root_one_tree":True,"root_change_within_tree_forbidden":True,"tier_a_continuation_required":True,"tier_b_rotation_required":True,"bounded_negative_is_hard_mask":False,"empty_tier_b_tree_is_runtime_failure":False,"forced_feasible_child_forbidden":True,"terminal_information_used":False,"tree_snapshot_required_after_each_wave":True,"native_backup_occurs_only_after_terminal_evaluation":True,"schedule":schedule,"execution_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2U_WIRE_SCHEDULE_INTO_RESUMABLE_MIXED_TIER_PUCT_AND_RUN_GPU_CANARY"}
payload=json.dumps(core,sort_keys=True,separators=(",",":")).encode();digest=hashlib.sha256(payload).hexdigest();artifact=out_root/(digest+".json");artifact.write_bytes(payload)
with csv_path.open("w",newline="",encoding="utf-8") as h:w=csv.DictWriter(h,fieldnames=list(schedule[0]));w.writeheader();w.writerows(schedule)
result={"status":"PASS","artifact":str(artifact),"artifact_sha256":digest,"csv":str(csv_path),"scheduled_wave_count":2,"active_tree_count_per_wave":8,"persistent_tier_a_tree_count_per_wave":4,"rotating_tier_b_tree_count_per_wave":4,"simulation_budget_per_wave":24,"execution_started":False,"next_stage":core["next_stage"]};result_path.write_text(json.dumps(result,sort_keys=True)+"\n");print(json.dumps(result,sort_keys=True))
PY
RC=$?
set -e
test "$RC" -eq 0||fail 153 "MIXED_TIER_SCHEDULE_BUILD_FAILED"
"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2T_STATUS=PASS","MIXED_TIER_WAVE_SCHEDULE_READY=true","TOTAL_ROOT_COUNT=512","VERIFIED_PRIMARY_ROOT_COUNT=10","UNKNOWN_QUERYABLE_ROOT_COUNT=502",f"SCHEDULED_WAVE_COUNT={v['scheduled_wave_count']}",f"ACTIVE_TREE_COUNT_PER_WAVE={v['active_tree_count_per_wave']}",f"PERSISTENT_TIER_A_TREE_COUNT_PER_WAVE={v['persistent_tier_a_tree_count_per_wave']}",f"ROTATING_TIER_B_TREE_COUNT_PER_WAVE={v['rotating_tier_b_tree_count_per_wave']}",f"SIMULATION_BUDGET_PER_WAVE={v['simulation_budget_per_wave']}","EMPTY_TIER_B_TREE_IS_RUNTIME_FAILURE=false","FORCED_FEASIBLE_CHILD_FORBIDDEN=true","TREE_SNAPSHOT_REQUIRED_AFTER_EACH_WAVE=true","NATIVE_BACKUP_BEFORE_TERMINAL_EVALUATION=false","EXECUTION_STARTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"ARTIFACT={v['artifact']}",f"ARTIFACT_SHA256={v['artifact_sha256']}",f"CSV={v['csv']}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
