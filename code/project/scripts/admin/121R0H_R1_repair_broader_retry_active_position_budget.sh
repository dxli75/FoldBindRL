#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
R0C_RESULT="${R0C_RESULT:-/tmp/a_x/121R0C_coarse_geometry_distance_metrics.json}"
R0G_RESULT="${R0G_RESULT:-/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.json}"
RESULT=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.json
STDERR=/tmp/a_x/121R0H_R1_retry_budget_rebuild.stderr
SUMMARY=/tmp/a_x/121R0H_R1_SUMMARY.txt
LOG=/tmp/a_x/121R0H_R1_repair_broader_retry_active_position_budget.log
REPORT="/tmp/a_x/foldbindrl_stage121r0h_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py"

mkdir -p /tmp/a_x "$REPORT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0H_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "BROADER_RETRY_EXECUTED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "ACTION_MASK_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$DIAGNOSTIC" || fail 121 "R0H_DIAGNOSTIC_MISSING"
test -f "$R0C_RESULT" || fail 121 "R0C_RESULT_MISSING"
test -f "$R0G_RESULT" || fail 121 "R0G_RESULT_MISSING"

BACKUP="$REPORT/audit_shadow_feature_information_and_retry_coverage.py.before"
cp -p "$DIAGNOSTIC" "$BACKUP" || fail 121 "DIAGNOSTIC_BACKUP_FAILED"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$DIAGNOSTIC" >"$REPORT/patch.stdout" 2>"$REPORT/patch.stderr" <<'PY'
import inspect
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_rotamer_packing import OnDemandRotamerPackingConfig

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
old = '"maximum_active_positions": 8,'
new_budget = int(OnDemandRotamerPackingConfig().maximum_active_positions)
if new_budget < 16:
    raise RuntimeError("installed provider default active-position budget is below 16")
new = f'"maximum_active_positions": {new_budget},'
count = source.count(old)
if count != 1:
    raise RuntimeError(f"R0H retry-budget patch anchor count differs: {count}")
path.write_text(source.replace(old, new, 1), encoding="utf-8")
print("HISTORICAL_PROVIDER_ACTIVE_POSITION_BUDGET=" + str(new_budget))
print("PATCH_COUNT=1")
PY
PATCH_RC=$?
cat "$REPORT/patch.stdout" >>"$LOG"; cat "$REPORT/patch.stderr" >>"$LOG"
if test "$PATCH_RC" -ne 0; then
  cp -p "$BACKUP" "$DIAGNOSTIC"
  fail 121 "RETRY_BUDGET_PATCH_FAILED"
fi

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$DIAGNOSTIC" >>"$LOG" 2>&1
SYNTAX_RC=$?
if test "$SYNTAX_RC" -ne 0; then
  cp -p "$BACKUP" "$DIAGNOSTIC"
  fail 121 "PATCHED_DIAGNOSTIC_SYNTAX_FAILED"
fi

PYTHONPATH="$PROJECT/src" "$PYTHON" "$DIAGNOSTIC" \
  --r0c-result "$R0C_RESULT" --r0g-result "$R0G_RESULT" --output "$RESULT" \
  >"$REPORT/rebuild.stdout" 2>"$STDERR"
REBUILD_RC=$?
cat "$REPORT/rebuild.stdout" >>"$LOG"; cat "$STDERR" >>"$LOG"
if test "$REBUILD_RC" -ne 0; then
  cp -p "$BACKUP" "$DIAGNOSTIC"
  fail 121 "R0H_PORTFOLIO_REBUILD_FAILED"
fi

"$PYTHON" - "$RESULT" "$PATCH_RC" "$SYNTAX_RC" "$REBUILD_RC" >"$SUMMARY" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
config = value["tier_a_recommended_config"]
if int(config["maximum_active_positions"]) < 16:
    raise RuntimeError("rebuilt Tier A active-position budget remains below 16")
print("STAGE_121R0H_R1_STATUS=PASS")
print("BROADER_RETRY_ACTIVE_POSITION_BUDGET_REPAIRED=true")
print("MAXIMUM_ACTIVE_POSITIONS=" + str(config["maximum_active_positions"]))
print("MAXIMUM_CANDIDATES_PER_AMINO_ACID=" + str(config["maximum_candidates_per_amino_acid"]))
print("CUMULATIVE_PROBABILITY=" + str(config["cumulative_probability"]))
print("TIER_A_FIRST_CANARY_COUNT=" + str(value["tier_a_first_canary_count"]))
print("TIER_B_DEFERRED_COUNT=" + str(value["tier_b_deferred_count"]))
print("TIER_C_CONTROL_POOL_COUNT=" + str(value["tier_c_control_pool_count"]))
print("BROADER_RETRY_EXECUTED=false")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("ACTION_MASK_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=121R0I_EXECUTE_TIER_A_BROADER_RETRY_SHADOW_CANARY")
print("PATCH_RC=" + sys.argv[2])
print("SYNTAX_RC=" + sys.argv[3])
print("REBUILD_RC=" + sys.argv[4])
print("RESULT=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.json")
print("STDERR=/tmp/a_x/121R0H_R1_retry_budget_rebuild.stderr")
print("LOG=/tmp/a_x/121R0H_R1_repair_broader_retry_active_position_budget.log")
PY
VERIFY_RC=$?
if test "$VERIFY_RC" -ne 0; then
  cp -p "$BACKUP" "$DIAGNOSTIC"
  fail 121 "REBUILT_PORTFOLIO_VERIFICATION_FAILED"
fi

cat "$SUMMARY"
exit 0
