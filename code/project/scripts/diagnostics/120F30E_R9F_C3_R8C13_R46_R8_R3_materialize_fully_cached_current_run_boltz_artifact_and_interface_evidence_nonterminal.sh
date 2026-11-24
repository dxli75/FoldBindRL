#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R8_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_fully_cached_current_run_artifact_interface_chain_${STAMP}"

CONTROLLER="$OUT/materialize_cached_run.py"
RESULT="$OUT/materialize_result.json"
INTERFACE_STDOUT="$OUT/interface_evidence.stdout.json"
INTERFACE_STDERR="$OUT/interface_evidence.stderr.log"
FINAL_AUDIT="$OUT/final_audit.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py"
WORKER="$PROJECT/scripts/workers/boltz_resident_jsonl_worker.py"
CLIENT="$PROJECT/src/foldbindrl/runtime/boltz_resident_worker_client.py"
ENTRY="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
INTERFACE_CLI="$PROJECT/scripts/data/cache_boltz2_complex_interface_evidence.py"
CACHE="$PROJECT/cache/boltz2"

EXPECTED_WORKER_SHA="7e0084c35939eae301dfcf18ec866f2ebc0fb32190a7fa2d14030f817a68f5bc"
EXPECTED_CLIENT_SHA="9c73ebd62b8ea2b64ebb67ca0cd71f8690623d5f43b7d10ffa96c2c842c01ae9"
EXPECTED_ADAPTER_SHA="78e607b27babca39526262f887ad0e07d7afe04918874b171cd7eba014e27806"
EXPECTED_ENTRY_SHA="5d2974da6274113e33c0967842be45dd8780231439573bf86de4843604224c8f"
EXPECTED_INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

mkdir -p "$OUT"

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
# Preflight: frozen source, R46_R7 real residency proof, project-local assets.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

for spec in \
    "$WORKER:$EXPECTED_WORKER_SHA" \
    "$CLIENT:$EXPECTED_CLIENT_SHA" \
    "$ADAPTER:$EXPECTED_ADAPTER_SHA" \
    "$ENTRY:$EXPECTED_ENTRY_SHA" \
    "$INTERFACE_CLI:$EXPECTED_INTERFACE_SHA"
do
    path="${spec%%:*}"
    expected="${spec##*:}"
    [ -s "$path" ] || fail 3 "FROZEN_FILE_MISSING:$path"
    observed="$(sha "$path")"
    [ "$observed" = "$expected" ] \
        || fail 3 "FROZEN_FILE_SHA_DIFFERS:$path:$observed"
done

[ -d "$CACHE" ] || fail 4 "PROJECT_LOCAL_BOLTZ_CACHE_MISSING"
[ -s "$CACHE/ASSET_PROVENANCE_R46_R6A.json" ] \
    || fail 4 "BOLTZ_ASSET_PROVENANCE_MISSING"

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
    || fail 4 "R46_R7_NOT_PASS"
grep -q '^REAL_MULTI_REQUEST_BOLTZ_RUNTIME_PROVEN=true$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_REAL_MULTI_REQUEST_NOT_PROVEN"
grep -q '^REAL_GPU_MODEL_RESIDENCY_PROVEN=true$' "$LATEST_R7_SUMMARY" \
    || fail 4 "R46_R7_REAL_GPU_RESIDENCY_NOT_PROVEN"

###############################################################################
# Materialize a new current-run artifact from an existing fully cached workplan.
# No worker is started and no prediction is executed in this stage.
###############################################################################

cat >"$CONTROLLER" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys
import traceback

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2]).resolve()

sys.path.insert(0, str(project / "src"))
sys.path.insert(0, str(project))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
    sha256_file,
)
from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
    TerminalBoltzResidentArtifactAdapter,
)
from foldbindrl.workers.boltz2_cli_complex import (
    BOLTZ2_EVIDENCE_CONTRACT,
    BOLTZ2_RUN_CONTRACT,
    Boltz2EvidenceStore,
)

workplan_root = project / "cache" / "boltz2_complex_workplans"
boltz_cache = project / "cache" / "boltz2"

