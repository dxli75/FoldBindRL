#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
BOLTZ_PYTHON="${BOLTZ_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"
GPU="${GPU:-3}"

STAGE="120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3"
STAMP="$(date +%Y%m%d_%H%M%S)"

OUT="$PROJECT/outputs/diagnostics/${STAGE}_resident_artifact_interface_binding_${STAMP}"
RUN_CACHE="$PROJECT/outputs/cache/boltz2_resident/${STAGE}_${STAMP}"
RESULT="$OUT/r8_result.json"
CONTROLLER="$OUT/run_r8.py"
WORKER_STDERR="$OUT/boltz_worker.stderr.log"
INTERFACE_STDOUT="$OUT/interface_evidence.stdout.json"
INTERFACE_STDERR="$OUT/interface_evidence.stderr.log"
GPU_BEFORE="$OUT/gpu_before.txt"
GPU_AFTER="$OUT/gpu_after.txt"

WORKER="$PROJECT/scripts/workers/boltz_resident_jsonl_worker.py"
CLIENT="$PROJECT/src/foldbindrl/runtime/boltz_resident_worker_client.py"
ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"
ENTRY="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
INTERFACE_CLI="$PROJECT/scripts/data/cache_boltz2_complex_interface_evidence.py"
CACHE="$PROJECT/cache/boltz2"

EXPECTED_WORKER_SHA="7e0084c35939eae301dfcf18ec866f2ebc0fb32190a7fa2d14030f817a68f5bc"
EXPECTED_CLIENT_SHA="9c73ebd62b8ea2b64ebb67ca0cd71f8690623d5f43b7d10ffa96c2c842c01ae9"
EXPECTED_ADAPTER_SHA="78e607b27babca39526262f887ad0e07d7afe04918874b171cd7eba014e27806"
EXPECTED_ENTRY_SHA="5d2974da6274113e33c0967842be45dd8780231439573bf86de4843604224c8f"
EXPECTED_INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

mkdir -p "$OUT" "$RUN_CACHE"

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
# Preflight: R46_R6_R1 source, R46_R6A assets, and R46_R7 real residency proof.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 2 "BOLTZ_PYTHON_NOT_EXECUTABLE"

for spec in \
    "$WORKER:$EXPECTED_WORKER_SHA" \
    "$CLIENT:$EXPECTED_CLIENT_SHA" \
    "$ADAPTER:$EXPECTED_ADAPTER_SHA" \
    "$ENTRY:$EXPECTED_ENTRY_SHA" \
    "$INTERFACE_CLI:$EXPECTED_INTERFACE_SHA"
do
    path="${spec%%:*}"
    expected="${spec##*:}"
    [ -s "$path" ] || fail 3 "FROZEN_RUNTIME_FILE_MISSING:$path"
    observed="$(sha "$path")"
    [ "$observed" = "$expected" ] \
        || fail 3 "FROZEN_RUNTIME_FILE_SHA_DIFFERS:$path:$observed"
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

LATEST_R7_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R7_real_resident_lifecycle_smoke_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R7_SUMMARY:-}" ] && [ -s "$LATEST_R7_SUMMARY" ] \
    || fail 4 "R46_R7_PASS_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R7_STATUS=PASS$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_STATUS_NOT_PASS"
grep -q '^REAL_MULTI_REQUEST_BOLTZ_RUNTIME_PROVEN=true$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_MULTI_REQUEST_NOT_PROVEN"
grep -q '^REAL_GPU_MODEL_RESIDENCY_PROVEN=true$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_GPU_RESIDENCY_NOT_PROVEN"
grep -q '^RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_READY=true$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_RESIDENT_RUNTIME_NOT_READY"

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
prov = json.loads(
    (cache / "ASSET_PROVENANCE_R46_R6A.json").read_text(encoding="utf-8")
)

