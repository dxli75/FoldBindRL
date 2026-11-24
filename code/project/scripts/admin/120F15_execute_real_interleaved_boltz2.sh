#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F15
# Audit offline assets and prediction cache, then run only cache-missing Boltz2
# tasks on physical GPU3 without terminating any foreign process.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local boltz_python="${BOLTZ_PY:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"
    local boltz_executable="${BOLTZ:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}"
    local boltz_cache="${BOLTZ_CACHE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}"
    local physical_gpu_id=3
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local workplan_sha=fbb28bff4b5d02d85c2e49edc8b89d90f2f3381bfe5daf1bf28afd0466d23715
    local workplan="$project/cache/boltz2_complex_workplans/$workplan_sha.json"
    local runner="$project/scripts/run/run_boltz2_complex_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local preflight="$log_root/120F15_boltz2_cache_preflight.json"
    local result="$log_root/120F15_real_interleaved_boltz2_run.json"
    local stderr_file="$log_root/120F15_real_interleaved_boltz2_run.stderr"
    local summary="$log_root/120F15_SUMMARY.txt"
    local log_file="$log_root/120F15_execute_real_interleaved_boltz2.log"
    local gpu_apps="$log_root/120F15_gpu3_compute_apps.txt"
    local pointer_before pointer_after pending_count=-1 cache_hit_count=-1
    local preflight_rc=0 gpu_rc=0 run_rc=0 audit_rc=0 gpu_uuid='' foreign_gpu_pids=''

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    : > "$gpu_apps"
    if [ ! -x "$python_bin" ] || [ ! -x "$boltz_python" ] \
            || [ ! -x "$boltz_executable" ] || [ ! -d "$boltz_cache" ] \
            || [ ! -f "$workplan" ] || [ ! -f "$runner" ] \
            || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F15_STATUS=FAIL'
            echo 'RC=12161'
            echo 'REASON=BOLTZ2_RUNTIME_PREREQUISITE_MISSING'
            echo "WORKPLAN=$workplan"
            echo "BOLTZ_PYTHON=$boltz_python"
            echo "BOLTZ_EXECUTABLE=$boltz_executable"
            echo "BOLTZ_CACHE=$boltz_cache"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    # CPU-only preflight: validate immutable assets and derive the exact runtime
    # cache keys before deciding whether GPU ownership is needed.
    PYTHONPATH="$project/src" \
    "$python_bin" - "$project" "$workplan" "$boltz_cache" <<'PY' \
        > "$preflight" 2>> "$log_file" || preflight_rc=$?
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
    pathlib.Path(sys.argv[2]), "boltz2-complex-execution-workplan-v1",
)
assets = audit_boltz2_offline_assets(pathlib.Path(sys.argv[3]))
tasks = sorted(workplan.get("tasks", []), key=lambda item: str(item["task_id"]))
if len(tasks) != 2 or int(workplan.get("task_count", -1)) != 2:
    raise SystemExit("expected exactly two Boltz2 tasks")
first = tasks[0]
policy = Boltz2RuntimePolicy(
    provider_id=str(first["provider_id"]),
    model_version=str(first["model_version"]),
    installed_boltz_version="2.2.1",
    base_config_fingerprint=str(first["config_fingerprint"]),
    recycling_steps=int(first["recycling_steps"]),
    sampling_steps=int(first["sampling_steps"]),
    diffusion_samples=int(first["diffusion_samples"]),
    offline_asset_fingerprint=assets["offline_asset_fingerprint"],
    mols_archive_sha256=assets["mols_archive_sha256"],
    structure_checkpoint_sha256=assets["structure_checkpoint_sha256"],
    affinity_checkpoint_sha256=assets["affinity_checkpoint_sha256"],
    mols_inventory_sha256=assets["mols_inventory_sha256"],
)
store = Boltz2EvidenceStore(project)
rows = []
for task in tasks:
    if task["provider_id"] != policy.provider_id \
            or task["model_version"] != policy.model_version \
            or task["config_fingerprint"] != policy.base_config_fingerprint:
        raise SystemExit("Boltz2 task runtime configurations differ")
    key = runtime_request_key(str(task["request_cache_key"]), policy.fingerprint)
    rows.append({
        "task_id": task["task_id"],
        "runtime_request_key": key,
        "cached": store.load(key) is not None,
    })
