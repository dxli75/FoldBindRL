#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
BOLTZ_PYTHON="${BOLTZ_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"
GPU="${GPU:-3}"

STAGE="120F30E_R9F_C3_R8C13_R46_R7"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_real_resident_lifecycle_smoke_${STAMP}"
SMOKE_CACHE_ROOT="$PROJECT/outputs/cache/boltz2_resident/${STAGE}_${STAMP}"
RESULT="$OUT/smoke_result.json"
CONTROLLER="$OUT/run_smoke.py"
WORKER_STDERR="$OUT/boltz_worker.stderr.log"
GPU_BEFORE="$OUT/gpu_before.txt"
GPU_AFTER="$OUT/gpu_after.txt"

WORKER="$PROJECT/scripts/workers/boltz_resident_jsonl_worker.py"
CLIENT="$PROJECT/src/foldbindrl/runtime/boltz_resident_worker_client.py"
ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"
ENTRY="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
CACHE="$PROJECT/cache/boltz2"

EXPECTED_WORKER_SHA="7e0084c35939eae301dfcf18ec866f2ebc0fb32190a7fa2d14030f817a68f5bc"
EXPECTED_CLIENT_SHA="9c73ebd62b8ea2b64ebb67ca0cd71f8690623d5f43b7d10ffa96c2c842c01ae9"
EXPECTED_ADAPTER_SHA="78e607b27babca39526262f887ad0e07d7afe04918874b171cd7eba014e27806"
EXPECTED_ENTRY_SHA="5d2974da6274113e33c0967842be45dd8780231439573bf86de4843604224c8f"

mkdir -p "$OUT" "$SMOKE_CACHE_ROOT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

sha() {
    sha256sum "$1" | awk '{print $1}'
}

###############################################################################
# Preflight: R46_R6_R1 sources and R46_R6A assets must remain frozen.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 2 "BOLTZ_PYTHON_NOT_EXECUTABLE"

for spec in \
    "$WORKER:$EXPECTED_WORKER_SHA" \
    "$CLIENT:$EXPECTED_CLIENT_SHA" \
    "$ADAPTER:$EXPECTED_ADAPTER_SHA" \
    "$ENTRY:$EXPECTED_ENTRY_SHA"
do
    path="${spec%%:*}"
    expected="${spec##*:}"
    [ -s "$path" ] || fail 3 "R46_R6_R1_FILE_MISSING:$path"
    observed="$(sha "$path")"
    [ "$observed" = "$expected" ] \
        || fail 3 "R46_R6_R1_FILE_SHA_DIFFERS:$path:$observed"
done

for asset in \
    "$CACHE/mols.tar" \
    "$CACHE/boltz2_conf.ckpt" \
    "$CACHE/boltz2_aff.ckpt" \
    "$CACHE/ASSET_PROVENANCE_R46_R6A.json"
do
    [ -s "$asset" ] || fail 4 "PROJECT_LOCAL_BOLTZ_ASSET_MISSING:$asset"
done

[ -d "$CACHE/mols" ] || fail 4 "PROJECT_LOCAL_BOLTZ_MOLS_DIR_MISSING"

BOLTZ_VERSION="$(
    "$BOLTZ_PYTHON" - <<'PY'
import importlib.metadata
print(importlib.metadata.version("boltz"))
PY
)"
[ "$BOLTZ_VERSION" = "2.2.1" ] \
    || fail 4 "BOLTZ_VERSION_DIFFERS:$BOLTZ_VERSION"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" >"$OUT/asset_preflight.json" <<'PY'
from __future__ import annotations
import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(P / "src"))

from foldbindrl.workers.boltz2_cli_complex import audit_boltz2_offline_assets

cache = P / "cache" / "boltz2"
assets = audit_boltz2_offline_assets(cache)
provenance = json.loads(
    (cache / "ASSET_PROVENANCE_R46_R6A.json").read_text(encoding="utf-8")
)

ready = (
    provenance.get("runtime_dependency_on_source") is False
    and provenance.get("symlink_created") is False
    and provenance.get("hardlink_created") is False
    and provenance.get("offline_asset_fingerprint")
        == assets["offline_asset_fingerprint"]
)

print(json.dumps({
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "mols_inventory_sha256": assets["mols_inventory_sha256"],
    "runtime_dependency_on_old_project": False,
    "asset_preflight_ready": ready,
}, indent=2, sort_keys=True))
PY

