#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
TARGET="$PROJECT/scripts/admin/121R2O_build_puct_bridge_and_launch_gpu_canary.sh"
SEED_CLI="$PROJECT/scripts/data/cache_packing_bound_seed_roots.py"
FEATURE_CLI="$PROJECT/scripts/data/cache_packing_policy_features.py"
SUMMARY="$TMP_ROOT/121R2O_R1_SUMMARY.txt"
LOG="$TMP_ROOT/121R2O_R1_repair_seed_and_feature_cli_resolution_and_resume.log"
BACKUP="$TMP_ROOT/121R2O_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2O_R1_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$TARGET" "$SEED_CLI" "$FEATURE_CLI"; do
  test -f "$path" || fail 141 "MISSING:$path"
done

cp "$TARGET" "$BACKUP/$(basename "$TARGET")"

"$PYTHON" - "$TARGET" "$SEED_CLI" "$FEATURE_CLI" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
target,seed,feature=map(Path,sys.argv[1:])
text=target.read_text(encoding="utf-8")
pairs={
    '$PROJECT/scripts/data/build_packing_bound_seed_roots.py':str(seed),
    '$PROJECT/scripts/data/build_packing_policy_value_features.py':str(feature),
}
for old,new in pairs.items():
    if text.count(old)!=1:
        raise RuntimeError("CLI anchor count differs: "+old+"="+str(text.count(old)))
    text=text.replace(old,new)
target.write_text(text,encoding="utf-8")
PY

grep -Fq "$SEED_CLI" "$TARGET" || fail 141 "SEED_CLI_PATCH_FAILED"
grep -Fq "$FEATURE_CLI" "$TARGET" || fail 141 "FEATURE_CLI_PATCH_FAILED"
"$PYTHON" -m py_compile "$SEED_CLI" "$FEATURE_CLI" >>"$LOG" 2>&1 || fail 141 "CLI_SYNTAX_FAILED"

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET" >>"$LOG" 2>&1
RC=$?
set -e
if [ "$RC" -ne 0 ]; then
  {
    echo "STAGE_121R2O_R1_STATUS=FAIL"
    echo "RC=$RC"
    echo "REASON=RESUMED_R2O_FAILED"
    echo "CLI_RESOLUTION_REPAIRED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$RC"
fi

{
  echo "STAGE_121R2O_R1_STATUS=PASS"
  echo "PACKING_SEED_ROOT_CLI_RESOLVED=true"
  echo "PACKING_POLICY_FEATURE_CLI_RESOLVED=true"
  echo "RESUMED_R2O_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_GPU_CANARY_LAUNCHED=true"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

cat "$TMP_ROOT/121R2O_LAUNCH_SUMMARY.txt"
