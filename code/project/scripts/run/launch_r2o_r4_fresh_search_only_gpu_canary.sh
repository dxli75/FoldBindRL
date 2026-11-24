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
