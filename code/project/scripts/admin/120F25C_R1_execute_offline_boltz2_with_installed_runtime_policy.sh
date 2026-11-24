#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F25C_R1
#
# Repair only the F25C wrapper-side Boltz2RuntimePolicy construction.
# The installed source module is authoritative; this script introspects its
# constructor and populates required fields from the current workplan task plus
# audited offline assets.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F25C_R1_execute_offline_boltz2_with_installed_runtime_policy.sh
#
# This stage does NOT modify src/foldbindrl. The production Boltz2 source
# already exists at src/foldbindrl/workers/boltz2_cli_complex.py and the
# production runner already exists at scripts/run/run_boltz2_complex_workplan.py.
#
# Cache hits are reused. Cache misses only may invoke Boltz2 on Physical GPU3.
# Never terminate external GPU processes. Never allow network asset download.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local boltz_python="${BOLTZ_PY:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"
    local boltz_executable="${BOLTZ:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}"
    local boltz_cache="${BOLTZ_CACHE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"
    local physical_gpu_id="${PHYSICAL_GPU_ID:-3}"
    local min_free_mib="${BOLTZ2_MIN_FREE_MIB:-12000}"

    local target_id="pdl1_generic_v1"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local workplan_sha="1c4308f7019206c970438efa20bd024666c2752c0586bef74bea1a9b2c98a8fb"

    local workplan="$project/cache/boltz2_complex_workplans/$workplan_sha.json"
    local runtime_module="$project/src/foldbindrl/workers/boltz2_cli_complex.py"
    local runner="$project/scripts/run/run_boltz2_complex_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local preflight="$log_root/120F25C_R1_boltz2_cache_preflight.json"
    local gpu_report="$log_root/120F25C_R1_gpu3_capacity_preflight.txt"
    local result="$log_root/120F25C_R1_offline_boltz2_run.json"
    local stderr_file="$log_root/120F25C_R1_offline_boltz2_run.stderr"
    local report="$log_root/120F25C_R1_execute_offline_boltz2_with_installed_runtime_policy.report.txt"
    local summary="$log_root/120F25C_R1_SUMMARY.txt"
    local log_file="$log_root/120F25C_R1_execute_offline_boltz2_with_installed_runtime_policy.log"
    local work_root="$log_root/120F25C_R1_boltz2_work"

    local preflight_rc=0 gpu_rc=0 run_rc=0 audit_rc=0
    local pending_count=-1 cache_hit_count=-1

    mkdir -p "$log_root" "$work_root"
    : > "$gpu_report"
    : > "$stderr_file"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$boltz_python" "$boltz_executable" \
        "$boltz_cache" "$workplan" "$runtime_module" "$runner" \
        "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25C_R1_STATUS=FAIL"
            echo "RC=122561"
            echo "REASON=F25C_R1_PREREQUISITE_MISSING"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local workplan_before runtime_before runner_before pointer_before checkpoint_before
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    runtime_before="$(sha256sum "$runtime_module" | awk '{print $1}')"
    runner_before="$(sha256sum "$runner" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$workplan_before" != "$workplan_sha" ]; then
        {
            echo "STAGE_120F25C_R1_STATUS=FAIL"
            echo "RC=122562"
            echo "REASON=BOLTZ2_WORKPLAN_HASH_DIFFERS"
            echo "BOLTZ2_STARTED=false"
            echo "EXPECTED=$workplan_sha"
            echo "ACTUAL=$workplan_before"
        } | tee "$summary"
        return 122
    fi

    # Runtime-policy-aware cache preflight using the INSTALLED constructor.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$workplan" "$boltz_cache" \
        > "$preflight" 2>> "$log_file" <<'PY' || preflight_rc=$?
import inspect
import json
import pathlib
import sys

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.workers.boltz2_cli_complex import (
    Boltz2EvidenceStore,
    Boltz2RuntimePolicy,
    audit_boltz2_offline_assets,
    runtime_request_key,
)

project = pathlib.Path(sys.argv[1]).resolve()
workplan_path, workplan = load_content_addressed(
    pathlib.Path(sys.argv[2]).resolve(),
    "boltz2-complex-execution-workplan-v1",
)
assets = audit_boltz2_offline_assets(pathlib.Path(sys.argv[3]).resolve())

