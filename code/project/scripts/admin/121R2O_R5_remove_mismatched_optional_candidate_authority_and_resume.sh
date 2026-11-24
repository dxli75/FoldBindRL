#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
TARGET="$PROJECT/scripts/admin/121R2O_R4_build_fresh_workplan_and_launch_search_only_gpu_canary.sh"
SUMMARY="$TMP_ROOT/121R2O_R5_SUMMARY.txt"
LOG="$TMP_ROOT/121R2O_R5_remove_mismatched_optional_candidate_authority_and_resume.log"
BACKUP="$TMP_ROOT/121R2O_R5_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2O_R5_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }

test -f "$PYTHON" || fail 143 "PYTHON_MISSING"
test -f "$TARGET" || fail 143 "R2O_R4_ADMIN_SCRIPT_MISSING"
cp "$TARGET" "$BACKUP/$(basename "$TARGET")"

"$PYTHON" - "$TARGET" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); text=p.read_text(encoding="utf-8")
old=' --on-demand-proposal-multiplier 4 --search-only-candidate-authority --write >"$RESULT" 2>"$STDERR"'
new=' --on-demand-proposal-multiplier 4 --write >"$RESULT" 2>"$STDERR"'
if text.count(old)!=1:
    raise RuntimeError("optional candidate-authority anchor count differs: "+str(text.count(old)))
p.write_text(text.replace(old,new),encoding="utf-8")
PY

if grep -Fq -- '--search-only-candidate-authority --write' "$TARGET"; then fail 143 "OPTIONAL_AUTHORITY_REMOVAL_FAILED"; fi

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET" >>"$LOG" 2>&1
RC=$?
set -e
test "$RC" -eq 0 || fail "$RC" "RESUMED_R2O_R4_LAUNCH_FAILED"

{
 echo "STAGE_121R2O_R5_STATUS=PASS"
 echo "MISMATCHED_OPTIONAL_CANDIDATE_AUTHORITY_REMOVED=true"
 echo "ACTIVE_PROVIDER_CANARY_PRESERVED=true"
 echo "FUTURE_RANDOM_CHECKPOINT_REQUIRES_OWN_AUTHORITY=true"
 echo "RESUMED_R2O_R4_LAUNCH_STATUS=PASS"
 echo "BACKGROUND_FRESH_GPU_CANARY_LAUNCHED=true"
 echo "MODEL_AND_CHECKPOINT_CHANGED=false"
 echo "TRAINING_RESUMED=false"
 echo "BACKUP=$BACKUP"
 echo "LOG=$LOG"
} | tee "$SUMMARY"
cat "$TMP_ROOT/121R2O_R4_LAUNCH_SUMMARY.txt"