ready = (
    prov.get("runtime_dependency_on_source") is False
    and prov.get("symlink_created") is False
    and prov.get("hardlink_created") is False
    and prov.get("offline_asset_fingerprint")
        == assets["offline_asset_fingerprint"]
)

print(json.dumps({
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "asset_ready": ready,
}, indent=2, sort_keys=True))
PY

grep -q '"asset_ready": true' "$OUT/asset_preflight.json" \
    || fail 4 "PROJECT_LOCAL_BOLTZ_ASSET_PREFLIGHT_FAILED"

ASSET_FP_BEFORE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["offline_asset_fingerprint"])' \
      "$OUT/asset_preflight.json"
)"

###############################################################################
# Shared GPU3 preflight.
#
# R46_R8_R1 is explicitly allowed to run concurrently with existing GPU3
# compute processes. Existing PIDs are observed only; no signal is ever sent.
# If memory contention causes CUDA OOM, only this R46_R8_R1 run fails.
###############################################################################

command -v nvidia-smi >/dev/null 2>&1 \
    || fail 5 "NVIDIA_SMI_NOT_FOUND"

nvidia-smi -i "$GPU" \
  --query-gpu=index,uuid,name,memory.used,memory.free,memory.total,utilization.gpu \
  --format=csv,noheader,nounits >"$GPU_BEFORE" 2>&1 \
  || fail 5 "GPU_QUERY_FAILED"

GPU_PROCS_BEFORE="$(
    nvidia-smi -i "$GPU" \
      --query-compute-apps=pid \
      --format=csv,noheader,nounits 2>/dev/null \
    | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$' \
    | tr -d ' ' \
    | paste -sd, - \
    || true
)"

GPU_PROCESS_DETAIL_BEFORE="$OUT/gpu_processes_before.txt"
nvidia-smi -i "$GPU" \
  --query-compute-apps=pid,process_name,used_gpu_memory \
  --format=csv,noheader,nounits \
  >"$GPU_PROCESS_DETAIL_BEFORE" 2>&1 || true

echo "GPU_${GPU}_SHARED_MODE=true"
echo "GPU_${GPU}_CONCURRENT_PROCESS_PIDS_BEFORE=${GPU_PROCS_BEFORE:-}"
echo "GPU_${GPU}_FOREIGN_PROCESS_TERMINATION_ALLOWED=false"

###############################################################################
# Controller:
# 1. Select a genuine existing workplan whose entire runtime-key inventory is
#    currently cache-missing. Prefer exactly two tasks, cap at four tasks.
# 2. Execute all pending tasks in ONE real resident request.
# 3. Materialize existing BOLTZ2_EVIDENCE_CONTRACT + BOLTZ2_RUN_CONTRACT.
# 4. Close worker before downstream interface-evidence production.
###############################################################################

cat >"$CONTROLLER" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys
import time
import traceback

project = pathlib.Path(sys.argv[1]).resolve()
boltz_python = pathlib.Path(sys.argv[2]).resolve()
gpu = str(sys.argv[3])
run_cache = pathlib.Path(sys.argv[4]).resolve()
worker_stderr = pathlib.Path(sys.argv[5]).resolve()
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
from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
    sha256_file,
)
from foldbindrl.workers.boltz2_cli_complex import (
    BOLTZ2_EVIDENCE_CONTRACT,
    BOLTZ2_RUN_CONTRACT,
    Boltz2EvidenceStore,
)

workplan_root = (project / "cache" / "boltz2_complex_workplans").resolve()
cache = (project / "cache" / "boltz2").resolve()
worker = (
    project
    / "scripts"
    / "workers"
    / "boltz_resident_jsonl_worker.py"
).resolve()

