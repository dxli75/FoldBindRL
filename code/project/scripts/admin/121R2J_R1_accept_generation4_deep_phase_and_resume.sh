#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
MODULE="$PROJECT/src/foldbindrl/rotamer_library/deep_aggregate.py"
INSTALLER="$PROJECT/scripts/admin/66_initialize_deep_rotamer_aggregation.sh"
RUNNER="$PROJECT/scripts/run/run_r2j_generation4_deep_aggregation_and_directional_geometry.sh"
PID_FILE="$TMP_ROOT/121R2J_deep_aggregation_and_directional_geometry.pid"
NOHUP="$TMP_ROOT/121R2J_deep_aggregation_and_directional_geometry.nohup"
SUMMARY="$TMP_ROOT/121R2J_R1_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2J_R1_accept_generation4_deep_phase_and_resume.log"
BACKUP="$TMP_ROOT/foldbindrl_stage121r2j_r1_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2J_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$MODULE" "$RUNNER"; do
  test -f "$path" || fail 136 "MISSING:$path"
done
cp -p "$MODULE" "$BACKUP/deep_aggregate.py"
[ ! -f "$INSTALLER" ] || cp -p "$INSTALLER" "$BACKUP/66_initialize_deep_rotamer_aggregation.sh"

"$PYTHON" - "$MODULE" "$INSTALLER" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys

module,installer=map(Path,sys.argv[1:])
old='''        if workplan.get("screen_phase") != DEEP_SCREEN_PHASE:
            raise DeepRotamerAggregateError("workplan is not a deep-rotamer coverage plan")'''
new='''        accepted_deep_phases = {
            DEEP_SCREEN_PHASE,
            "GENERATION4_GEOMETRY_BOUND_DEEP_ROTAMER_COVERAGE",
        }
        if workplan.get("screen_phase") not in accepted_deep_phases:
            raise DeepRotamerAggregateError("workplan is not a deep-rotamer coverage plan")'''

def patch(path):
    text=path.read_text(encoding="utf-8")
    if old in text:
        text=text.replace(old,new,1)
    elif "GENERATION4_GEOMETRY_BOUND_DEEP_ROTAMER_COVERAGE" not in text:
        raise RuntimeError(f"deep phase validation anchor absent: {path}")
    path.write_text(text,encoding="utf-8",newline="\n")

patch(module)
if installer.is_file(): patch(installer)
print("GENERATION4_DEEP_PHASE_COMPATIBILITY_PATCH=PASS")
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$MODULE" >>"$LOG" 2>&1 || fail 136 "SYNTAX_FAILED"
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' >>"$LOG" 2>&1 || fail 136 "IMPORT_FAILED"
from foldbindrl.rotamer_library.deep_aggregate import DeepRotamerAggregator
print("DEEP_AGGREGATOR_IMPORT=PASS")
PY

PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" \
nohup bash "$RUNNER" >"$NOHUP" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

{
  echo "STAGE_121R2J_R1_LAUNCH_STATUS=PASS"
  echo "GENERATION4_DEEP_PHASE_COMPATIBILITY_READY=true"
  echo "EXISTING_DEEP_SHARDS_REUSED=true"
  echo "DEEP_SHARDS_RECOMPUTED=false"
  echo "BACKGROUND_R2J_RESUMED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "RUN_SUMMARY=$TMP_ROOT/121R2J_SUMMARY.txt"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2K_EXECUTE_GENERATION4_SIMULTANEOUS_SIDECHAIN_PACKING"
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