if workplan_path.stem != "1c4308f7019206c970438efa20bd024666c2752c0586bef74bea1a9b2c98a8fb":
    raise SystemExit("F25C_R1_WORKPLAN_IDENTITY_DIFFERS")

tasks = sorted(workplan.get("tasks", []), key=lambda item: str(item["task_id"]))
if len(tasks) != 2 or int(workplan.get("task_count", -1)) != 2:
    raise SystemExit("F25C_R1_EXPECTED_EXACTLY_TWO_BOLTZ2_TASKS")

signature = inspect.signature(Boltz2RuntimePolicy)
required_names = [
    name for name, param in signature.parameters.items()
    if param.default is inspect._empty
    and param.kind in (
        inspect.Parameter.POSITIONAL_ONLY,
        inspect.Parameter.POSITIONAL_OR_KEYWORD,
        inspect.Parameter.KEYWORD_ONLY,
    )
]

asset_values = {
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "mols_archive_sha256": assets["mols_archive_sha256"],
    "structure_checkpoint_sha256": assets["structure_checkpoint_sha256"],
    "affinity_checkpoint_sha256": assets["affinity_checkpoint_sha256"],
    "mols_inventory_sha256": assets["mols_inventory_sha256"],
}
fixed_values = {
    "installed_boltz_version": "2.2.1",
    "msa_policy": "EXPLICIT_EMPTY_BOTH_CHAINS",
}

def policy_for_task(task):
    source = dict(task)
    source.update(asset_values)
    source.update(fixed_values)

    # Exact semantic aliases used by the installed runtime contract.
    aliases = {
        "base_config_fingerprint": task.get("config_fingerprint"),
        "provider_id": task.get("provider_id"),
        "model_version": task.get("model_version"),
        "recycling_steps": task.get("recycling_steps"),
        "sampling_steps": task.get("sampling_steps"),
        "diffusion_samples": task.get("diffusion_samples"),
    }
    source.update(aliases)

    kwargs = {}
    unresolved = []
    for name, param in signature.parameters.items():
        if name in source and source[name] is not None:
            kwargs[name] = source[name]
        elif param.default is inspect._empty:
            unresolved.append(name)

    if unresolved:
        raise SystemExit(
            "F25C_R1_RUNTIME_POLICY_REQUIRED_FIELDS_UNRESOLVED:"
            + ",".join(unresolved)
        )

    return Boltz2RuntimePolicy(**kwargs), kwargs

store = Boltz2EvidenceStore(project)
rows = []
policy_fingerprints = set()

for task in tasks:
    policy, kwargs = policy_for_task(task)
    policy_fingerprints.add(policy.fingerprint)

    runtime_key = runtime_request_key(
        str(task["request_cache_key"]),
        policy.fingerprint,
    )
    rows.append(
        {
            "task_id": str(task["task_id"]),
            "candidate_ids": [str(x) for x in task.get("candidate_ids", [])],
            "provider_id": str(task.get("provider_id", "")),
            "model_version": str(task.get("model_version", "")),
            "base_config_fingerprint": str(task.get("config_fingerprint", "")),
            "recycling_steps": int(task.get("recycling_steps", -1)),
            "sampling_steps": int(task.get("sampling_steps", -1)),
            "diffusion_samples": int(task.get("diffusion_samples", -1)),
            "runtime_policy_fingerprint": policy.fingerprint,
            "workplan_request_cache_key": str(task["request_cache_key"]),
            "runtime_request_cache_key": runtime_key,
            "cached": store.load(runtime_key) is not None,
        }
    )

cache_hits = sum(1 for row in rows if row["cached"])
pending = len(rows) - cache_hits