doc = {
    "contract": "r46-r8-r3-fully-cached-current-run-artifact-v1",
    "status": "FAIL",
    "selected_workplan": None,
    "selected_workplan_sha256": None,
    "selected_target_id": None,
    "selected_task_count": 0,
    "selected_cached_count": 0,
    "selected_pending_count": 0,
    "run_artifact_path": None,
    "run_artifact_sha256": None,
    "run_artifact_record_count": 0,
    "evidence_record_count_verified": 0,
    "all_evidence_real_model_called": False,
    "current_run_cache_hit_only": True,
    "resident_worker_started": False,
    "resident_prediction_executed": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "replay_written": False,
    "training_started": False,
    "error_type": None,
    "error_message": None,
    "traceback": None,
}

try:
    if not workplan_root.is_dir():
        raise RuntimeError(f"workplan root missing: {workplan_root}")

    adapter = TerminalBoltzResidentArtifactAdapter(
        project_root=project,
        boltz_cache=boltz_cache,
        physical_gpu_id=3,
    )

    candidates = sorted(
        (p for p in workplan_root.glob("*.json") if p.is_file()),
        key=lambda p: (p.stat().st_mtime_ns, p.name),
        reverse=True,
    )
    if not candidates:
        raise RuntimeError("no Boltz workplan artifacts found")

    eligible = []
    rejected = []

    for candidate in candidates:
        try:
            plan = adapter.build_request_plan(candidate)
        except Exception as exc:
            rejected.append(
                f"{candidate.name}:{type(exc).__name__}:{exc}"
            )
            continue

        total = len(plan.runtime_request_keys)
        cached = len(plan.cached_runtime_request_keys)
        pending = len(plan.pending_records)

        if total >= 1 and cached == total and pending == 0:
            eligible.append(
                (
                    total,
                    -candidate.stat().st_mtime_ns,
                    candidate.name,
                    plan,
                )
            )

    if not eligible:
        raise RuntimeError(
            "no fully cached Boltz workplan available; "
            + " | ".join(rejected[:20])
        )

    eligible.sort(key=lambda row: (row[0], row[1], row[2]))
    plan = eligible[0][3]

    doc["selected_workplan"] = str(plan.workplan_path)
    doc["selected_workplan_sha256"] = plan.workplan_sha256
    doc["selected_target_id"] = plan.target_id
    doc["selected_task_count"] = len(plan.runtime_request_keys)
    doc["selected_cached_count"] = len(plan.cached_runtime_request_keys)
    doc["selected_pending_count"] = len(plan.pending_records)
    doc["runtime_policy_fingerprint"] = plan.runtime_policy_fingerprint
    doc["offline_asset_fingerprint"] = plan.offline_asset_fingerprint

    if plan.pending_records:
        raise RuntimeError(
            "R46_R8_R3 selected a workplan that is not fully cached"
        )

    store = Boltz2EvidenceStore(project)
    verified = 0
    real_called = True

    for key in plan.runtime_request_keys:
        record = store.load(key)
        if record is None:
            raise RuntimeError(f"cached Boltz evidence missing: {key}")
        if record.get("contract") != BOLTZ2_EVIDENCE_CONTRACT:
            raise RuntimeError("cached Boltz evidence contract differs")
        if record.get("prediction_status") != "COMPLETE":
            raise RuntimeError("cached Boltz evidence is incomplete")
        if record.get("real_model_called") is not True:
            real_called = False

        structure = store.structure_root / f"{key}.cif"
        confidence = store.confidence_root / f"{key}.json"

        if not structure.is_file() or not confidence.is_file():
            raise RuntimeError("cached Boltz evidence payload missing")
        if sha256_file(structure) != record.get("structure_sha256"):
            raise RuntimeError("cached Boltz structure SHA differs")
        if sha256_file(confidence) != record.get("confidence_sha256"):
            raise RuntimeError("cached Boltz confidence SHA differs")

        verified += 1

    if not real_called:
        raise RuntimeError(
            "one or more cached Boltz evidence records lack real-model proof"
        )

    artifact = adapter.materialize_run_artifact(
        plan,
        None,
        write=True,
    )

    run_path, run_doc = load_content_addressed(
        artifact.path,
        BOLTZ2_RUN_CONTRACT,
    )

    expected_count = len(plan.runtime_request_keys)
    run_ready = (
        run_path.stem == artifact.sha256
        and artifact.record_count == expected_count
        and run_doc.get("execution_scope") == "FULL"
        and run_doc.get("complex_prediction_stage_status") == "COMPLETE"
        and run_doc.get("complex_evaluation_status") == "PENDING"
        and int(run_doc.get("selected_task_count", -1)) == expected_count
        and int(run_doc.get("total_workplan_task_count", -1)) == expected_count
        and int(run_doc.get("verified_record_count", -1)) == expected_count
        and int(run_doc.get("cache_hit_count_before_execution", -1))
            == expected_count
        and int(run_doc.get("prediction_request_count_executed", -1)) == 0
        and int(run_doc.get("model_process_count", -1)) == 0
        and run_doc.get("real_boltz_called") is False
        and run_doc.get("resident_worker_pid") is None
        and run_doc.get("resident_worker_instance_id") is None
        and int(run_doc.get("resident_model_load_count", -1)) == 0
        and int(run_doc.get("mcts_backup_count", -1)) == 0
        and int(run_doc.get("native_terminal_tree_backup_count", -1)) == 0
        and int(run_doc.get("rl_replay_record_count", -1)) == 0
        and run_doc.get("production_mcts_eligible") is False
        and run_doc.get("production_rl_training_eligible") is False
    )

    if not run_ready:
        raise RuntimeError(
            "fully cached current-run Boltz artifact contract differs"
        )

    doc["run_artifact_path"] = str(artifact.path)
    doc["run_artifact_sha256"] = artifact.sha256
    doc["run_artifact_record_count"] = artifact.record_count
    doc["evidence_record_count_verified"] = verified
    doc["all_evidence_real_model_called"] = real_called
    doc["run_artifact_contract_verified"] = True
    doc["status"] = "PASS"