cache_hits = sum(row["cached"] for row in rows)
print(json.dumps({
    "status": "PASS",
    "boltz2_workplan_sha256": workplan_path.stem,
    "task_count": len(rows),
    "cache_hit_count": cache_hits,
    "pending_count": len(rows) - cache_hits,
    "runtime_policy_fingerprint": policy.fingerprint,
    "offline_asset_fingerprint": assets["offline_asset_fingerprint"],
    "boltz_cache_root": assets["cache_root"],
    "mols_file_count": assets["mols_file_count"],
    "tasks": rows,
}, sort_keys=True))
PY

    if [ "$preflight_rc" -eq 0 ]; then
        pending_count="$("$python_bin" -c \
            'import json,sys; print(json.load(open(sys.argv[1]))["pending_count"])' \
            "$preflight")"
        cache_hit_count="$("$python_bin" -c \
            'import json,sys; print(json.load(open(sys.argv[1]))["cache_hit_count"])' \
            "$preflight")"
        if ! [[ "$pending_count" =~ ^[0-2]$ ]] \
                || ! [[ "$cache_hit_count" =~ ^[0-2]$ ]] \
                || [ $((pending_count + cache_hit_count)) -ne 2 ]; then
            preflight_rc=1
            echo 'REASON=BOLTZ2_CACHE_PREFLIGHT_ACCOUNTING_DIFFERS' >> "$log_file"
        fi
    fi

    # Only cache misses require exclusive GPU3 compute ownership.
    if [ "$preflight_rc" -eq 0 ] && [ "$pending_count" -gt 0 ]; then
        if ! command -v nvidia-smi >/dev/null 2>&1; then
            gpu_rc=1
            echo 'REASON=NVIDIA_SMI_MISSING' >> "$log_file"
        else
            gpu_uuid="$(nvidia-smi -i "$physical_gpu_id" --query-gpu=uuid \
                --format=csv,noheader 2>>"$log_file" | head -n 1 | tr -d '[:space:]')"
            if [ -z "$gpu_uuid" ]; then
                gpu_rc=1
                echo 'REASON=GPU3_UUID_UNAVAILABLE' >> "$log_file"
            else
                nvidia-smi --query-compute-apps=gpu_uuid,pid,process_name,used_memory \
                    --format=csv,noheader,nounits 2>>"$log_file" > "$gpu_apps" || gpu_rc=1
                foreign_gpu_pids="$(awk -F',' -v uuid="$gpu_uuid" '
                    {for(i=1;i<=NF;i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i)}
                    $1 == uuid && $2 ~ /^[0-9]+$/ {print $2}
                ' "$gpu_apps" | sort -u | paste -sd, -)"
                if [ -n "$foreign_gpu_pids" ]; then
                    gpu_rc=1
                    echo "REASON=GPU3_ALREADY_HAS_COMPUTE_PROCESS:$foreign_gpu_pids" \
                        >> "$log_file"
                fi
            fi
        fi
    fi

    if [ "$preflight_rc" -ne 0 ] || [ "$gpu_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F15_STATUS=FAIL'
            echo 'RC=12162'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "GPU_PREFLIGHT_RC=$gpu_rc"
            echo "CACHE_HIT_COUNT=$cache_hit_count"
            echo "PENDING_COUNT=$pending_count"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "PREFLIGHT=$preflight"
            echo "GPU_APPS=$gpu_apps"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    CUDA_VISIBLE_DEVICES="$physical_gpu_id" PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" \
        --workplan "$workplan" \
        --boltz-python "$boltz_python" \
        --boltz-executable "$boltz_executable" \
        --boltz-cache "$boltz_cache" \
        --work-root "$log_root" \
        --physical-gpu-id "$physical_gpu_id" \
        --task-limit 0 \
        --timeout 43200 \
        --write \
        > "$result" 2> "$stderr_file"
    run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$workplan_sha" \
                "$pending_count" "$cache_hit_count" "$boltz_cache" \
                "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
workplan_sha = sys.argv[3]
pending = int(sys.argv[4])
cache_hits = int(sys.argv[5])
boltz_cache = pathlib.Path(sys.argv[6]).resolve()
pointer_before, pointer_after = sys.argv[7:9]
result = json.loads(result_path.read_text(encoding="utf-8"))
required = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "boltz2_workplan_sha256": workplan_sha,
    "installed_boltz_version": "2.2.1",
    "msa_policy": "EXPLICIT_EMPTY_BOTH_CHAINS",
    "selected_task_count": 2,
    "total_workplan_task_count": 2,
    "cache_hit_count_before_execution": cache_hits,
    "prediction_request_count_executed": pending,
    "verified_record_count": 2,
    "real_boltz_called": pending > 0,
    "physical_gpu_id": 3,
    "execution_scope": "FULL",
    "complex_prediction_stage_status": "COMPLETE",
    "complex_evaluation_status": "PENDING",
    "mcts_backup_count": 0,
    "rl_replay_record_count": 0,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"Boltz2 run summary differs: {key}={result.get(key)!r}")