doc = {
    "contract": "r46-r8-resident-boltz-current-run-artifact-binding-v1",
    "status": "FAIL",
    "selected_workplan": None,
    "selected_workplan_sha256": None,
    "selected_target_id": None,
    "selected_task_count": 0,
    "selected_pending_count": 0,
    "selected_runtime_request_keys": [],
    "worker_started": False,
    "worker_pid": None,
    "worker_instance_id": None,
    "worker_predict_request_count": None,
    "worker_model_load_count": None,
    "worker_trainer_create_count": None,
    "worker_closed": False,
    "run_artifact_path": None,
    "run_artifact_sha256": None,
    "run_artifact_record_count": 0,
    "run_contract_verified": False,
    "evidence_record_count_verified": 0,
    "resident_evidence_identity_verified": False,
    "terminal_evaluation_started": False,
    "mcts_backup_started": False,
    "replay_written": False,
    "training_started": False,
    "error_type": None,
    "error_message": None,
    "traceback": None,
}

client = None

try:
    if not workplan_root.is_dir():
        raise RuntimeError(f"workplan root missing: {workplan_root}")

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
        raise RuntimeError("no existing Boltz workplans found")

    ranked = []
    rejected = []

    for candidate in candidates[:500]:
        try:
            plan = adapter.build_request_plan(candidate)
        except Exception as exc:
            rejected.append(
                f"{candidate.name}:{type(exc).__name__}:{exc}"
            )
            continue

        total = len(plan.runtime_request_keys)
        pending = len(plan.pending_records)

        # R46_R8 must bind new real resident output, not merely repackage
        # an old evidence-cache hit. Keep the whole workplan fresh so the
        # resulting FULL run artifact has one provenance source.
        if (
            1 <= total <= 4
            and pending == total
            and len(plan.cached_runtime_request_keys) == 0
        ):
            preference = (
                0 if total == 2 else 1,
                total,
                -candidate.stat().st_mtime_ns,
                candidate.name,
            )
            ranked.append((preference, plan))

    if not ranked:
        raise RuntimeError(
            "no genuine 1-4 task Boltz workplan with fully cache-missing "
            "runtime keys; R46_R8 refuses synthetic request identities. "
            + " | ".join(rejected[:12])
        )

    ranked.sort(key=lambda item: item[0])
    plan = ranked[0][1]

    doc["selected_workplan"] = str(plan.workplan_path)
    doc["selected_workplan_sha256"] = plan.workplan_sha256
    doc["selected_target_id"] = plan.target_id
    doc["selected_task_count"] = len(plan.runtime_request_keys)
    doc["selected_pending_count"] = len(plan.pending_records)
    doc["selected_runtime_request_keys"] = list(plan.runtime_request_keys)
    doc["runtime_policy_fingerprint"] = plan.runtime_policy_fingerprint
    doc["offline_asset_fingerprint"] = plan.offline_asset_fingerprint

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
        step_scale=policy.step_scale,
        random_seed=policy.random_seed,
        output_root=run_cache,
        stderr_log=worker_stderr,
        startup_timeout_s=1800.0,
        request_timeout_s=43200.0,
        close_timeout_s=120.0,
        use_kernels=True,
    )

    client = BoltzResidentWorkerClient(cfg)

    start_t = time.time()
    client.start()
    doc["worker_startup_seconds"] = time.time() - start_t
    doc["worker_started"] = True
    doc["worker_pid"] = client.stats.pid
    doc["worker_instance_id"] = client.stats.worker_instance_id

    if client.stats.model_load_count != 1:
        raise RuntimeError("resident worker model_load_count is not one")
    if not client.health():
        raise RuntimeError("resident worker healthcheck failed")

    predict_t = time.time()
    worker_response = client.predict_records(list(plan.pending_records))
    doc["worker_predict_seconds"] = time.time() - predict_t

    if worker_response.get("status") != "PASS":
        raise RuntimeError("resident worker prediction response failed")
    if int(worker_response.get("model_load_count", 0)) != 1:
        raise RuntimeError("resident worker reloaded the model")
    if int(worker_response.get("trainer_create_count", 0)) != 1:
        raise RuntimeError("resident worker trainer count differs")
    if int(worker_response.get("predict_request_count", 0)) != 1:
        raise RuntimeError("R46_R8 expects exactly one batch predict request")

    response_records = worker_response.get("records")
    if not isinstance(response_records, list):
        raise RuntimeError("resident response record inventory missing")
    if len(response_records) != len(plan.pending_records):
        raise RuntimeError("resident response record count differs")

    doc["worker_predict_request_count"] = int(
        worker_response["predict_request_count"]
    )
    doc["worker_model_load_count"] = int(
        worker_response["model_load_count"]
    )
    doc["worker_trainer_create_count"] = int(
        worker_response["trainer_create_count"]
    )

    artifact = adapter.materialize_run_artifact(
        plan,
        worker_response,
        write=True,
    )

    doc["run_artifact_path"] = str(artifact.path)
    doc["run_artifact_sha256"] = artifact.sha256
    doc["run_artifact_record_count"] = artifact.record_count

    run_path, run_doc = load_content_addressed(
        artifact.path,
        BOLTZ2_RUN_CONTRACT,
    )

    run_ready = (
        run_path.stem == artifact.sha256
        and run_doc.get("execution_scope") == "FULL"
        and run_doc.get("complex_prediction_stage_status") == "COMPLETE"
        and run_doc.get("complex_evaluation_status") == "PENDING"
        and run_doc.get("execution_mode")
            == "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1"
        and int(run_doc.get("selected_task_count", -1))
            == len(plan.runtime_request_keys)
        and int(run_doc.get("total_workplan_task_count", -1))
            == len(plan.runtime_request_keys)
        and int(run_doc.get("verified_record_count", -1))
            == len(plan.runtime_request_keys)
        and int(run_doc.get("prediction_request_count_executed", -1))
            == len(plan.runtime_request_keys)
        and int(run_doc.get("model_process_count", -1)) == 1
        and bool(run_doc.get("real_boltz_called")) is True
        and int(run_doc.get("resident_model_load_count", -1)) == 1
        and int(run_doc.get("mcts_backup_count", -1)) == 0
        and int(run_doc.get("native_terminal_tree_backup_count", -1)) == 0
        and int(run_doc.get("rl_replay_record_count", -1)) == 0
        and run_doc.get("production_mcts_eligible") is False
        and run_doc.get("production_rl_training_eligible") is False
    )
    if not run_ready:
        raise RuntimeError("resident Boltz run artifact contract differs")

    doc["run_contract_verified"] = True

    store = Boltz2EvidenceStore(project)
    evidence_ok = 0
    resident_identity_ok = True

    for key in plan.runtime_request_keys:
        record = store.load(key)
        if record is None:
            raise RuntimeError(f"resident evidence missing: {key}")
        if record.get("contract") != BOLTZ2_EVIDENCE_CONTRACT:
            raise RuntimeError("resident evidence contract differs")
        if record.get("prediction_status") != "COMPLETE":
            raise RuntimeError("resident evidence completion state differs")
        if record.get("real_model_called") is not True:
            raise RuntimeError("resident evidence lacks real-model marker")
        if int(record.get("resident_model_load_count", -1)) != 1:
            raise RuntimeError("resident evidence model-load marker differs")
        if int(record.get("resident_worker_pid", -1)) != int(
            worker_response["pid"]
        ):
            resident_identity_ok = False
        if str(record.get("resident_worker_instance_id")) != str(
            worker_response["worker_instance_id"]
        ):
            resident_identity_ok = False

        structure = store.structure_root / f"{key}.cif"
        if not structure.is_file():
            raise RuntimeError("resident evidence structure file missing")
        if sha256_file(structure) != record.get("structure_sha256"):
            raise RuntimeError("resident evidence structure SHA differs")
        evidence_ok += 1

    if not resident_identity_ok:
        raise RuntimeError("resident evidence worker identity differs")

    doc["evidence_record_count_verified"] = evidence_ok
    doc["resident_evidence_identity_verified"] = True
    doc["status"] = "PASS"