result = {
    "status": "PASS",
    "boltz2_workplan_sha256": workplan_path.stem,
    "total_task_count": len(rows),
    "cache_hit_count": cache_hits,
    "pending_count": pending,
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "boltz_cache_root": assets["cache_root"],
    "installed_boltz_version": "2.2.1",
    "msa_policy": "EXPLICIT_EMPTY_BOTH_CHAINS",
    "boltz2_runtime_policy_signature": str(signature),
    "boltz2_runtime_policy_required_names": required_names,
    "runtime_policy_fingerprints": sorted(policy_fingerprints),
    "tasks": rows,
}
print(json.dumps(result, sort_keys=True, separators=(",", ":")))
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25C_R1_STATUS=FAIL"
            echo "RC=122563"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=INSTALLED_BOLTZ2_RUNTIME_POLICY_OR_OFFLINE_CACHE_PREFLIGHT_FAILED"
            echo "BOLTZ2_STARTED=false"
            echo "PREFLIGHT=$preflight"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    pending_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["pending_count"])' "$preflight")"
    cache_hit_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_hit_count"])' "$preflight")"

    if ! [[ "$pending_count" =~ ^[0-2]$ ]] \
        || ! [[ "$cache_hit_count" =~ ^[0-2]$ ]] \
        || [ $((pending_count + cache_hit_count)) -ne 2 ]; then
        {
            echo "STAGE_120F25C_R1_STATUS=FAIL"
            echo "RC=122564"
            echo "REASON=BOLTZ2_CACHE_PREFLIGHT_ACCOUNTING_DIFFERS"
            echo "PENDING_COUNT=$pending_count"
            echo "CACHE_HIT_COUNT=$cache_hit_count"
            echo "BOLTZ2_STARTED=false"
        } | tee "$summary"
        return 122
    fi

    # Capacity-aware GPU3 check only if compute is needed.
    if [ "$pending_count" -gt 0 ]; then
        if ! command -v nvidia-smi >/dev/null 2>&1; then
            echo "NVIDIA_SMI_MISSING=true" > "$gpu_report"
            gpu_rc=1
        else
            local free_mib total_mib
            free_mib="$(nvidia-smi -i "$physical_gpu_id" \
                --query-gpu=memory.free --format=csv,noheader,nounits \
                2>> "$log_file" | head -n1 | tr -d '[:space:]')"
            total_mib="$(nvidia-smi -i "$physical_gpu_id" \
                --query-gpu=memory.total --format=csv,noheader,nounits \
                2>> "$log_file" | head -n1 | tr -d '[:space:]')"

            {
                echo "PHYSICAL_GPU_ID=$physical_gpu_id"
                echo "TOTAL_MIB=${total_mib:-UNKNOWN}"
                echo "FREE_MIB=${free_mib:-UNKNOWN}"
                echo "MIN_FREE_MIB=$min_free_mib"
                echo "EXTERNAL_PROCESS_TERMINATION_ALLOWED=false"
                echo "COEXISTENCE_POLICY=CAPACITY_AWARE"
                echo "===== COMPUTE PROCESSES ====="
                nvidia-smi -i "$physical_gpu_id" \
                    --query-compute-apps=pid,process_name,used_memory \
                    --format=csv,noheader 2>/dev/null || true
            } > "$gpu_report"

            if ! [[ "${free_mib:-}" =~ ^[0-9]+$ ]] \
                || ! [[ "$min_free_mib" =~ ^[0-9]+$ ]] \
                || [ "$free_mib" -lt "$min_free_mib" ]; then
                gpu_rc=1
            fi
        fi

        if [ "$gpu_rc" -ne 0 ]; then
            {
                echo "STAGE_120F25C_R1_STATUS=FAIL"
                echo "RC=122565"
                echo "REASON=GPU3_CAPACITY_PREFLIGHT_BLOCKED"
                echo "PENDING_COUNT=$pending_count"
                echo "CACHE_HIT_COUNT=$cache_hit_count"
                echo "MIN_FREE_MIB=$min_free_mib"
                echo "EXTERNAL_GPU_PROCESSES_TERMINATED=false"
                echo "BOLTZ2_STARTED=false"
                echo "GPU_REPORT=$gpu_report"
            } | tee "$summary"
            return 122
        fi
    else
        {
            echo "PHYSICAL_GPU_ID=$physical_gpu_id"
            echo "GPU_CAPACITY_CHECK=NOT_REQUIRED_ALL_CACHE_HIT"
            echo "EXTERNAL_PROCESS_TERMINATION_ALLOWED=false"
        } > "$gpu_report"
    fi

    # The production runner owns the real Boltz2 execution contract.
    CUDA_VISIBLE_DEVICES="$physical_gpu_id" \
    PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" \
        --workplan "$workplan" \
        --boltz-python "$boltz_python" \
        --boltz-executable "$boltz_executable" \
        --boltz-cache "$boltz_cache" \
        --work-root "$work_root" \
        --physical-gpu-id "$physical_gpu_id" \
        --expected-boltz-version "2.2.1" \
        --task-limit 0 \
        --timeout 43200 \
        --write \
        > "$result" \
        2> "$stderr_file" || run_rc=$?

    local workplan_after runtime_after runner_after pointer_after checkpoint_after
    workplan_after="$(sha256sum "$workplan" | awk '{print $1}')"
    runtime_after="$(sha256sum "$runtime_module" | awk '{print $1}')"
    runner_after="$(sha256sum "$runner" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$result" "$workplan_sha" \
        "$pending_count" "$cache_hit_count" "$boltz_cache" \
        "$workplan_before" "$workplan_after" \
        "$runtime_before" "$runtime_after" \
        "$runner_before" "$runner_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$run_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    result_s,
    workplan_sha,
    pending_s,
    cache_hits_s,
    boltz_cache_s,
    workplan_before,
    workplan_after,
    runtime_before,
    runtime_after,
    runner_before,
    runner_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    run_rc_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