except Exception as exc:
    doc["error_type"] = type(exc).__name__
    doc["error_message"] = str(exc)
    doc["traceback"] = traceback.format_exc()

result_path.write_text(
    json.dumps(doc, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

if doc["status"] != "PASS":
    raise SystemExit(1)
PY

MATERIALIZE_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$CONTROLLER" "$PROJECT" "$RESULT" \
  >"$OUT/materialize.stdout.log" \
  2>"$OUT/materialize.stderr.log" \
  || MATERIALIZE_RC=$?

if [ "$MATERIALIZE_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R8_R3_FULLY_CACHED_CURRENT_RUN_ARTIFACT_MATERIALIZATION_FAILED"
        echo "MATERIALIZE_RC=$MATERIALIZE_RC"
        echo "GPU_USED=false"
        echo "BOLTZ_INFERENCE_EXECUTED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RESULT=$RESULT"
        echo "MATERIALIZE_STDERR=$OUT/materialize.stderr.log"
        echo "NEXT=R46_R8_R4_AUDIT_FULLY_CACHED_ARTIFACT_MATERIALIZATION_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 20
fi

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
CACHED_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["selected_cached_count"])' \
      "$RESULT"
)"

TARGET_MANIFEST="$PROJECT/resources/targets/$TARGET_ID/manifests/target_manifest.json"
TARGET_PATCH="$PROJECT/resources/target_patches/$TARGET_ID/design_patch.yaml"

[ -s "$RUN_ARTIFACT" ] || fail 21 "CURRENT_RUN_BOLTZ_ARTIFACT_MISSING"
[ -s "$TARGET_MANIFEST" ] || fail 21 "TARGET_MANIFEST_MISSING:$TARGET_MANIFEST"
[ -s "$TARGET_PATCH" ] || fail 21 "TARGET_PATCH_MISSING:$TARGET_PATCH"

###############################################################################
# Existing frozen interface-evidence producer consumes the new current-run run.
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
        echo "CLASSIFICATION=R46_R8_R3_FULLY_CACHED_CURRENT_RUN_INTERFACE_EVIDENCE_FAILED"
        echo "MATERIALIZE_RC=0"
        echo "INTERFACE_RC=$INTERFACE_RC"
        echo "CURRENT_RUN_BOLTZ_ARTIFACT_MATERIALIZED=true"
        echo "GPU_USED=false"
        echo "BOLTZ_INFERENCE_EXECUTED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RUN_ARTIFACT=$RUN_ARTIFACT"
        echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
        echo "INTERFACE_STDERR=$INTERFACE_STDERR"
        echo "NEXT=R46_R8_R4_AUDIT_INTERFACE_EVIDENCE_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 22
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

[ "$INTERFACE_STATUS" = "PASS" ] || fail 23 "INTERFACE_STATUS_NOT_PASS"
[ -s "$INTERFACE_ARTIFACT" ] || fail 23 "INTERFACE_ARTIFACT_MISSING"

###############################################################################
# Final exact contract audit.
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
  >"$FINAL_AUDIT" <<'PY'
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
)
from foldbindrl.workers.boltz2_cli_complex import BOLTZ2_RUN_CONTRACT