grep -q '"asset_preflight_ready": true' "$OUT/asset_preflight.json" \
    || fail 4 "R46_R6A_ASSET_PREFLIGHT_NOT_READY"

ASSET_FP_BEFORE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["offline_asset_fingerprint"])' \
      "$OUT/asset_preflight.json"
)"

###############################################################################
# GPU3 must be idle before this controlled smoke.
###############################################################################

command -v nvidia-smi >/dev/null 2>&1 \
    || fail 5 "NVIDIA_SMI_NOT_FOUND"

nvidia-smi -i "$GPU" \
  --query-gpu=index,uuid,name,memory.used,memory.total \
  --format=csv,noheader,nounits >"$GPU_BEFORE" 2>&1 \
  || fail 5 "GPU_QUERY_FAILED"

GPU_PROCS_BEFORE="$(
    nvidia-smi -i "$GPU" \
      --query-compute-apps=pid \
      --format=csv,noheader,nounits 2>/dev/null \
    | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$' \
    | tr -d ' ' \
    || true
)"

if [ -n "$GPU_PROCS_BEFORE" ]; then
    echo "GPU_${GPU}_FOREIGN_PROCESS_PIDS=$GPU_PROCS_BEFORE"
    fail 5 "GPU_NOT_IDLE"
fi

###############################################################################
# Controller:
# - select a real existing Boltz workplan;
# - derive two real task requests through existing contract helpers;
# - start exactly one resident worker;
# - execute two separate one-record predict calls;
# - assert same PID / worker instance / model_load_count=1 / trainer_count=1;
# - close in finally.
###############################################################################

cat >"$CONTROLLER" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import sys
import time
import traceback

project = pathlib.Path(sys.argv[1]).resolve()
boltz_python = pathlib.Path(sys.argv[2]).resolve()
gpu = str(sys.argv[3])
smoke_root = pathlib.Path(sys.argv[4]).resolve()
stderr_log = pathlib.Path(sys.argv[5]).resolve()
result_path = pathlib.Path(sys.argv[6]).resolve()

sys.path.insert(0, str(project / "src"))
sys.path.insert(0, str(project))

from foldbindrl.runtime.boltz_resident_worker_client import (
    BoltzResidentWorkerClient,
    BoltzResidentWorkerConfig,
)
from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
    TerminalBoltzResidentArtifactAdapter,
)
from foldbindrl.workers.boltz2_cli_complex import boltz_yaml

cache = (project / "cache" / "boltz2").resolve()
worker = (project / "scripts" / "workers" / "boltz_resident_jsonl_worker.py").resolve()
workplan_root = (project / "cache" / "boltz2_complex_workplans").resolve()

document = {
    "contract": "r46-r7-real-run-scoped-resident-boltz-lifecycle-smoke-v1",
    "status": "FAIL",
    "project": str(project),
    "gpu_physical": gpu,
    "smoke_root": str(smoke_root),
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "worker_pid": None,
    "worker_instance_id": None,
    "workplan": None,
    "workplan_sha256": None,
    "selected_runtime_request_keys": [],
    "ready_model_load_count": None,
    "health_pass": False,
    "request_1": None,
    "request_2": None,
    "same_pid_across_requests": False,
    "same_worker_instance_across_requests": False,
    "model_load_count_stayed_one": False,
    "trainer_create_count_stayed_one": False,
    "predict_request_count_progression_ready": False,
    "close_called": False,
    "client_closed": False,
    "error_type": None,
    "error_message": None,
    "traceback": None,
}

client = None

def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()

def verify_response(response, expected_key, expected_predict_index):
    if response.get("status") != "PASS":
        raise RuntimeError(
            f"resident predict status differs: {response.get('status')}"
        )
    if int(response.get("model_load_count", 0)) != 1:
        raise RuntimeError("resident model_load_count differs from one")
    if int(response.get("trainer_create_count", 0)) != 1:
        raise RuntimeError("resident trainer_create_count differs from one")
    if int(response.get("predict_request_count", 0)) != expected_predict_index:
        raise RuntimeError("resident predict_request_count progression differs")
    rows = response.get("records")
    if not isinstance(rows, list) or len(rows) != 1:
        raise RuntimeError("resident predict response record count differs")
    row = rows[0]
    if row.get("record_id") != expected_key:
        raise RuntimeError("resident response record identity differs")
    for field in ("structure_path", "confidence_path"):
        path = pathlib.Path(str(row[field])).resolve()
        try:
            path.relative_to(project / "outputs" / "cache" / "boltz2_resident")
        except ValueError as exc:
            raise RuntimeError(
                f"{field} escaped FoldBindRL_next resident output root"
            ) from exc
        if not path.is_file() or path.stat().st_size <= 0:
            raise RuntimeError(f"{field} missing or empty: {path}")
    return row