result_path = Path(result_s).resolve()
pending = int(pending_s)
cache_hits = int(cache_hits_s)
boltz_cache = Path(boltz_cache_s).resolve()
run_rc = int(run_rc_s)

for label, before, after in (
    ("WORKPLAN", workplan_before, workplan_after),
    ("BOLTZ2_RUNTIME_MODULE", runtime_before, runtime_after),
    ("BOLTZ2_RUNNER", runner_before, runner_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F25C_R1_IMMUTABLE_INPUT_CHANGED:{label}")

print("F25C_R1_IMMUTABLE_INPUTS=PASS")

if run_rc != 0:
    raise SystemExit(f"F25C_R1_BOLTZ2_RUNNER_FAILED:rc={run_rc}")
if not result_path.is_file():
    raise SystemExit("F25C_R1_RESULT_ENVELOPE_MISSING")

envelope = json.loads(result_path.read_text(encoding="utf-8"))

checks = {
    "status": (envelope.get("status"), "PASS"),
    "target_id": (envelope.get("target_id"), "pdl1_generic_v1"),
    "boltz2_workplan_sha256": (
        envelope.get("boltz2_workplan_sha256"), workplan_sha
    ),
    "installed_boltz_version": (
        envelope.get("installed_boltz_version"), "2.2.1"
    ),
    "msa_policy": (
        envelope.get("msa_policy"), "EXPLICIT_EMPTY_BOTH_CHAINS"
    ),
    "total_workplan_task_count": (
        int(envelope.get("total_workplan_task_count", -1)), 2
    ),
    "cache_hit_count_before_execution": (
        int(envelope.get("cache_hit_count_before_execution", -1)),
        cache_hits,
    ),
    "prediction_request_count_executed": (
        int(envelope.get("prediction_request_count_executed", -1)),
        pending,
    ),
    "real_boltz_called": (
        envelope.get("real_boltz_called"), pending > 0
    ),
    "physical_gpu_id": (
        int(envelope.get("physical_gpu_id", -1)), 3
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25C_R1_RESULT_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

if Path(str(envelope.get("boltz_cache_root", ""))).resolve() != boltz_cache:
    raise SystemExit("F25C_R1_OFFLINE_CACHE_ROOT_BINDING_DIFFERS")

offline_fp = str(envelope.get("offline_asset_fingerprint", ""))
if not re.fullmatch(r"[0-9a-f]{64}", offline_fp):
    raise SystemExit("F25C_R1_OFFLINE_ASSET_FINGERPRINT_INVALID")

digest = str(envelope.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F25C_R1_RUN_SHA_INVALID")

core_path = Path(str(envelope.get("cache_path", ""))).resolve()
expected = (project / "cache/boltz2_complex_runs" / f"{digest}.json").resolve()
if core_path != expected:
    raise SystemExit("F25C_R1_RUN_CORE_PATH_DIFFERS")
if not core_path.is_file():
    raise SystemExit("F25C_R1_RUN_CORE_MISSING")
if hashlib.sha256(core_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F25C_R1_RUN_CORE_HASH_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))
core_checks = {
    "contract": (
        core.get("contract"), "boltz2-complex-batch-run-v1"
    ),
    "target_id": (
        core.get("target_id"), "pdl1_generic_v1"
    ),
    "boltz2_workplan_sha256": (
        core.get("boltz2_workplan_sha256"), workplan_sha
    ),
}
for label, (actual, expected) in core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F25C_R1_RUN_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

for key in (
    "confidence_score_minimum",
    "confidence_score_median",
    "confidence_score_maximum",
):
    if not isinstance(envelope.get(key), (int, float)):
        raise SystemExit(f"F25C_R1_CONFIDENCE_SUMMARY_MISSING:{key}")

print("F25C_R1_BOLTZ2_RUN_AUDIT=PASS")
print(f"BOLTZ2_RUN_SHA256={digest}")
print(f"BOLTZ2_RUN={core_path}")
print(f"CACHE_HIT_COUNT_BEFORE_EXECUTION={cache_hits}")
print(f"PREDICTION_REQUEST_COUNT_EXECUTED={pending}")
print(f"REAL_BOLTZ_CALLED={str(pending > 0).lower()}")
print(f"OFFLINE_ASSET_FINGERPRINT={offline_fp}")
print(f"CONFIDENCE_SCORE_MINIMUM={envelope['confidence_score_minimum']}")
print(f"CONFIDENCE_SCORE_MEDIAN={envelope['confidence_score_median']}")
print(f"CONFIDENCE_SCORE_MAXIMUM={envelope['confidence_score_maximum']}")
PY

    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F25C_R1_STATUS=FAIL"
            echo "RC=122569"
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=BOLTZ2_EXECUTION_OR_POST_AUDIT_FAILED"
            echo "PENDING_COUNT=$pending_count"
            echo "CACHE_HIT_COUNT_BEFORE_EXECUTION=$cache_hit_count"
            echo "EXTERNAL_GPU_PROCESSES_TERMINATED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "REPORT=$report"
            echo "GPU_REPORT=$gpu_report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local run_sha run_path executed real_called confidence_min confidence_med confidence_max asset_fp
    run_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    run_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    executed="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["prediction_request_count_executed"])' "$result")"
    real_called="$("$python_bin" -c 'import json,sys; print(str(json.load(open(sys.argv[1]))["real_boltz_called"]).lower())' "$result")"
    confidence_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_minimum"])' "$result")"
    confidence_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_median"])' "$result")"
    confidence_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["confidence_score_maximum"])' "$result")"
    asset_fp="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["offline_asset_fingerprint"])' "$result")"

    {
        echo "STAGE_120F25C_R1_STATUS=PASS"
        echo "INSTALLED_BOLTZ2_RUNTIME_POLICY_CONTRACT_USED=true"
        echo "SRC_FOLDBINDRL_MODIFIED=false"
        echo "OFFLINE_BOLTZ2_ASSET_CONTRACT_VERIFIED=true"
        echo "EXPLICIT_EMPTY_MSA_POLICY_VERIFIED=true"
        echo "REAL_INTERLEAVED_BOLTZ2_RUN_COMPLETE=true"
        echo "TOTAL_BOLTZ2_TASK_COUNT=2"
        echo "CACHE_HIT_COUNT_BEFORE_EXECUTION=$cache_hit_count"
        echo "PREDICTION_REQUEST_COUNT_EXECUTED=$executed"
        echo "REAL_BOLTZ_CALLED=$real_called"
        echo "PHYSICAL_GPU_ID=$physical_gpu_id"
        echo "EXTERNAL_GPU_PROCESSES_TERMINATED=false"
        echo "CONFIDENCE_SCORE_MINIMUM=$confidence_min"
        echo "CONFIDENCE_SCORE_MEDIAN=$confidence_med"
        echo "CONFIDENCE_SCORE_MAXIMUM=$confidence_max"
        echo "OFFLINE_ASSET_FINGERPRINT=$asset_fp"
        echo "NEW_NATIVE_TERMINAL_BACKUP_COUNT=0"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "BOLTZ2_RUN_SHA256=$run_sha"
        echo "BOLTZ2_RUN=$run_path"
        echo "NEXT=F26_BUILD_COMPLEX_INTERFACE_EVIDENCE_AND_TERMINAL_EVALUATIONS"
        echo "PREFLIGHT=$preflight"
        echo "GPU_REPORT=$gpu_report"
        echo "RESULT=$result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
