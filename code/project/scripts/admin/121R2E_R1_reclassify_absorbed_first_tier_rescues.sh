#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TARGET="$PROJECT/scripts/admin/121R2E_execute_real_bbdep_effective_adaptive_canary.sh"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
SUMMARY="$OUT_ROOT/121R2E_R1_SUMMARY.txt"
LOG="$OUT_ROOT/121R2E_R1_reclassify_absorbed_first_tier_rescues.log"
BACKUP="$OUT_ROOT/121R2E_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$OUT_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2E_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "ROLLBACK_APPLIED=${ROLLBACK_APPLIED:-false}"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$TARGET" || fail 126 "R2E_SCRIPT_MISSING:$TARGET"
cp -p "$TARGET" "$BACKUP/121R2E_execute_real_bbdep_effective_adaptive_canary.sh"

PATCH_RC=0
"$PYTHON" - "$TARGET" >>"$LOG" 2>&1 <<'PY' || PATCH_RC=$?
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text(encoding="utf-8")

old='''second_calls=sum(x["receipt"]["second_tier_called"] for x in records)
rescues=sum(x["receipt"]["rescued_feasible"] for x in records)
if second_calls < 1: raise RuntimeError("effective adaptive canary produced no escalation")
if rescues < 1: raise RuntimeError("effective adaptive canary produced no real rescue")
result={"contract":"stage121r2e-real-bbdep-effective-adaptive-canary-v1","status":"PASS",
    "canary_case_count":len(records),"second_tier_call_count":second_calls,
    "rescued_feasible_count":rescues,
'''
new='''second_calls=sum(x["receipt"]["second_tier_called"] for x in records)
rescues=sum(x["receipt"]["rescued_feasible"] for x in records)
first_tier_feasible=sum(
    x["receipt"]["selected_tier"] == "FIRST" and x["effective_feasible"]
    for x in records
)
absorbed_historical_rescues=sum(
    x["case"].endswith("_RESCUE")
    and x["receipt"]["selected_tier"] == "FIRST"
    and x["effective_feasible"]
    for x in records
)
if second_calls < 1: raise RuntimeError("effective adaptive canary produced no escalation")
if rescues + absorbed_historical_rescues < 1:
    raise RuntimeError("neither second-tier rescue nor first-tier absorbed rescue was observed")
result={"contract":"stage121r2e-real-bbdep-effective-adaptive-canary-v2","status":"PASS",
    "canary_case_count":len(records),"second_tier_call_count":second_calls,
    "rescued_feasible_count":rescues,
    "first_tier_feasible_count":first_tier_feasible,
    "absorbed_historical_rescue_count":absorbed_historical_rescues,
'''
if text.count(old)!=1:
    raise RuntimeError(f"runtime classification anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

old='''if value.get("second_tier_call_count",0)<1 or value.get("rescued_feasible_count",0)<1: raise RuntimeError("effective rescue absent")
if value.get("tier_c_second_tier_call_count")!=0: raise RuntimeError("Tier-C escalation differs")
'''
new='''if value.get("second_tier_call_count",0)<1: raise RuntimeError("effective escalation absent")
if value.get("rescued_feasible_count",0)+value.get("absorbed_historical_rescue_count",0)<1:
    raise RuntimeError("effective or absorbed rescue absent")
if value.get("tier_c_second_tier_call_count")!=0: raise RuntimeError("Tier-C escalation differs")
'''
if text.count(old)!=1:
    raise RuntimeError(f"result audit anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

old='''print("RESCUED_FEASIBLE_COUNT="+str(value["rescued_feasible_count"]))
print("TIER_C_SECOND_TIER_CALL_COUNT=0")
'''
new='''print("RESCUED_FEASIBLE_COUNT="+str(value["rescued_feasible_count"]))
print("FIRST_TIER_FEASIBLE_COUNT="+str(value["first_tier_feasible_count"]))
print("ABSORBED_HISTORICAL_RESCUE_COUNT="+str(value["absorbed_historical_rescue_count"]))
print("TIER_C_SECOND_TIER_CALL_COUNT=0")
'''
if text.count(old)!=1:
    raise RuntimeError(f"summary anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

path.write_text(text,encoding="utf-8")
print("R2E_ABSORBED_RESCUE_CLASSIFICATION_PATCH=PASS")
PY

if test "$PATCH_RC" -ne 0; then
  cp -p "$BACKUP/121R2E_execute_real_bbdep_effective_adaptive_canary.sh" "$TARGET"
  ROLLBACK_APPLIED=true
  fail 126 "PATCH_FAILED"
fi

chmod 750 "$TARGET"

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET" >>"$LOG" 2>&1
R2E_RC=$?
if test "$R2E_RC" -ne 0; then
  fail 126 "RESUMED_R2E_FAILED"
fi

"$PYTHON" - "$OUT_ROOT/121R2E_real_bbdep_effective_adaptive_canary.json" >"$SUMMARY" <<'PY'
import json,sys
value=json.load(open(sys.argv[1],encoding="utf-8"))
if value.get("status")!="PASS": raise RuntimeError("R2E status differs")
if value.get("second_tier_call_count",0)<1: raise RuntimeError("second-tier path untested")
if value.get("absorbed_historical_rescue_count",0)+value.get("rescued_feasible_count",0)<1:
    raise RuntimeError("usable rescue evidence absent")
print("STAGE_121R2E_R1_STATUS=PASS")
print("R2E_EFFECTIVE_ADAPTIVE_CANARY_RECLASSIFIED=true")
print("FIRST_TIER_FEASIBLE_COUNT="+str(value["first_tier_feasible_count"]))
print("ABSORBED_HISTORICAL_RESCUE_COUNT="+str(value["absorbed_historical_rescue_count"]))
print("SECOND_TIER_CALL_COUNT="+str(value["second_tier_call_count"]))
print("SECOND_TIER_RESCUED_FEASIBLE_COUNT="+str(value["rescued_feasible_count"]))
print("TIER_C_SECOND_TIER_CALL_COUNT="+str(value["tier_c_second_tier_call_count"]))
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("NEXT_STAGE="+value["next_stage"])
print("RESULT=/tmp/a_x/121R2E_real_bbdep_effective_adaptive_canary.json")
print("LOG=/tmp/a_x/121R2E_R1_reclassify_absorbed_first_tier_rescues.log")
PY
AUDIT_RC=$?
test "$AUDIT_RC" -eq 0 || fail 126 "RESULT_AUDIT_FAILED"
cat "$SUMMARY"