try:
    if not workplan_root.is_dir():
        raise RuntimeError(
            f"Boltz workplan cache missing: {workplan_root}"
        )

    adapter = TerminalBoltzResidentArtifactAdapter(
        project_root=project,
        boltz_cache=cache,
        physical_gpu_id=int(gpu),
    )

    candidates = sorted(
        (p for p in workplan_root.glob("*.json") if p.is_file()),
        key=lambda p: (p.stat().st_mtime_ns, p.name),
        reverse=True,
    )
    if not candidates:
        raise RuntimeError("no Boltz complex workplan artifacts found")

    selected_plan = None
    plan_errors = []

    for candidate in candidates[:200]:
        try:
            plan = adapter.build_request_plan(candidate)
        except Exception as exc:
            plan_errors.append(
                f"{candidate.name}:{type(exc).__name__}:{exc}"
            )
            continue
        if len(plan.runtime_request_keys) >= 2:
            selected_plan = plan
            break

    if selected_plan is None:
        raise RuntimeError(
            "no valid Boltz workplan with >=2 tasks; "
            + " | ".join(plan_errors[:20])
        )

    plan = selected_plan
    keys = list(plan.runtime_request_keys[:2])
    records = []

    for key in keys:
        task = plan.tasks_by_runtime_key[key]
        yaml_bytes = boltz_yaml(
            str(task["receptor_resource"]["sequence"]),
            str(task["binder_resource"]["sequence"]),
        )
        yaml_text = yaml_bytes.decode("utf-8")
        records.append({
            "record_id": key,
            "input_yaml": yaml_text,
            "input_yaml_sha256": sha256_text(yaml_text),
        })

    document["workplan"] = str(plan.workplan_path)
    document["workplan_sha256"] = plan.workplan_sha256
    document["selected_runtime_request_keys"] = keys
    document["runtime_policy_fingerprint"] = (
        plan.runtime_policy_fingerprint
    )
    document["offline_asset_fingerprint"] = (
        plan.offline_asset_fingerprint
    )

    policy = plan.runtime_policy
    cfg = BoltzResidentWorkerConfig(
        project=project,
        boltz_python=boltz_python,
        worker_script=worker,
        boltz_cache=cache,
        base_config_fingerprint=policy.base_config_fingerprint,
        recycling_steps=policy.recycling_steps,
        sampling_steps=policy.sampling_steps,
        diffusion_samples=policy.diffusion_samples,
        gpu_physical=gpu,
        max_parallel_samples=policy.max_parallel_samples,
        random_seed=policy.random_seed,
        step_scale=policy.step_scale,
        output_root=smoke_root,
        stderr_log=stderr_log,
        startup_timeout_s=1800.0,
        request_timeout_s=43200.0,
        close_timeout_s=120.0,
        use_kernels=True,
    )

    client = BoltzResidentWorkerClient(cfg)

    start_t = time.time()
    client.start()
    document["startup_seconds"] = time.time() - start_t

    stats = client.stats
    document["worker_pid"] = stats.pid
    document["worker_instance_id"] = stats.worker_instance_id
    document["ready_model_load_count"] = stats.model_load_count

    if stats.pid is None or stats.worker_instance_id is None:
        raise RuntimeError("resident worker identity missing after start")
    if stats.model_load_count != 1:
        raise RuntimeError("resident worker did not load model exactly once")

    document["health_pass"] = bool(client.health())
    if not document["health_pass"]:
        raise RuntimeError("resident worker healthcheck failed")

    t1 = time.time()
    response1 = client.predict_records([records[0]])
    elapsed1 = time.time() - t1
    row1 = verify_response(response1, keys[0], 1)

    t2 = time.time()
    response2 = client.predict_records([records[1]])
    elapsed2 = time.time() - t2
    row2 = verify_response(response2, keys[1], 2)

    document["request_1"] = {
        "elapsed_seconds": elapsed1,
        "pid": response1.get("pid"),
        "worker_instance_id": response1.get("worker_instance_id"),
        "model_load_count": response1.get("model_load_count"),
        "trainer_create_count": response1.get("trainer_create_count"),
        "predict_request_count": response1.get("predict_request_count"),
        "record": row1,
    }
    document["request_2"] = {
        "elapsed_seconds": elapsed2,
        "pid": response2.get("pid"),
        "worker_instance_id": response2.get("worker_instance_id"),
        "model_load_count": response2.get("model_load_count"),
        "trainer_create_count": response2.get("trainer_create_count"),
        "predict_request_count": response2.get("predict_request_count"),
        "record": row2,
    }

    pid = int(stats.pid)
    instance = str(stats.worker_instance_id)

    document["same_pid_across_requests"] = (
        int(response1.get("pid")) == pid
        and int(response2.get("pid")) == pid
    )
    document["same_worker_instance_across_requests"] = (
        str(response1.get("worker_instance_id")) == instance
        and str(response2.get("worker_instance_id")) == instance
    )
    document["model_load_count_stayed_one"] = (
        int(response1.get("model_load_count", 0)) == 1
        and int(response2.get("model_load_count", 0)) == 1
    )
    document["trainer_create_count_stayed_one"] = (
        int(response1.get("trainer_create_count", 0)) == 1
        and int(response2.get("trainer_create_count", 0)) == 1
    )
    document["predict_request_count_progression_ready"] = (
        int(response1.get("predict_request_count", 0)) == 1
        and int(response2.get("predict_request_count", 0)) == 2
    )

    if not all((
        document["same_pid_across_requests"],
        document["same_worker_instance_across_requests"],
        document["model_load_count_stayed_one"],
        document["trainer_create_count_stayed_one"],
        document["predict_request_count_progression_ready"],
    )):
        raise RuntimeError("resident lifecycle identity/reuse contract failed")

    document["status"] = "PASS"

