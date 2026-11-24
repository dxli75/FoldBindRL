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