resolved_run, run = load_content_addressed(
    run_path,
    BOLTZ2_RUN_CONTRACT,
)
resolved_interface, interface = load_content_addressed(
    interface_path,
    "boltz2-complex-interface-evidence-collection-v1",
)

run_ready = (
    result.get("status") == "PASS"
    and result.get("current_run_cache_hit_only") is True
    and result.get("resident_worker_started") is False
    and result.get("resident_prediction_executed") is False
    and result.get("all_evidence_real_model_called") is True
    and int(result.get("evidence_record_count_verified", -1))
        == expected_count
    and resolved_run.stem == run_sha
    and int(run.get("cache_hit_count_before_execution", -1))
        == expected_count
    and int(run.get("prediction_request_count_executed", -1)) == 0
    and int(run.get("model_process_count", -1)) == 0
    and run.get("real_boltz_called") is False
    and int(run.get("verified_record_count", -1)) == expected_count
    and run.get("complex_evaluation_status") == "PENDING"
    and int(run.get("mcts_backup_count", -1)) == 0
    and int(run.get("native_terminal_tree_backup_count", -1)) == 0
    and int(run.get("rl_replay_record_count", -1)) == 0
    and run.get("production_mcts_eligible") is False
    and run.get("production_rl_training_eligible") is False
)

