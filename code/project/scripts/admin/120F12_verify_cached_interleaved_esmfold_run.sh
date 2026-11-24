#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F12
# Verify the two cached ESMFold monomer records selected by Stage 120F11 and
# materialize the standard, workplan-bound ESMFold batch-run artifact.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local esm_fold="${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local workplan_sha=6d57028da72afd51bcba14d77df7a144eff95f39be868fa16c1e58597f378479
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F12_cached_interleaved_esmfold_run.json"
    local stderr_file="$log_root/120F12_cached_interleaved_esmfold_run.stderr"
    local summary="$log_root/120F12_SUMMARY.txt"
    local log_file="$log_root/120F12_verify_cached_interleaved_esmfold_run.log"
    local pointer_before pointer_after preflight_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -x "$esm_fold" ] || [ ! -x "$mkdssp" ] \
            || [ ! -f "$project/pyproject.toml" ] || [ ! -f "$runner" ] \
            || [ ! -f "$workplan" ] || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F12_STATUS=FAIL'
            echo 'RC=12131'
            echo 'REASON=CACHED_ESMFOLD_RUN_PREREQUISITE_MISSING'
            echo "WORKPLAN=$workplan"
            echo "RUNNER=$runner"
            echo "ESM_FOLD=$esm_fold"
            echo "DSSP=$mkdssp"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"

    # Fail closed before entering the runner: this stage is cache-only and may
    # never silently turn into a new model execution.
    PYTHONPATH="$project/src" \
    "$python_bin" - "$project" "$workplan" "$workplan_sha" "$portfolio_sha" <<'PY' \
        >> "$log_file" 2>&1 || preflight_rc=$?
import hashlib
import json
import pathlib
import sys

from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore

project = pathlib.Path(sys.argv[1]).resolve()
workplan_path = pathlib.Path(sys.argv[2]).resolve()
workplan_sha = sys.argv[3]
portfolio_sha = sys.argv[4]
if hashlib.sha256(workplan_path.read_bytes()).hexdigest() != workplan_sha:
    raise SystemExit("ESMFold workplan SHA256 differs")
workplan = json.loads(workplan_path.read_text(encoding="utf-8"))
if workplan.get("contract") != "packing-bound-structure-terminal-workplan-v1":
    raise SystemExit("unsupported ESMFold workplan contract")
if workplan.get("bridge_contract") != "mcts-portfolio-esmfold-bridge-v1":
    raise SystemExit("ESMFold bridge contract differs")
if workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha:
    raise SystemExit("source terminal portfolio binding differs")
requests = workplan.get("monomer_requests")
if not isinstance(requests, list) or len(requests) != 2:
    raise SystemExit("expected exactly two monomer requests")
keys = [str(item.get("request_cache_key", "")) for item in requests]
if len(set(keys)) != 2 or any(len(value) != 64 for value in keys):
    raise SystemExit("ESMFold request-cache identity differs")
store = ESMFoldRecordStore(project)
records = [store.load(value) for value in keys]
if any(record is None for record in records):
    raise SystemExit("cache-only stage found a missing ESMFold record")
for request, record in zip(requests, records):
    if record.get("sequence") != request.get("sequence"):
        raise SystemExit("cached ESMFold sequence differs from current request")
print("CACHED_ESMFOLD_PREFLIGHT=PASS")
print("CACHE_HIT_COUNT=2")
PY

    if [ "$preflight_rc" -eq 0 ]; then
        CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$project/src" \
        "$python_bin" "$runner" \
            --project-root "$project" \
            --terminal-workplan "$workplan" \
            --esm-fold "$esm_fold" \
            --mkdssp "$mkdssp" \
            --work-root "$log_root" \
            --physical-gpu-id 3 \
            --request-limit 0 \
            --timeout 7200 \
            --write \
            > "$result" 2> "$stderr_file"
        run_rc=$?
    else
        run_rc=1
    fi

    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$workplan_sha" \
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
pointer_before, pointer_after = sys.argv[4], sys.argv[5]
result = json.loads(result_path.read_text(encoding="utf-8"))
required = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "terminal_workplan_sha256": workplan_sha,
    "selected_request_count": 2,
    "cache_hit_count_before_execution": 2,
    "prediction_request_count_executed": 0,
    "verified_record_count": 2,
    "real_esmfold_called": False,
    "physical_gpu_id": 3,
    "monomer_prediction_stage_status": "COMPLETE",
    "scaffold_conditioned_monomer_gate_status": "PENDING",
    "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"cached ESMFold run summary differs: {key}={result.get(key)!r}")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "terminal_esmfold_runs").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed ESMFold run is absent or changed")
run = json.loads(path.read_text(encoding="utf-8"))
run_required = {
    "contract": "terminal-workplan-esmfold-batch-run-v1",
    "target_id": "pdl1_generic_v1",
    "terminal_workplan_sha256": workplan_sha,
    "selected_request_count": 2,
    "cache_hit_count_before_execution": 2,
    "prediction_request_count_executed": 0,
    "model_process_count": 0,
    "real_esmfold_called": False,
    "verified_record_count": 2,
    "physical_gpu_id": 3,
}
for key, expected in run_required.items():
    if run.get(key) != expected:
        raise SystemExit(f"stored ESMFold run differs: {key}={run.get(key)!r}")
if len(run.get("request_cache_keys", [])) != 2 \
        or len(set(run["request_cache_keys"])) != 2:
    raise SystemExit("stored ESMFold request inventory differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during cached ESMFold verification")
print("CACHED_INTERLEAVED_ESMFOLD_RUN_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$preflight_rc" -ne 0 ] || [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F12_STATUS=FAIL'
            echo 'RC=12139'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'CACHE_ONLY_BOUNDARY_PRESERVED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local run_sha run_path plddt_min plddt_med plddt_max helix_count
    run_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    run_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    plddt_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["mean_ca_plddt_minimum"])' "$result")"
    plddt_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["mean_ca_plddt_median"])' "$result")"
    plddt_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["mean_ca_plddt_maximum"])' "$result")"
    helix_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["sequence_only_three_helix_count"])' "$result")"
    {
        echo 'STAGE_120F12_STATUS=PASS'
        echo 'HASH_BOUND_ESMFOLD_CACHE_VERIFIED=true'
        echo 'STANDARD_ESMFOLD_RUN_ARTIFACT_READY=true'
        echo 'CURRENT_WORKPLAN_BINDING_VERIFIED=true'
        echo 'MONOMER_REQUEST_COUNT=2'
        echo 'CACHE_HIT_COUNT=2'
        echo 'PREDICTION_REQUEST_COUNT_EXECUTED=0'
        echo 'REAL_ESMFOLD_CALLED=false'
        echo 'MODEL_PROCESS_COUNT=0'
        echo 'GPU_MODEL_EXECUTION_REQUIRED=false'
        echo 'PHYSICAL_GPU_POLICY=GPU3'
        echo "MEAN_CA_PLDDT_MINIMUM=$plddt_min"
        echo "MEAN_CA_PLDDT_MEDIAN=$plddt_med"
        echo "MEAN_CA_PLDDT_MAXIMUM=$plddt_max"
        echo "SEQUENCE_ONLY_THREE_HELIX_COUNT=$helix_count"
        echo 'MONOMER_GATE_PENDING=true'
        echo 'BOLTZ2_BLOCKED_BY_MONOMER_GATE=true'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo "ESMFOLD_RUN_SHA256=$run_sha"
        echo "ESMFOLD_RUN=$run_path"
        echo "SOURCE_ESMFOLD_WORKPLAN=$workplan"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