except Exception as exc:
    doc["error_type"] = type(exc).__name__
    doc["error_message"] = str(exc)
    doc["traceback"] = traceback.format_exc()

finally:
    if client is not None:
        try:
            client.close()
            doc["worker_closed"] = bool(client.stats.closed)
        except Exception as close_exc:
            if doc["status"] == "PASS":
                doc["status"] = "FAIL"
                doc["error_type"] = type(close_exc).__name__
                doc["error_message"] = f"worker close failed: {close_exc}"
                doc["traceback"] = traceback.format_exc()

    result_path.write_text(
        json.dumps(doc, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )

if doc["status"] != "PASS":
    raise SystemExit(1)
if not doc["worker_closed"]:
    raise SystemExit(2)
PY

RUNTIME_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" \
  "$CONTROLLER" \
  "$PROJECT" \
  "$BOLTZ_PYTHON" \
  "$GPU" \
  "$RUN_CACHE" \
  "$WORKER_STDERR" \
  "$RESULT" \
  >"$OUT/controller.stdout.log" \
  2>"$OUT/controller.stderr.log" \
  || RUNTIME_RC=$?

###############################################################################
# Close/GPU postflight before downstream interface evidence.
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


GPU_PROCS_AFTER="$(
    nvidia-smi -i "$GPU" \
      --query-compute-apps=pid \
      --format=csv,noheader,nounits 2>/dev/null \
    | grep -E '^[[:space:]]*[0-9]+[[:space:]]*$' \
    | tr -d ' ' \
    | paste -sd, - \
    || true
)"