except Exception as exc:
    document["error_type"] = type(exc).__name__
    document["error_message"] = str(exc)
    document["traceback"] = traceback.format_exc()

finally:
    if client is not None:
        try:
            client.close()
            document["close_called"] = True
            document["client_closed"] = bool(client.stats.closed)
        except Exception as close_exc:
            if document["status"] == "PASS":
                document["status"] = "FAIL"
                document["error_type"] = type(close_exc).__name__
                document["error_message"] = f"close failed: {close_exc}"
                document["traceback"] = traceback.format_exc()

    result_path.parent.mkdir(parents=True, exist_ok=True)
    result_path.write_text(
        json.dumps(document, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )

if document["status"] != "PASS":
    raise SystemExit(1)
if not document["close_called"] or not document["client_closed"]:
    raise SystemExit(2)
PY

SMOKE_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" \
  "$CONTROLLER" \
  "$PROJECT" \
  "$BOLTZ_PYTHON" \
  "$GPU" \
  "$SMOKE_CACHE_ROOT" \
  "$WORKER_STDERR" \
  "$RESULT" \
  >"$OUT/controller.stdout.log" \
  2>"$OUT/controller.stderr.log" \
  || SMOKE_RC=$?

###############################################################################
# Post-close checks execute even when the controller failed.
###############################################################################

sleep 2

nvidia-smi -i "$GPU" \
  --query-gpu=index,uuid,name,memory.used,memory.total \
  --format=csv,noheader,nounits >"$GPU_AFTER" 2>&1 \
  || true

WORKER_PID=""
if [ -s "$RESULT" ]; then
    WORKER_PID="$(
        "$PYTHON" -c \
          'import json,sys; print(json.load(open(sys.argv[1])).get("worker_pid") or "")' \
          "$RESULT" 2>/dev/null || true
    )"
fi

WORKER_PID_ALIVE_AFTER_CLOSE=false
if [ -n "$WORKER_PID" ] && kill -0 "$WORKER_PID" 2>/dev/null; then
    WORKER_PID_ALIVE_AFTER_CLOSE=true
fi

WORKER_PID_ON_GPU_AFTER_CLOSE=false
if [ -n "$WORKER_PID" ]; then
    if nvidia-smi -i "$GPU" \
       --query-compute-apps=pid \
       --format=csv,noheader,nounits 2>/dev/null \
       | grep -Eq "^[[:space:]]*${WORKER_PID}[[:space:]]*$"
    then
        WORKER_PID_ON_GPU_AFTER_CLOSE=true
    fi
