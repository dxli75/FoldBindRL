#!/usr/bin/env bash
set -euo pipefail

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
TARGET="$PROJECT/scripts/run/run_production_learning_cycle.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R3_production_runner_wave_boundary.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R3_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R3.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R3_patch_production_runner_wave_identity_and_stop_boundary.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R3_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$OUT_ROOT" "$BACKUP"
exec > >(tee -a "$LOG") 2>&1

fail() {
  local reason=$1 rc=${2:-152}
  {
    echo 'STAGE_121R3G_B_B_R20_R4_R3_STATUS=FAIL'
    echo "RC=$rc"
    echo "REASON=$reason"
    echo 'PRODUCTION_WAVE_STARTED=false'
    echo 'TRAINING_EXECUTED=false'
    echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
    echo "BACKUP=$BACKUP"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

[[ -f "$TARGET" ]] || fail PRODUCTION_RUNNER_ABSENT
cp -p "$TARGET" "$BACKUP/run_production_learning_cycle.py"

set +e
"$PYTHON" - "$TARGET" "$RESULT" 2>"$STDERR" <<'PY'
import ast, hashlib, json, pathlib, sys

target = pathlib.Path(sys.argv[1])
result = pathlib.Path(sys.argv[2])
source = target.read_text(encoding="utf-8")
before = hashlib.sha256(source.encode()).hexdigest()

ARG_MARK = 'parser.add_argument("--stop-after-wave-commit", action="store_true")'
SEARCH_MARK = '"--snapshot-cycle-id", cycle_id, "--snapshot-run-id", cycle_id,'
STOP_MARK = 'state["status"] = "WAVE_COMMITTED"'

if ARG_MARK not in source:
    anchor = 'parser.add_argument("--resume", action="store_true")'
    if source.count(anchor) != 1:
        raise RuntimeError("resume argument anchor differs")
    source = source.replace(
        anchor,
        anchor + '\n    ' + ARG_MARK,
        1,
    )

if SEARCH_MARK not in source:
    anchor = '"--checkpoint", parent_checkpoint, "--context-artifact", paths["context"],'
    if source.count(anchor) != 1:
        raise RuntimeError("production search command anchor differs")
    replacement = (
        '"--checkpoint", parent_checkpoint, '
        '"--snapshot-cycle-id", cycle_id, "--snapshot-run-id", cycle_id, '
        '"--snapshot-wave-index", 0, '
        '"--context-artifact", paths["context"],'
    )
    source = source.replace(anchor, replacement, 1)

if STOP_MARK not in source:
    anchor = 'replay_path = require_path(replay["cache_path"], "RL replay dataset")'
    if source.count(anchor) != 1:
        raise RuntimeError("replay-to-training boundary anchor differs")
    block = '''replay_path = require_path(replay["cache_path"], "RL replay dataset")
        if args.stop_after_wave_commit:
            state["status"] = "WAVE_COMMITTED"
            state["current_step"] = None
            state["wave_index"] = 0
            state["wave_search_artifact"] = str(require_path(search["cache_path"], "MCTS search run"))
            state["wave_replay_artifact"] = str(replay_path)
            state["training_executed"] = False
            state["checkpoint_promotion_executed"] = False
            runner.save()
            return 0'''
    source = source.replace(anchor, block, 1)

tree = ast.parse(source)
calls = [n for n in ast.walk(tree) if isinstance(n, ast.Call)]
strings = [n.value for n in ast.walk(tree) if isinstance(n, ast.Constant) and isinstance(n.value, str)]
required = ["--stop-after-wave-commit", "--snapshot-cycle-id", "--snapshot-run-id", "--snapshot-wave-index"]
if any(x not in source for x in required):
    raise RuntimeError("required production wave boundary wiring is absent")
if source.index('if args.stop_after_wave_commit:') > source.index('"17_gpu3_policy_value_training"'):
    raise RuntimeError("stop boundary is not before policy/value training")
if source.index('if args.stop_after_wave_commit:') < source.index('replay_path = require_path'):
    raise RuntimeError("stop boundary is not after replay commit")

target.write_text(source, encoding="utf-8")
after = hashlib.sha256(source.encode()).hexdigest()
doc = {
    "contract": "stage121r3g-b-b-r20-r4-r3-production-runner-wave-boundary-v1",
    "status": "PASS",
    "target": str(target),
    "target_sha256_before": before,
    "target_sha256_after": after,
    "snapshot_cycle_id_wired": True,
    "snapshot_run_id_wired": True,
    "snapshot_wave_index_wired": True,
    "stop_after_wave_commit_ready": True,
    "stop_boundary_after_replay": True,
    "stop_boundary_before_training": True,
    "rewarded_snapshot_commit_wired": False,
    "production_wave_started": False,
    "training_executed": False,
    "model_and_checkpoint_changed": False,
    "next_stage": "121R3G_B_B_R20_R4_R4_APPLY_REAL_TERMINAL_BACKUP_DELTAS_AND_COMMIT_REWARDED_SNAPSHOTS",
}
result.write_text(json.dumps(doc, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
print(json.dumps(doc, sort_keys=True))
PY
rc=$?
set -e
if (( rc != 0 )); then
  cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET"
  fail PRODUCTION_RUNNER_WAVE_BOUNDARY_PATCH_FAILED 152
fi

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$TARGET" 2>>"$STDERR" || {
  cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET"
  fail PATCHED_PRODUCTION_RUNNER_COMPILE_FAILED 152
}

help_text=$(PYTHONPATH="$PROJECT/src" "$PYTHON" "$TARGET" --help 2>>"$STDERR") || {
  cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET"
  fail PATCHED_PRODUCTION_RUNNER_HELP_FAILED 152
}
grep -q -- '--stop-after-wave-commit' <<<"$help_text" || {
  cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET"
  fail STOP_AFTER_WAVE_COMMIT_ARGUMENT_ABSENT 152
}

{
  echo 'STAGE_121R3G_B_B_R20_R4_R3_STATUS=PASS'
  echo 'PRODUCTION_SEARCH_SNAPSHOT_IDENTITIES_WIRED=true'
  echo 'STOP_AFTER_WAVE_COMMIT_READY=true'
  echo 'STOP_BOUNDARY_AFTER_REPLAY=true'
  echo 'STOP_BOUNDARY_BEFORE_TRAINING=true'
  echo 'REWARDED_SNAPSHOT_COMMIT_WIRED=false'
  echo 'PRODUCTION_WAVE_STARTED=false'
  echo 'TRAINING_EXECUTED=false'
  echo 'MODEL_AND_CHECKPOINT_CHANGED=false'
  echo "TARGET=$TARGET"
  echo "RESULT=$RESULT"
  echo 'NEXT_STAGE=121R3G_B_B_R20_R4_R4_APPLY_REAL_TERMINAL_BACKUP_DELTAS_AND_COMMIT_REWARDED_SNAPSHOTS'
  echo "BACKUP=$BACKUP"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
