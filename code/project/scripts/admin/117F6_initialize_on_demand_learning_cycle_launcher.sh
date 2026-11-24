#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F6
# Install and audit a dynamic GPU3 launcher for a NEW on-demand production
# learning cycle. This installer does not launch the long-running cycle.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 audit_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f6_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F6_SUMMARY.txt"
    log_file="$log_root/117F6_initialize_on_demand_learning_cycle_launcher.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local launcher="$project/scripts/run/launch_on_demand_learning_cycle_gpu3.sh"
    local test_file="$project/tests/unit/orchestration/test_on_demand_cycle_launcher.py"
    local doc_file="$project/docs/architecture/on_demand_learning_cycle_launcher_v1.md"
    local config="$project/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
    local cycle_runner="$project/scripts/run/run_production_learning_cycle.py"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    for required in "$config" "$cycle_runner" "$registry"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F6_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 71
        fi
    done
    if [ ! -x "$python_bin" ]; then
        echo 'STAGE_117F6_STATUS=FAIL' | tee "$summary" "$log_file"
        echo 'REASON=PYTHON_NOT_EXECUTABLE' | tee -a "$summary" "$log_file"
        return 72
    fi

    for target in "$launcher" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$launcher")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$launcher" <<'SH'
#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TARGET_ID="${TARGET_ID:-pdl1_generic_v1}"
CONFIG="${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}"
GPU_ID="${GPU_ID:-3}"
LOG_ROOT=/tmp/a_x
RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
REGISTRY="$PROJECT/releases/model_registry/$TARGET_ID/CURRENT.json"
mkdir -p "$LOG_ROOT"

fail() {
    printf 'ON_DEMAND_CYCLE_LAUNCH_STATUS=FAIL\nREASON=%s\n' "$1"
    return 1
}

for required in "$PROJECT" "$PYTHON" "$CONFIG" "$RUNNER" "$REGISTRY"; do
    [ -e "$required" ] || { fail "REQUIRED_PATH_MISSING:$required"; exit 1; }
done
[ -x "$PYTHON" ] || { fail "PYTHON_NOT_EXECUTABLE:$PYTHON"; exit 1; }
[ "$GPU_ID" = 3 ] || { fail "PHYSICAL_GPU_ID_MUST_BE_3"; exit 1; }

PREFLIGHT_JSON="$LOG_ROOT/pdl1_on_demand_cycle_preflight.json"
"$PYTHON" - "$PROJECT" "$CONFIG" "$REGISTRY" "$TARGET_ID" "$GPU_ID" \
    > "$PREFLIGHT_JSON" <<'PY'
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

project, config_path, registry_path = map(lambda x: Path(x).resolve(), sys.argv[1:4])
target_id, gpu_id = sys.argv[4], int(sys.argv[5])
config = json.loads(config_path.read_text(encoding="utf-8"))
registry = json.loads(registry_path.read_text(encoding="utf-8"))
if config.get("contract") != "production-learning-cycle-config-v1":
    raise SystemExit("learning-cycle config contract differs")
if config.get("target_id") != target_id or int(config.get("physical_gpu_id", -1)) != gpu_id:
    raise SystemExit("target or physical GPU differs")
on_demand = config.get("on_demand_packing", {})
if on_demand.get("enabled") is not True:
    raise SystemExit("on-demand packing is disabled")
if config.get("search", {}).get("root_dirichlet_enabled") is not True:
    raise SystemExit("root Dirichlet exploration is disabled")
if config.get("portfolio", {}).get("cross_generation_exclusion_enabled") is not True:
    raise SystemExit("cross-generation exclusion is disabled")
for key in ("rotamer_index_artifact", "geometry_audit", "receptor"):
    path = Path(str(on_demand.get(key, ""))).resolve()
    if not path.is_file():
        raise SystemExit(f"on-demand asset is missing: {key}={path}")
generation = int(registry.get("generation", -1))
checkpoint_sha = str(registry.get("checkpoint_sha256", ""))
manifest_sha = str(registry.get("promotion_manifest_sha256", ""))
manifest_path = registry_path.parent / f"{manifest_sha}.json"
if generation < 1 or len(checkpoint_sha) != 64 or len(manifest_sha) != 64 \
        or not manifest_path.is_file():
    raise SystemExit("active model registry is incomplete")