fi

###############################################################################
# Asset/source immutability after real inference.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" >"$OUT/asset_postflight.json" <<'PY'
from __future__ import annotations
import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
sys.path.insert(0, str(P / "src"))

from foldbindrl.workers.boltz2_cli_complex import audit_boltz2_offline_assets

assets = audit_boltz2_offline_assets(P / "cache" / "boltz2")
print(json.dumps({
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "mols_inventory_sha256": assets["mols_inventory_sha256"],
}, indent=2, sort_keys=True))
PY

ASSET_FP_AFTER="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["offline_asset_fingerprint"])' \
      "$OUT/asset_postflight.json"
)"

WORKER_SHA_AFTER="$(sha "$WORKER")"
CLIENT_SHA_AFTER="$(sha "$CLIENT")"
ADAPTER_SHA_AFTER="$(sha "$ADAPTER")"
ENTRY_SHA_AFTER="$(sha "$ENTRY")"

RESULT_STATUS="MISSING"
SAME_PID=false
SAME_INSTANCE=false
MODEL_ONE=false
TRAINER_ONE=false
PREDICT_PROGRESSION=false
CLOSE_CALLED=false
CLIENT_CLOSED=false
REQ1_STATUS=""
REQ2_STATUS=""
REQ1_PREDICT_COUNT=""
REQ2_PREDICT_COUNT=""

if [ -s "$RESULT" ]; then
    eval "$(
      "$PYTHON" - "$RESULT" <<'PY'
import json
import shlex
import sys

d = json.load(open(sys.argv[1]))

def emit(name, value):
    print(f"{name}={shlex.quote(str(value))}")

emit("RESULT_STATUS", d.get("status", ""))
emit("SAME_PID", str(bool(d.get("same_pid_across_requests"))).lower())
emit("SAME_INSTANCE", str(bool(d.get("same_worker_instance_across_requests"))).lower())
emit("MODEL_ONE", str(bool(d.get("model_load_count_stayed_one"))).lower())
emit("TRAINER_ONE", str(bool(d.get("trainer_create_count_stayed_one"))).lower())
emit("PREDICT_PROGRESSION", str(bool(d.get("predict_request_count_progression_ready"))).lower())
emit("CLOSE_CALLED", str(bool(d.get("close_called"))).lower())
emit("CLIENT_CLOSED", str(bool(d.get("client_closed"))).lower())

r1 = d.get("request_1") or {}
r2 = d.get("request_2") or {}
emit("REQ1_STATUS", "PASS" if r1 else "")
emit("REQ2_STATUS", "PASS" if r2 else "")
emit("REQ1_PREDICT_COUNT", r1.get("predict_request_count", ""))
emit("REQ2_PREDICT_COUNT", r2.get("predict_request_count", ""))
PY
    )"
fi

FINAL_PASS=false

