#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
TARGET="$PROJECT/scripts/admin/121R2O_build_puct_bridge_and_launch_gpu_canary.sh"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
SUMMARY="$TMP_ROOT/121R2O_R2_SUMMARY.txt"
LOG="$TMP_ROOT/121R2O_R2_bind_geometry_design_mask_and_resume_gpu_canary.log"
BACKUP="$TMP_ROOT/121R2O_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2O_R2_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "NO_FOREIGN_PROCESS_TERMINATED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "BACKUP=$BACKUP"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$TARGET" "$MASK"; do
  test -f "$path" || fail 141 "MISSING:$path"
done

cp "$TARGET" "$BACKUP/$(basename "$TARGET")"

"$PYTHON" - "$TARGET" "$MASK" >>"$LOG" 2>&1 <<'PY'
from pathlib import Path
import sys
target,mask=map(Path,sys.argv[1:])
text=target.read_text(encoding="utf-8")
old='PACKING_FEATURES="${R2O_PACKING_FEATURES:?}"'
new=old+'\nGEOMETRY_DESIGN_MASK="'+str(mask)+'"'
if text.count(old)!=1:
    raise RuntimeError("launcher mask variable anchor count differs: "+str(text.count(old)))
text=text.replace(old,new)
old_arg=' --packing-feature-artifact "$PACKING_FEATURES" --field-artifact "${V[3]}" \\'
new_arg=(' --packing-feature-artifact "$PACKING_FEATURES" \\' + "\n" +
         ' --geometry-design-mask-artifact "$GEOMETRY_DESIGN_MASK" --field-artifact "${V[3]}" \\')
if text.count(old_arg)!=1:
    raise RuntimeError("runner geometry-mask argument anchor count differs: "+str(text.count(old_arg)))
text=text.replace(old_arg,new_arg)
target.write_text(text,encoding="utf-8")
PY

grep -Fq 'GEOMETRY_DESIGN_MASK=' "$TARGET" || fail 141 "MASK_VARIABLE_PATCH_FAILED"
grep -Fq -- '--geometry-design-mask-artifact "$GEOMETRY_DESIGN_MASK"' "$TARGET" || fail 141 "MASK_ARGUMENT_PATCH_FAILED"

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET" >>"$LOG" 2>&1
RC=$?
set -e
if [ "$RC" -ne 0 ]; then
  fail "$RC" "RESUMED_R2O_LAUNCH_FAILED"
fi

{
  echo "STAGE_121R2O_R2_STATUS=PASS"
  echo "GEOMETRY_DESIGN_MASK_BOUND_TO_GPU_RUNNER=true"
  echo "RESUMED_R2O_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_GPU_CANARY_LAUNCHED=true"
  echo "GEOMETRY_DESIGN_MASK=$MASK"
  echo "NO_FOREIGN_PROCESS_TERMINATED=true"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

cat "$TMP_ROOT/121R2O_LAUNCH_SUMMARY.txt"