GPU_PROCESS_DETAIL_AFTER="$OUT/gpu_processes_after.txt"
nvidia-smi -i "$GPU" \
  --query-compute-apps=pid,process_name,used_gpu_memory \
  --format=csv,noheader,nounits \
  >"$GPU_PROCESS_DETAIL_AFTER" 2>&1 || true

if [ "$RUNTIME_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R8_R1_SHARED_GPU3_RESIDENT_RUNTIME_OR_ARTIFACT_BINDING_FAILED"
        echo "RUNTIME_RC=$RUNTIME_RC"
        echo "WORKER_PID=$WORKER_PID"
        echo "WORKER_PID_ALIVE_AFTER_CLOSE=$WORKER_PID_ALIVE_AFTER_CLOSE"
        echo "WORKER_PID_ON_GPU_AFTER_CLOSE=$WORKER_PID_ON_GPU_AFTER_CLOSE"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "RESULT=$RESULT"
        echo "WORKER_STDERR=$WORKER_STDERR"
        echo "CONTROLLER_STDERR=$OUT/controller.stderr.log"
        echo "NEXT=R46_R8_R2_AUDIT_SHARED_GPU3_RESIDENT_ARTIFACT_BINDING_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 20
fi

[ "$WORKER_PID_ALIVE_AFTER_CLOSE" = "false" ] \
    || fail 21 "WORKER_PID_STILL_ALIVE_AFTER_CLOSE"
[ "$WORKER_PID_ON_GPU_AFTER_CLOSE" = "false" ] \
    || fail 21 "WORKER_PID_STILL_ON_GPU_AFTER_CLOSE"

RUN_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["run_artifact_path"])' \
      "$RESULT"
)"
RUN_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["run_artifact_sha256"])' \
      "$RESULT"
)"
TARGET_ID="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["selected_target_id"])' \
      "$RESULT"
)"
RECORD_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["selected_task_count"])' \
      "$RESULT"
)"

TARGET_MANIFEST="$PROJECT/resources/targets/$TARGET_ID/manifests/target_manifest.json"
TARGET_PATCH="$PROJECT/resources/target_patches/$TARGET_ID/design_patch.yaml"

