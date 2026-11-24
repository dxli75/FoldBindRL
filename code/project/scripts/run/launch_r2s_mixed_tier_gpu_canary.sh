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