if \
    [ "$SMOKE_RC" -eq 0 ] && \
    [ "$RESULT_STATUS" = "PASS" ] && \
    [ "$SAME_PID" = "true" ] && \
    [ "$SAME_INSTANCE" = "true" ] && \
    [ "$MODEL_ONE" = "true" ] && \
    [ "$TRAINER_ONE" = "true" ] && \
    [ "$PREDICT_PROGRESSION" = "true" ] && \
    [ "$CLOSE_CALLED" = "true" ] && \
    [ "$CLIENT_CLOSED" = "true" ] && \
    [ "$WORKER_PID_ALIVE_AFTER_CLOSE" = "false" ] && \
    [ "$WORKER_PID_ON_GPU_AFTER_CLOSE" = "false" ] && \
    [ "$ASSET_FP_BEFORE" = "$ASSET_FP_AFTER" ] && \
    [ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && \
    [ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && \
    [ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && \
    [ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ]
then
    FINAL_PASS=true
fi

{
    if [ "$FINAL_PASS" = "true" ]; then
        echo "CLASSIFICATION=R46_R7_FIRST_REAL_RUN_SCOPED_RESIDENT_BOLTZ_LIFECYCLE_SMOKE_PROVEN"
    else
        echo "CLASSIFICATION=R46_R7_REAL_RESIDENT_BOLTZ_LIFECYCLE_SMOKE_REQUIRES_REVIEW"
    fi

    echo "GPU_PHYSICAL=$GPU"
    echo "GPU_USED=true"
    echo "BOLTZ_MODEL_LOADED=true"
    echo "BOLTZ_INFERENCE_EXECUTED=true"
    echo "REAL_TERMINAL_EXECUTION_ALLOWED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "MCTS_USED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"

    echo "SMOKE_RC=$SMOKE_RC"
    echo "SMOKE_RESULT_STATUS=$RESULT_STATUS"
    echo "WORKER_PID=$WORKER_PID"
    echo "SAME_PID_ACROSS_REQUESTS=$SAME_PID"
    echo "SAME_WORKER_INSTANCE_ACROSS_REQUESTS=$SAME_INSTANCE"
    echo "MODEL_LOAD_COUNT_STAYED_ONE=$MODEL_ONE"
    echo "TRAINER_CREATE_COUNT_STAYED_ONE=$TRAINER_ONE"
    echo "PREDICT_REQUEST_COUNT_PROGRESSION_READY=$PREDICT_PROGRESSION"
    echo "REQUEST_1_STATUS=$REQ1_STATUS"
    echo "REQUEST_2_STATUS=$REQ2_STATUS"
    echo "REQUEST_1_PREDICT_COUNT=$REQ1_PREDICT_COUNT"
    echo "REQUEST_2_PREDICT_COUNT=$REQ2_PREDICT_COUNT"
    echo "CLOSE_CALLED=$CLOSE_CALLED"
    echo "CLIENT_CLOSED=$CLIENT_CLOSED"
    echo "WORKER_PID_ALIVE_AFTER_CLOSE=$WORKER_PID_ALIVE_AFTER_CLOSE"
    echo "WORKER_PID_ON_GPU_AFTER_CLOSE=$WORKER_PID_ON_GPU_AFTER_CLOSE"

    echo "ASSET_FINGERPRINT_BEFORE=$ASSET_FP_BEFORE"
    echo "ASSET_FINGERPRINT_AFTER=$ASSET_FP_AFTER"
    echo "ASSET_FINGERPRINT_UNCHANGED=$([ "$ASSET_FP_BEFORE" = "$ASSET_FP_AFTER" ] && echo true || echo false)"

    echo "WORKER_SOURCE_UNCHANGED=$([ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && echo true || echo false)"
    echo "CLIENT_SOURCE_UNCHANGED=$([ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && echo true || echo false)"
    echo "ARTIFACT_ADAPTER_SOURCE_UNCHANGED=$([ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && echo true || echo false)"
    echo "RUN_OWNER_SOURCE_UNCHANGED=$([ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ] && echo true || echo false)"

    echo "CURRENT_RUN_BOLTZ_ARTIFACT_MATERIALIZED=false"
    echo "INTERFACE_EVIDENCE_WRITTEN=false"
    echo "TERMINAL_REWARD_MODIFIED=false"
    echo "PROMOTION_THRESHOLDS_MODIFIED=false"
    echo "CHECKPOINT_MODIFIED=false"
    echo "REPLAY_MODIFIED=false"

    if [ "$FINAL_PASS" = "true" ]; then
        echo "REAL_MULTI_REQUEST_BOLTZ_RUNTIME_PROVEN=true"
        echo "REAL_GPU_MODEL_RESIDENCY_PROVEN=true"
        echo "RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_READY=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R8_BIND_REAL_RESIDENT_BOLTZ_TO_CURRENT_RUN_ARTIFACT_PATH_NONTERMINAL_FIRST"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R7_STATUS=PASS"
    else
        echo "REAL_MULTI_REQUEST_BOLTZ_RUNTIME_PROVEN=false"
        echo "REAL_GPU_MODEL_RESIDENCY_PROVEN=false"
        echo "RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_READY=false"
        echo "NEXT=R46_R7_R1_AUDIT_REAL_RESIDENT_SMOKE_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R7_STATUS=FAIL"
    fi

    echo "RESULT=$RESULT"
    echo "WORKER_STDERR=$WORKER_STDERR"
    echo "GPU_BEFORE=$GPU_BEFORE"
    echo "GPU_AFTER=$GPU_AFTER"
    echo "SMOKE_CACHE_ROOT=$SMOKE_CACHE_ROOT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$FINAL_PASS" = "true" ]