[ -s "$RUN_ARTIFACT" ] || fail 22 "CURRENT_RUN_BOLTZ_ARTIFACT_MISSING"
[ -s "$TARGET_MANIFEST" ] || fail 22 "TARGET_MANIFEST_MISSING:$TARGET_MANIFEST"
[ -s "$TARGET_PATCH" ] || fail 22 "TARGET_PATCH_MISSING:$TARGET_PATCH"

###############################################################################
# Existing exact interface-evidence producer consumes the new run artifact.
# This writes observe-only geometry evidence, not terminal reward.
###############################################################################

INTERFACE_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$INTERFACE_CLI" \
    --project-root "$PROJECT" \
    --boltz-run-artifact "$RUN_ARTIFACT" \
    --target-manifest "$TARGET_MANIFEST" \
    --target-patch "$TARGET_PATCH" \
    --expected-record-count "$RECORD_COUNT" \
    --write \
    >"$INTERFACE_STDOUT" \
    2>"$INTERFACE_STDERR" \
    || INTERFACE_RC=$?

if [ "$INTERFACE_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R8_R1_SHARED_GPU3_INTERFACE_EVIDENCE_CONSUMER_FAILED"
        echo "RUNTIME_RC=0"
        echo "INTERFACE_RC=$INTERFACE_RC"
        echo "CURRENT_RUN_BOLTZ_ARTIFACT_MATERIALIZED=true"
        echo "INTERFACE_EVIDENCE_WRITTEN=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "RUN_ARTIFACT=$RUN_ARTIFACT"
        echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
        echo "INTERFACE_STDERR=$INTERFACE_STDERR"
        echo "NEXT=R46_R8_R2_AUDIT_SHARED_GPU3_INTERFACE_EVIDENCE_CONSUMER_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 23
fi

INTERFACE_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$INTERFACE_STDOUT"
)"
INTERFACE_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$INTERFACE_STDOUT"
)"
INTERFACE_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$INTERFACE_STDOUT"
)"

[ "$INTERFACE_STATUS" = "PASS" ] \
    || fail 24 "INTERFACE_EVIDENCE_STATUS_NOT_PASS"
[ -s "$INTERFACE_ARTIFACT" ] \
    || fail 24 "INTERFACE_EVIDENCE_ARTIFACT_MISSING"

###############################################################################
# Final provenance / nonterminal audit.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$RESULT" \
  "$RUN_ARTIFACT" \
  "$RUN_SHA" \
  "$INTERFACE_ARTIFACT" \
  "$INTERFACE_SHA" \
  "$RECORD_COUNT" \
  >"$OUT/final_audit.json" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
result = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
run_path = pathlib.Path(sys.argv[3]).resolve()
run_sha = sys.argv[4]
interface_path = pathlib.Path(sys.argv[5]).resolve()
interface_sha = sys.argv[6]
expected_count = int(sys.argv[7])

sys.path.insert(0, str(P / "src"))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
    sha256_file,
)
from foldbindrl.workers.boltz2_cli_complex import BOLTZ2_RUN_CONTRACT

resolved_run_path, run = load_content_addressed(
    run_path,
    BOLTZ2_RUN_CONTRACT,
)
resolved_interface_path, interface = load_content_addressed(
    interface_path,
    "boltz2-complex-interface-evidence-collection-v1",
)

run_ready = (
    result.get("status") == "PASS"
    and result.get("run_contract_verified") is True
    and result.get("resident_evidence_identity_verified") is True
    and int(result.get("evidence_record_count_verified", -1))
        == expected_count
    and resolved_run_path.stem == run_sha
    and int(run.get("verified_record_count", -1)) == expected_count
    and run.get("execution_mode")
        == "RUN_SCOPED_RESIDENT_BOLTZ_INPROCESS_V1"
    and run.get("complex_evaluation_status") == "PENDING"
    and int(run.get("mcts_backup_count", -1)) == 0
    and int(run.get("native_terminal_tree_backup_count", -1)) == 0
    and int(run.get("rl_replay_record_count", -1)) == 0
    and run.get("production_mcts_eligible") is False
    and run.get("production_rl_training_eligible") is False
)

