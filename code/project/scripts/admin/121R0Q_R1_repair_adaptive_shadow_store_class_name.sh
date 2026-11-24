#!/usr/bin/env bash
set -u

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
TARGET="$PROJECT/scripts/admin/121R0Q_initialize_production_adaptive_shadow_adapter.sh"
LOG="$OUT/121R0Q_R1_repair_adaptive_shadow_store_class_name.log"
SUMMARY="$OUT/121R0Q_R1_SUMMARY.txt"
BACKUP="$OUT/121R0Q_initialize_production_adaptive_shadow_adapter.sh.before_r1.$$"

mkdir -p "$OUT"
: >"$LOG"
exec > >(tee -a "$LOG") 2>&1

fail() {
  local reason="$1"
  if [[ -f "$BACKUP" ]]; then
    install -m 750 "$BACKUP" "$TARGET"
  fi
  cat >"$SUMMARY" <<EOF
STAGE_121R0Q_R1_STATUS=FAIL
RC=12151
REASON=$reason
ROLLBACK_APPLIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
BACKUP=$BACKUP
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
}

[[ -x "$PYTHON" ]] || fail PYTHON_UNAVAILABLE
[[ -f "$TARGET" ]] || fail R0Q_ADMIN_SCRIPT_MISSING
[[ -f "$PROJECT/src/foldbindrl/mcts/adaptive_shadow_observation_store.py" ]] \
  || fail R0P_STORE_MODULE_MISSING

cp -p "$TARGET" "$BACKUP"

if "$PYTHON" - "$PROJECT" "$TARGET" <<'PY'
from pathlib import Path
import importlib
import sys

project = Path(sys.argv[1]).resolve()
target = Path(sys.argv[2]).resolve()
sys.path.insert(0, str(project / "src"))
module = importlib.import_module(
    "foldbindrl.mcts.adaptive_shadow_observation_store"
)
if not hasattr(module, "AdaptiveShadowObservationStore"):
    raise RuntimeError("R0P store class is absent")

source = target.read_text(encoding="utf-8")
wrong = "PersistentAdaptiveShadowObservationStore"
right = "AdaptiveShadowObservationStore"
count = source.count(wrong)
if count == 0 and source.count(right) >= 2:
    print("R0Q_STORE_CLASS_PATCH=ALREADY_APPLIED")
elif count == 2:
    target.write_text(source.replace(wrong, right), encoding="utf-8")
    print("R0Q_STORE_CLASS_PATCH=APPLIED")
else:
    raise RuntimeError(f"unexpected R0Q store class reference count: {count}")
PY
then
  PATCH_RC=0
else
  PATCH_RC=$?
  fail STORE_CLASS_PATCH_FAILED
fi

bash -n "$TARGET" || fail R0Q_SHELL_SYNTAX_FAILED

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$TARGET"
R0Q_RC=$?

if [[ $R0Q_RC -ne 0 ]] \
    || ! grep -qx 'STAGE_121R0Q_STATUS=PASS' "$OUT/121R0Q_SUMMARY.txt"; then
  fail REPAIRED_R0Q_EXECUTION_FAILED
fi

cat >"$SUMMARY" <<EOF
STAGE_121R0Q_R1_STATUS=PASS
ADAPTIVE_SHADOW_STORE_CLASS_NAME_REPAIRED=true
R0P_STORE_IMPLEMENTATION_UNCHANGED=true
PRODUCTION_ADAPTIVE_SHADOW_ADAPTER_READY=true
EXACT_ATOM_LEVEL_TRACE_SOURCE_READY=true
PERSISTENT_OBSERVATION_SINK_READY=true
TERMINAL_PACKING_EVIDENCE_DELEGATION_READY=true
PRODUCTION_RUNNER_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0R_WIRE_PRODUCTION_RUNNER_AND_EXECUTE_BOUNDED_SHADOW_CANARY
PATCH_RC=$PATCH_RC
R0Q_RC=$R0Q_RC
BACKUP=$BACKUP
LOG=$LOG
EOF
cat "$SUMMARY"
exit 0