if hashlib.sha256(manifest_path.read_bytes()).hexdigest() != manifest_sha:
    raise SystemExit("promotion manifest hash differs")
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
if manifest.get("generation") != generation \
        or manifest.get("checkpoint_sha256") != checkpoint_sha \
        or manifest.get("promotion_status") != "ACTIVE_FOR_NEXT_MCTS_CYCLE":
    raise SystemExit("active pointer and promotion manifest differ")
checkpoint_path = (project / str(manifest.get("checkpoint_relative_path", ""))).resolve()
try:
    checkpoint_path.relative_to(project)
except ValueError as error:
    raise SystemExit("active checkpoint escapes project root") from error
if not checkpoint_path.is_file():
    raise SystemExit("active checkpoint is missing")
actual_sha = hashlib.sha256(checkpoint_path.read_bytes()).hexdigest()
if actual_sha != checkpoint_sha:
    raise SystemExit("active checkpoint hash differs from registry")
stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
cycle_id = f"g{generation:04d}_{checkpoint_sha[:12]}_ondemand_{stamp}"
print(json.dumps({
    "status": "PASS",
    "target_id": target_id,
    "physical_gpu_id": gpu_id,
    "registry_generation": generation,
    "checkpoint_sha256": checkpoint_sha,
    "config_sha256": hashlib.sha256(config_path.read_bytes()).hexdigest(),
    "on_demand_packing_enabled": True,
    "root_dirichlet_enabled": True,
    "cross_generation_exclusion_enabled": True,
    "cycle_id": cycle_id,
}, sort_keys=True))
PY
PREFLIGHT_RC=$?
if [ "$PREFLIGHT_RC" -ne 0 ]; then
    fail "PRELAUNCH_CONTRACT_AUDIT_FAILED"
    exit 1
fi

CYCLE_ID=$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cycle_id"])' "$PREFLIGHT_JSON")
CYCLE_ROOT="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"
STATE="$CYCLE_ROOT/state.json"
PID_FILE="$LOG_ROOT/pdl1_on_demand_cycle_${CYCLE_ID}.pid"
LOG_FILE="$LOG_ROOT/pdl1_on_demand_cycle_${CYCLE_ID}.nohup"

[ ! -e "$STATE" ] || { fail "NEW_CYCLE_STATE_ALREADY_EXISTS:$STATE"; exit 1; }

if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia-smi -i "$GPU_ID" \
        --query-compute-apps=pid,process_name,used_memory \
        --format=csv,noheader,nounits \
        > "$LOG_ROOT/pdl1_on_demand_cycle_gpu3_compute_apps.txt" 2>/dev/null || true
    if [ -s "$LOG_ROOT/pdl1_on_demand_cycle_gpu3_compute_apps.txt" ]; then
        cat "$LOG_ROOT/pdl1_on_demand_cycle_gpu3_compute_apps.txt"
        fail "GPU3_HAS_EXISTING_COMPUTE_PROCESS"
        exit 1
    fi
fi

nohup env CUDA_VISIBLE_DEVICES="$GPU_ID" PYTHONPATH="$PROJECT/src" \
    "$PYTHON" "$RUNNER" \
      --project-root "$PROJECT" \
      --config "$CONFIG" \
      --cycle-id "$CYCLE_ID" \
    > "$LOG_FILE" 2>&1 &
PID=$!
printf '%s\n' "$PID" > "$PID_FILE"
printf '%s\n' "$PID" > "$LOG_ROOT/pdl1_on_demand_cycle.latest.pid"
printf '%s\n' "$LOG_FILE" > "$LOG_ROOT/pdl1_on_demand_cycle.latest.log_path"
printf '%s\n' "$CYCLE_ID" > "$LOG_ROOT/pdl1_on_demand_cycle.latest.cycle_id"
printf '%s\n' "$STATE" > "$LOG_ROOT/pdl1_on_demand_cycle.latest.state_path"
sleep 4

if kill -0 "$PID" 2>/dev/null; then
    PROCESS_ALIVE=true
    STATUS=STARTED
else
    PROCESS_ALIVE=false
    STATUS=EXITED_EARLY
fi