interface_ready = (
    resolved_interface_path.stem == interface_sha
    and interface.get("source_boltz_run_sha256") == run_sha
    and int(interface.get("record_count", -1)) == expected_count
    and interface.get("complex_interface_geometry_status") == "COMPLETE"
    and interface.get("terminal_reward_status")
        == "PENDING_METRIC_MAPPING_AND_THRESHOLD_FREEZE"
    and int(interface.get("mcts_backup_count", -1)) == 0
    and int(interface.get("rl_replay_record_count", -1)) == 0
    and interface.get("production_mcts_eligible") is False
    and interface.get("production_rl_training_eligible") is False
)

final_ready = run_ready and interface_ready

print(json.dumps({
    "run_artifact_sha256": run_sha,
    "run_artifact_record_count": expected_count,
    "run_artifact_contract_ready": run_ready,
    "interface_artifact_sha256": interface_sha,
    "interface_artifact_record_count":
        int(interface.get("record_count", -1)),
    "interface_artifact_contract_ready": interface_ready,
    "terminal_reward_status":
        interface.get("terminal_reward_status"),
    "mcts_backup_count":
        int(interface.get("mcts_backup_count", -1)),
    "rl_replay_record_count":
        int(interface.get("rl_replay_record_count", -1)),
    "current_run_artifact_to_interface_evidence_ready": final_ready,
}, indent=2, sort_keys=True))
PY

grep -q '"current_run_artifact_to_interface_evidence_ready": true' \
    "$OUT/final_audit.json" \
    || fail 25 "R46_R8_FINAL_ARTIFACT_CHAIN_AUDIT_FAILED"

###############################################################################
# Asset/source immutability after inference and evidence generation.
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
INTERFACE_CLI_SHA_AFTER="$(sha "$INTERFACE_CLI")"

