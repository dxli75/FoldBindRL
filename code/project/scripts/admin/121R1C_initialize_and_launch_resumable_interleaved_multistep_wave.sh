#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="/tmp/a_x"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
LAUNCHER="$PROJECT/scripts/run/launch_r1c_resumable_interleaved_multistep_wave_gpu3.sh"
SUMMARY="$LOG_ROOT/121R1C_LAUNCH_SUMMARY.txt"
INSTALL_LOG="$LOG_ROOT/121R1C_initialize_and_launch_resumable_interleaved_multistep_wave.log"

mkdir -p "$LOG_ROOT"
: >"$INSTALL_LOG"

fail() {
  local reason="$1"
  {
    echo "STAGE_121R1C_LAUNCH_STATUS=FAIL"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$INSTALL_LOG"
  } | tee "$SUMMARY"
  exit 121
}

for required in "$PYTHON" "$CONFIG" "$RUNNER"; do
  [ -f "$required" ] || fail "MISSING:$required"
done

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$CONFIG" "$RUNNER" <<'PY' \
  >>"$INSTALL_LOG" 2>&1 || exit 121
import json
import pathlib
import py_compile
import sys

project = pathlib.Path(sys.argv[1])
config_path = pathlib.Path(sys.argv[2])
runner = pathlib.Path(sys.argv[3])
config = json.loads(config_path.read_text(encoding="utf-8"))
required_artifacts = (
    "packing_roots", "terminal_truth_ledger", "context", "verified_contexts",
    "packing_features", "field", "scaffold_root",
)
missing = []
for key in required_artifacts:
    value = pathlib.Path(config["artifacts"][key])
    value = value if value.is_absolute() else project / value
    if not value.exists():
        missing.append(f"{key}={value}")
for key in ("rotamer_index_artifact", "geometry_audit", "receptor"):
    value = pathlib.Path(config["on_demand_packing"][key])
    value = value if value.is_absolute() else project / value
    if not value.exists():
        missing.append(f"{key}={value}")
if missing:
    raise SystemExit("missing runtime inputs: " + ", ".join(missing))
py_compile.compile(str(runner), doraise=True)
source = runner.read_text(encoding="utf-8")
required_tokens = (
    "execute_resumable_search_wave", "write_interleaved_wave_artifacts",
    "--simulations-per-root", "--terminal-candidate-budget",
)
absent = [token for token in required_tokens if token not in source]
if absent:
    raise SystemExit("interleaved runner contract differs: " + repr(absent))
print("R1C_INTERLEAVED_PREFLIGHT=PASS")
PY
[ "$?" -eq 0 ] || fail "INTERLEAVED_PREFLIGHT_FAILED"

cat >"$LAUNCHER" <<'SH'
#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
CONFIG="${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}"
LOG_ROOT="/tmp/a_x"
mkdir -p "$LOG_ROOT"

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
CYCLE_ID="stage121r1c_interleaved_${STAMP}"
RUN_ID="stage121r1c_gpu3_wave_${STAMP}"
RESULT="$LOG_ROOT/121R1C_resumable_interleaved_multistep_wave.json"
STDERR="$LOG_ROOT/121R1C_resumable_interleaved_multistep_wave.stderr"
SUMMARY="$LOG_ROOT/121R1C_SUMMARY.txt"

mapfile -t VALUES < <(PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json
import pathlib
import sys
p = pathlib.Path(sys.argv[1])
c = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
def resolve(value):
    q = pathlib.Path(value)
    return str(q if q.is_absolute() else p / q)
for value in (
    c["target_id"],
    resolve(c["artifacts"]["packing_roots"]),
    resolve(c["artifacts"]["terminal_truth_ledger"]),
    resolve(c["artifacts"]["context"]),
    resolve(c["artifacts"]["verified_contexts"]),
    resolve(c["artifacts"]["packing_features"]),
    resolve(c["artifacts"]["field"]),
    resolve(c["on_demand_packing"]["rotamer_index_artifact"]),
    resolve(c["on_demand_packing"]["geometry_audit"]),
    resolve(c["artifacts"]["scaffold_root"]),
    resolve(c["on_demand_packing"]["receptor"]),
):
    print(value)
PY
)

if [ "${#VALUES[@]}" -ne 11 ]; then
  echo '{"status":"FAIL","reason":"configuration resolution failed"}' >"$RESULT"
  exit 121
fi

CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" \
  "$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py" \
  --project-root "$PROJECT" \
  --target-id "${VALUES[0]}" \
  --cycle-id "$CYCLE_ID" \
  --run-id "$RUN_ID" \
  --packing-root-artifact "${VALUES[1]}" \
  --terminal-truth-ledger "${VALUES[2]}" \
  --context-artifact "${VALUES[3]}" \
  --verified-context-artifact "${VALUES[4]}" \
  --packing-feature-artifact "${VALUES[5]}" \
  --field-artifact "${VALUES[6]}" \
  --rotamer-index-artifact "${VALUES[7]}" \
  --geometry-audit "${VALUES[8]}" \
  --scaffold-root "${VALUES[9]}" \
  --receptor "${VALUES[10]}" \
  --physical-gpu-id 3 \
  --task-limit 2 \
  --simulations-per-root 12 \
  --maximum-branching 16 \
  --c-puct 2.5 \
  --inference-batch-size 8 \
  --terminal-candidate-budget 8 \
  --maximum-candidates-per-root 4 \
  --on-demand-candidate-limit 16 \
  --on-demand-cumulative-probability 0.99 \
  --on-demand-proposal-multiplier 4 \
  --write >"$RESULT" 2>"$STDERR"
RC=$?

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$RESULT" "$SUMMARY" "$RC" <<'PY'
import json
import pathlib
import sys
result_path, summary_path, rc = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), int(sys.argv[3])
try:
    value = json.loads(result_path.read_text(encoding="utf-8"))
except Exception as error:
    value = {"status": "FAIL", "reason": f"result unreadable: {error}"}
wave = value.get("wave_artifact") or {}
status = "PASS" if rc == 0 and value.get("status") == "PASS" else "FAIL"
lines = [
    f"STAGE_121R1C_STATUS={status}",
    "RESUMABLE_INTERLEAVED_MULTISTEP_WAVE_COMPLETE=" + str(status == "PASS").lower(),
    f"ROOT_COUNT={value.get('root_count', 0)}",
    f"SIMULATIONS_PER_ROOT={value.get('simulations_per_root', 0)}",
    f"TOTAL_SIMULATION_COUNT={value.get('total_simulation_count', 0)}",
    f"FRESH_TERMINAL_REQUEST_COUNT={value.get('fresh_terminal_request_count', 0)}",
    f"TREE_SNAPSHOT_COUNT={value.get('tree_snapshot_count', 0)}",
    f"WAVE_MANIFEST={wave.get('cache_path', '')}",
    f"WAVE_MANIFEST_SHA256={wave.get('artifact_sha256', '')}",
    "TREE_STATE_RESUMABLE=" + str(status == "PASS" and int(value.get("tree_snapshot_count", 0)) == int(value.get("root_count", -1))).lower(),
    "TERMINAL_EVALUATION_EXECUTED=false",
    "NATIVE_BACKUP_EXECUTED=false",
    "MODEL_AND_CHECKPOINT_CHANGED=false",
    "TRAINING_RESUMED=false",
    "NEXT_STAGE=121R1D_EXECUTE_TERMINAL_EVALUATION_AND_NATIVE_BACKUP",
    f"RESULT={result_path}",
]
if value.get("reason"):
    lines.append("REASON=" + str(value["reason"]))
summary_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
raise SystemExit(0 if status == "PASS" else 121)
PY
exit $?
SH

chmod 750 "$LAUNCHER" || fail "LAUNCHER_CHMOD_FAILED"

NOHUP_LOG="$LOG_ROOT/121R1C_resumable_interleaved_multistep_wave.nohup"
PID_FILE="$LOG_ROOT/121R1C_resumable_interleaved_multistep_wave.pid"
rm -f "$NOHUP_LOG" "$PID_FILE" "$LOG_ROOT/121R1C_SUMMARY.txt"

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" \
  bash "$LAUNCHER" >"$NOHUP_LOG" 2>&1 &
PID=$!
printf '%s\n' "$PID" >"$PID_FILE"

sleep 1
if ! kill -0 "$PID" 2>/dev/null && [ ! -f "$LOG_ROOT/121R1C_SUMMARY.txt" ]; then
  fail "BACKGROUND_PROCESS_DID_NOT_START"
fi

{
  echo "STAGE_121R1C_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_RESUMABLE_INTERLEAVED_WAVE_LAUNCHED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP_LOG"
  echo "RUN_SUMMARY=$LOG_ROOT/121R1C_SUMMARY.txt"
  echo "ROOT_COUNT=2"
  echo "SIMULATIONS_PER_ROOT=12"
  echo "TREE_SNAPSHOT_EMISSION_REQUIRED=true"
  echo "NO_FOREIGN_PROCESS_TERMINATED=true"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "LAUNCHER=$LAUNCHER"
} | tee "$SUMMARY"

exit 0