cat <<EOF
ON_DEMAND_CYCLE_LAUNCH_STATUS=$STATUS
NEW_CYCLE=true
RESUME_USED=false
TARGET_ID=$TARGET_ID
CYCLE_ID=$CYCLE_ID
PHYSICAL_GPU_ID=$GPU_ID
ON_DEMAND_PACKING_ENABLED=true
ROOT_DIRICHLET_ENABLED=true
CROSS_GENERATION_EXCLUSION_ENABLED=true
PROCESS_ALIVE=$PROCESS_ALIVE
PID=$PID
PID_FILE=$PID_FILE
LOG_FILE=$LOG_FILE
STATE=$STATE
PREFLIGHT_JSON=$PREFLIGHT_JSON
EOF

[ "$STATUS" = STARTED ] || exit 1
SH
    chmod 750 "$launcher" || install_rc=1

    cat > "$test_file" <<'PY'
from pathlib import Path


def test_on_demand_launcher_is_new_cycle_gpu3_only():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/launch_on_demand_learning_cycle_gpu3.sh").read_text(
        encoding="utf-8"
    )
    assert 'GPU_ID="${GPU_ID:-3}"' in source
    assert "--cycle-id" in source
    assert "--resume" not in source
    assert "pdl1_generic_v1_explore_v3_on_demand.json" in source
    assert "GPU3_HAS_EXISTING_COMPUTE_PROCESS" in source
    assert "CURRENT.json" in source


def test_launcher_writes_stable_monitor_pointers():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/launch_on_demand_learning_cycle_gpu3.sh").read_text(
        encoding="utf-8"
    )
    for suffix in ("latest.pid", "latest.log_path", "latest.cycle_id", "latest.state_path"):
        assert f"pdl1_on_demand_cycle.{suffix}" in source
PY

    cat > "$doc_file" <<'MD'
# On-demand Learning-cycle Launcher v1

The launcher reads the active model registry at launch time, verifies the
checkpoint digest, validates the on-demand packing assets and exploration
configuration, creates a unique new cycle identity, confirms GPU3 has no
compute process, and starts the resumable production orchestrator with nohup.

It never resumes the failed Explore02 cycle and never kills another GPU process.
Stable pointer files under `/tmp/a_x/pdl1_on_demand_cycle.latest.*` expose the
latest PID, log, cycle ID and state path for monitoring after SSH disconnects.
MD

    if [ "$install_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$test_file" >> "$log_file" 2>&1 || syntax_rc=$?
        bash -n "$launcher" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" - "$config" "$registry" \
            >> "$log_file" 2>&1 <<'PY'
import hashlib
import json
import sys
from pathlib import Path
config = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
registry = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
checks = {
    "on_demand": config["on_demand_packing"]["enabled"] is True,
    "root_noise": config["search"]["root_dirichlet_enabled"] is True,
    "exclusion": config["portfolio"]["cross_generation_exclusion_enabled"] is True,
    "gpu3": int(config["physical_gpu_id"]) == 3,
    "registry_generation": int(registry.get("generation", -1)) >= 1,
    "checkpoint_sha": len(str(registry.get("checkpoint_sha256", ""))) == 64,
}
if not all(checks.values()):
    raise SystemExit(f"launcher prerequisites failed: {checks}")
print(json.dumps({"status": "PASS", "checks": checks}, sort_keys=True))
PY
        audit_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" "$project/tests/unit/orchestration/test_on_demand_learning_cycle_wiring.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$audit_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$launcher" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_117F6_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 73
    fi

    {
        echo 'STAGE_117F6_STATUS=PASS'
        echo 'DYNAMIC_ACTIVE_MODEL_LAUNCHER_READY=true'
        echo 'NEW_CYCLE_IDENTITY_READY=true'
        echo 'GPU3_OWNERSHIP_PREFLIGHT_READY=true'
        echo 'NO_FOREIGN_PROCESS_TERMINATION=true'
        echo 'ON_DEMAND_CONFIG_PREFLIGHT_READY=true'
        echo 'NO_RESUME_OF_FAILED_EXPLORE02=true'
        echo 'STABLE_MONITOR_POINTERS_READY=true'
        echo 'LEARNING_CYCLE_LAUNCHED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo "LAUNCHER=$launcher"
        echo "CONFIG=$config"
        echo "SYNTAX_RC=$syntax_rc"
        echo "AUDIT_RC=$audit_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
exit $?