interface_ready = (
    resolved_interface.stem == interface_sha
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
    "current_run_cache_hit_only": True,
    "real_resident_runtime_proven_separately_by_r46_r7": True,
    "resident_output_directly_materialized_in_this_stage": False,
    "run_artifact_contract_ready": run_ready,
    "run_artifact_sha256": run_sha,
    "run_artifact_record_count": expected_count,
    "interface_artifact_contract_ready": interface_ready,
    "interface_artifact_sha256": interface_sha,
    "interface_artifact_record_count":
        int(interface.get("record_count", -1)),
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
    "$FINAL_AUDIT" \
    || fail 24 "FINAL_ARTIFACT_INTERFACE_CHAIN_AUDIT_FAILED"

###############################################################################
# Frozen source check and quiet summary.
###############################################################################

WORKER_SHA_AFTER="$(sha "$WORKER")"
CLIENT_SHA_AFTER="$(sha "$CLIENT")"
ADAPTER_SHA_AFTER="$(sha "$ADAPTER")"
ENTRY_SHA_AFTER="$(sha "$ENTRY")"
INTERFACE_SHA_AFTER="$(sha "$INTERFACE_CLI")"

FINAL_PASS=false
if \
    [ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && \
    [ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && \
    [ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && \
    [ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ] && \
    [ "$INTERFACE_SHA_AFTER" = "$EXPECTED_INTERFACE_SHA" ]
then
    FINAL_PASS=true
fi

{
    if [ "$FINAL_PASS" = "true" ]; then
        echo "CLASSIFICATION=R46_R8_R3_FULLY_CACHED_CURRENT_RUN_BOLTZ_ARTIFACT_TO_INTERFACE_EVIDENCE_CHAIN_PROVEN_NONTERMINAL"
    else
        echo "CLASSIFICATION=R46_R8_R3_FROZEN_SOURCE_POSTFLIGHT_REVIEW_REQUIRED"
    fi

    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=true"
    echo "GPU_USED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    echo "MATERIALIZE_RC=0"
    echo "INTERFACE_RC=0"
    echo "CURRENT_RUN_CACHE_HIT_ONLY=true"
    echo "CURRENT_RUN_SELECTED_TASK_COUNT=$RECORD_COUNT"
    echo "CURRENT_RUN_CACHE_HIT_COUNT=$CACHED_COUNT"
    echo "CURRENT_RUN_PREDICTION_REQUEST_COUNT_EXECUTED=0"
    echo "CURRENT_RUN_MODEL_PROCESS_COUNT=0"

    echo "R46_R7_REAL_RESIDENT_RUNTIME_PROVEN=true"
    echo "R46_R7_REAL_MULTI_REQUEST_REUSE_PROVEN=true"
    echo "RESIDENT_OUTPUT_DIRECTLY_MATERIALIZED_IN_R46_R8_R3=false"

    echo "CURRENT_RUN_BOLTZ_ARTIFACT_MATERIALIZED=true"
    echo "CURRENT_RUN_BOLTZ_ARTIFACT=$RUN_ARTIFACT"
    echo "CURRENT_RUN_BOLTZ_ARTIFACT_SHA256=$RUN_SHA"

    echo "INTERFACE_EVIDENCE_WRITTEN=true"
    echo "INTERFACE_EVIDENCE_ARTIFACT=$INTERFACE_ARTIFACT"
    echo "INTERFACE_EVIDENCE_ARTIFACT_SHA256=$INTERFACE_SHA"
    echo "CURRENT_RUN_ARTIFACT_TO_INTERFACE_EVIDENCE_READY=true"

    echo "WORKER_SOURCE_UNCHANGED=$([ "$WORKER_SHA_AFTER" = "$EXPECTED_WORKER_SHA" ] && echo true || echo false)"
    echo "CLIENT_SOURCE_UNCHANGED=$([ "$CLIENT_SHA_AFTER" = "$EXPECTED_CLIENT_SHA" ] && echo true || echo false)"
    echo "ARTIFACT_ADAPTER_SOURCE_UNCHANGED=$([ "$ADAPTER_SHA_AFTER" = "$EXPECTED_ADAPTER_SHA" ] && echo true || echo false)"
    echo "RUN_OWNER_SOURCE_UNCHANGED=$([ "$ENTRY_SHA_AFTER" = "$EXPECTED_ENTRY_SHA" ] && echo true || echo false)"
    echo "INTERFACE_PRODUCER_SOURCE_UNCHANGED=$([ "$INTERFACE_SHA_AFTER" = "$EXPECTED_INTERFACE_SHA" ] && echo true || echo false)"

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
        echo "CURRENT_RUN_BOLTZ_ARTIFACT_CONTRACT_READY=true"
        echo "INTERFACE_EVIDENCE_RUNTIME_INPUT_READY=true"
        echo "R46_R9_CONTROLLED_TERMINAL_EVALUATION_INPUT_READY=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R9_EXECUTE_FIRST_CONTROLLED_REAL_TERMINAL_EVALUATION_WITH_NATIVE_BACKUP_DISABLED"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=PASS"
    else
        echo "R46_R9_CONTROLLED_TERMINAL_EVALUATION_INPUT_READY=false"
        echo "NEXT=R46_R8_R4_AUDIT_FROZEN_SOURCE_POSTFLIGHT_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=FAIL"
    fi

    echo "RESULT=$RESULT"
    echo "FINAL_AUDIT=$FINAL_AUDIT"
    echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
    echo "INTERFACE_STDERR=$INTERFACE_STDERR"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$FINAL_PASS" = "true" ]