FINAL_PASS=false
if \
    [ "$ASSET_FP_BEFORE" = "$ASSET_FP_AFTER" ] && \
    [ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && \
    [ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && \
    [ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && \
    [ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ] && \
    [ "$INTERFACE_CLI_SHA_AFTER" = "$EXPECTED_INTERFACE_SHA" ] && \
    [ "$WORKER_PID_ALIVE_AFTER_CLOSE" = "false" ] && \
    [ "$WORKER_PID_ON_GPU_AFTER_CLOSE" = "false" ]
then
    FINAL_PASS=true
fi

{
    if [ "$FINAL_PASS" = "true" ]; then
        echo "CLASSIFICATION=R46_R8_R1_SHARED_GPU3_REAL_RESIDENT_BOLTZ_CURRENT_RUN_ARTIFACT_AND_INTERFACE_EVIDENCE_CHAIN_PROVEN_NONTERMINAL"
    else
        echo "CLASSIFICATION=R46_R8_R1_SHARED_GPU3_POSTFLIGHT_IMMUTABILITY_OR_CLOSE_REVIEW_REQUIRED"
    fi

    echo "GPU_PHYSICAL=$GPU"
    echo "GPU_SHARED_MODE=true"
    echo "GPU_CONCURRENT_PROCESS_PIDS_BEFORE=${GPU_PROCS_BEFORE:-}"
    echo "GPU_CONCURRENT_PROCESS_PIDS_AFTER=${GPU_PROCS_AFTER:-}"
    echo "FOREIGN_GPU_PROCESS_SIGNAL_SENT=false"
    echo "FOREIGN_GPU_PROCESS_TERMINATED=false"
    echo "GPU_USED=true"
    echo "BOLTZ_MODEL_LOADED=true"
    echo "BOLTZ_INFERENCE_EXECUTED=true"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=true"

    echo "RUNTIME_RC=0"
    echo "INTERFACE_RC=0"
    echo "WORKER_PID=$WORKER_PID"
    echo "WORKER_PID_ALIVE_AFTER_CLOSE=$WORKER_PID_ALIVE_AFTER_CLOSE"
    echo "WORKER_PID_ON_GPU_AFTER_CLOSE=$WORKER_PID_ON_GPU_AFTER_CLOSE"

    echo "CURRENT_RUN_BOLTZ_ARTIFACT_MATERIALIZED=true"
    echo "CURRENT_RUN_BOLTZ_ARTIFACT=$RUN_ARTIFACT"
    echo "CURRENT_RUN_BOLTZ_ARTIFACT_SHA256=$RUN_SHA"
    echo "CURRENT_RUN_BOLTZ_RECORD_COUNT=$RECORD_COUNT"

    echo "INTERFACE_EVIDENCE_WRITTEN=true"
    echo "INTERFACE_EVIDENCE_ARTIFACT=$INTERFACE_ARTIFACT"
    echo "INTERFACE_EVIDENCE_ARTIFACT_SHA256=$INTERFACE_SHA"

    echo "RESIDENT_EVIDENCE_IDENTITY_VERIFIED=true"
    echo "CURRENT_RUN_ARTIFACT_TO_INTERFACE_EVIDENCE_READY=true"

    echo "ASSET_FINGERPRINT_UNCHANGED=$([ "$ASSET_FP_BEFORE" = "$ASSET_FP_AFTER" ] && echo true || echo false)"
    echo "WORKER_SOURCE_UNCHANGED=$([ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && echo true || echo false)"
    echo "CLIENT_SOURCE_UNCHANGED=$([ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && echo true || echo false)"
    echo "ARTIFACT_ADAPTER_SOURCE_UNCHANGED=$([ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && echo true || echo false)"
    echo "RUN_OWNER_SOURCE_UNCHANGED=$([ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ] && echo true || echo false)"
    echo "INTERFACE_PRODUCER_SOURCE_UNCHANGED=$([ "$INTERFACE_CLI_SHA_AFTER" = "$EXPECTED_INTERFACE_SHA" ] && echo true || echo false)"

    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "REAL_TERMINAL_EXECUTION_ALLOWED=false"
    echo "TERMINAL_REWARD_MODIFIED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "MCTS_USED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    echo "CHECKPOINT_MODIFIED=false"
    echo "PROMOTION_THRESHOLDS_MODIFIED=false"

    if [ "$FINAL_PASS" = "true" ]; then
        echo "RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_READY=true"
        echo "CURRENT_RUN_BOLTZ_ARTIFACT_CONTRACT_READY=true"
        echo "INTERFACE_EVIDENCE_RUNTIME_INPUT_READY=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R9_BIND_REAL_CURRENT_RUN_BOLTZ_ARTIFACT_INTO_CONTROLLED_TERMINAL_EVALUATION_WITH_BACKUP_STILL_DISABLED"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3_STATUS=PASS"
    else
        echo "NEXT=R46_R8_R2_AUDIT_SHARED_GPU3_POSTFLIGHT_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3_STATUS=FAIL"
    fi

    echo "R8_RESULT=$RESULT"
    echo "FINAL_AUDIT=$OUT/final_audit.json"
    echo "WORKER_STDERR=$WORKER_STDERR"
    echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
    echo "INTERFACE_STDERR=$INTERFACE_STDERR"
    echo "GPU_BEFORE=$GPU_BEFORE"
    echo "GPU_AFTER=$GPU_AFTER"
    echo "GPU_PROCESS_DETAIL_BEFORE=$GPU_PROCESS_DETAIL_BEFORE"
    echo "GPU_PROCESS_DETAIL_AFTER=$GPU_PROCESS_DETAIL_AFTER"
    echo "RUN_CACHE=$RUN_CACHE"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$FINAL_PASS" = "true" ]