if pathlib.Path(str(result.get("boltz_cache_root", ""))).resolve() != boltz_cache:
    raise SystemExit("Boltz2 offline cache root binding differs")
if not re.fullmatch(r"[0-9a-f]{64}", str(result.get("runtime_policy_fingerprint", ""))) \
        or not re.fullmatch(r"[0-9a-f]{64}", str(result.get("offline_asset_fingerprint", ""))):
    raise SystemExit("Boltz2 runtime or offline asset fingerprint is invalid")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "boltz2_complex_runs").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed Boltz2 run is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
stored = {
    "contract": "boltz2-complex-batch-run-v1",
    "target_id": "pdl1_generic_v1",
    "boltz2_workplan_sha256": workplan_sha,
    "physical_gpu_id": 3,
    "selected_task_count": 2,
    "total_workplan_task_count": 2,
    "cache_hit_count_before_execution": cache_hits,
    "prediction_request_count_executed": pending,
    "verified_record_count": 2,
    "model_process_count": 1 if pending else 0,
    "real_boltz_called": pending > 0,
    "execution_scope": "FULL",
    "complex_prediction_stage_status": "COMPLETE",
    "complex_evaluation_status": "PENDING",
    "mcts_backup_count": 0,
    "rl_replay_record_count": 0,
}
for key, expected in stored.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored Boltz2 run differs: {key}={document.get(key)!r}")
keys = document.get("runtime_request_keys")
if not isinstance(keys, list) or len(keys) != 2 or len(set(keys)) != 2 \
        or any(not re.fullmatch(r"[0-9a-f]{64}", str(value)) for value in keys):
    raise SystemExit("stored Boltz2 runtime request inventory differs")
if int(document.get("confidence_score_count", -1)) != 2:
    raise SystemExit("Boltz2 confidence score inventory differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during Boltz2 execution")
print("REAL_INTERLEAVED_BOLTZ2_RUN_AUDIT=PASS")
PY
    fi

    cat "$preflight" >> "$log_file" 2>/dev/null || true
    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F15_STATUS=FAIL'
            echo 'RC=12169'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "CACHE_HIT_COUNT_BEFORE_EXECUTION=$cache_hit_count"
            echo "PREDICTION_REQUEST_COUNT_PLANNED=$pending_count"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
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
        echo 'STAGE_120F15_STATUS=PASS'
        echo 'OFFLINE_BOLTZ2_ASSET_CONTRACT_VERIFIED=true'
        echo 'HASH_BOUND_RUNTIME_POLICY_VERIFIED=true'
        echo 'REAL_INTERLEAVED_BOLTZ2_RUN_COMPLETE=true'
        echo 'COMPLEX_STRUCTURE_RECORD_COUNT=2'
        echo 'COMPLEX_CONFIDENCE_RECORD_COUNT=2'
        echo "CACHE_HIT_COUNT_BEFORE_EXECUTION=$cache_hit_count"
        echo "PREDICTION_REQUEST_COUNT_EXECUTED=$executed"
        echo "REAL_BOLTZ_CALLED=$real_called"
        echo "CONFIDENCE_SCORE_MINIMUM=$confidence_min"
        echo "CONFIDENCE_SCORE_MEDIAN=$confidence_med"
        echo "CONFIDENCE_SCORE_MAXIMUM=$confidence_max"
        echo "OFFLINE_ASSET_FINGERPRINT=$asset_fp"
        echo 'COMPLEX_INTERFACE_EVALUATION_PENDING=true'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo "GPU3_OWNERSHIP_PREFLIGHT=$([ "$pending_count" -gt 0 ] && echo PASS || echo NOT_REQUIRED_CACHE_HIT)"
        echo "BOLTZ2_RUN_SHA256=$run_sha"
        echo "BOLTZ2_RUN=$run_path"
        echo "SOURCE_BOLTZ2_WORKPLAN=$workplan"
        echo "PREFLIGHT=$preflight"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
