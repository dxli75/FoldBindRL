#!/usr/bin/env bash
set -u

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
BROKEN="$PROJECT/scripts/admin/121R2B_wire_geometry_mask_into_fresh_puct.sh"
SUMMARY="$TMP_ROOT/121R2B_R1_SUMMARY.txt"
LOG="$TMP_ROOT/121R2B_R1_repair_embedded_diff_markers_and_resume.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2b_r1_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$REPORT"
exec > >(tee "$LOG") 2>&1

fail() {
  rc=$1
  reason=$2
  {
    echo "STAGE_121R2B_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_ROLLBACK_FROM_R2B_PRESERVED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

[ -f "$BROKEN" ] || fail 125 "R2B_ADMIN_INSTALLER_ABSENT"
cp "$BROKEN" "$REPORT/121R2B_wire_geometry_mask_into_fresh_puct.sh.before_r1"

"$PYTHON" - "$BROKEN" <<'PY'
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text()
observed=text.count("\\n+")
if observed != 21:
    raise RuntimeError(f"embedded diff marker inventory differs: {observed}")
text=text.replace("\\n+", "\\n")
if "\\n+" in text:
    raise RuntimeError("embedded diff markers remain")
path.write_text(text)
print("R2B_EMBEDDED_DIFF_MARKER_REPAIR=PASS")
PY
REPAIR_RC=$?
[ "$REPAIR_RC" -eq 0 ] || fail 125 "INSTALLER_REPAIR_FAILED"

chmod 750 "$BROKEN"
PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" bash "$BROKEN"
R2B_RC=$?
[ "$R2B_RC" -eq 0 ] || fail 125 "RESUMED_R2B_FAILED"

"$PYTHON" - "$TMP_ROOT/121R2B_SUMMARY.txt" <<'PY'
from pathlib import Path
import sys
text=Path(sys.argv[1]).read_text()
required=(
    "STAGE_121R2B_STATUS=PASS",
    "FRESH_PUCT_DESIGNABLE_INTERFACE_FILTER_WIRED=true",
    "REPACK_ONLY_EXCLUDED_FROM_SEQUENCE_ACTIONS=true",
    "FROZEN_EXCLUDED_FROM_SEQUENCE_ACTIONS=true",
    "MODEL_AND_CHECKPOINT_CHANGED=false",
    "TRAINING_RESUMED=false",
)
missing=[value for value in required if value not in text]
if missing:
    raise RuntimeError(f"R2B completion evidence missing: {missing}")
print("RESUMED_R2B_COMPLETION_AUDIT=PASS")
PY
AUDIT_RC=$?
[ "$AUDIT_RC" -eq 0 ] || fail 125 "R2B_COMPLETION_AUDIT_FAILED"

{
  echo "STAGE_121R2B_R1_STATUS=PASS"
  echo "EMBEDDED_DIFF_MARKERS_REPAIRED=true"
  echo "RESUMED_R2B_STATUS=PASS"
  echo "GEOMETRY_MASK_FRESH_PUCT_WIRED=true"
  echo "REAL_GPU_CANARY_EXECUTED=false"
  echo "PRODUCTION_LEARNING_CYCLE_WIRED=false"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE=121R2C_EXECUTE_FRESH_GPU_GEOMETRY_MASK_CANARY"
  echo "R2B_SUMMARY=$TMP_ROOT/121R2B_SUMMARY.txt"
  echo "REPORT=$REPORT"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

exit 0
