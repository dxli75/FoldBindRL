#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F15-R1
# Repair only the Stage 120F15 wrapper audit to use the authoritative runtime
# MSA policy name EXPLICIT_EMPTY_BOTH_CHAINS, then re-audit the existing cache.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local stage="$project/scripts/admin/120F15_execute_real_interleaved_boltz2.sh"
    local runtime_module="$project/src/foldbindrl/workers/boltz2_cli_complex.py"
    local log_root=/tmp/a_x
    local log_file="$log_root/120F15_R1_repair_boltz2_msa_policy_audit.log"
    local summary="$log_root/120F15_R1_SUMMARY.txt"
    local backup="$log_root/120F15_execute_real_interleaved_boltz2.sh.before_r1.$$"
    local patch_rc=0 syntax_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage" ] || [ ! -f "$runtime_module" ]; then
        {
            echo 'STAGE_120F15_R1_STATUS=FAIL'
            echo 'RC=12171'
            echo 'REASON=STAGE120F15_OR_RUNTIME_POLICY_PREREQUISITE_MISSING'
            echo "STAGE=$stage"
            echo "RUNTIME_MODULE=$runtime_module"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    cp "$stage" "$backup" || return 121
    "$python_bin" - "$stage" "$runtime_module" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
import pathlib
import sys

stage = pathlib.Path(sys.argv[1])
runtime = pathlib.Path(sys.argv[2])
runtime_text = runtime.read_text(encoding="utf-8")
authoritative = 'msa_policy: str = "EXPLICIT_EMPTY_BOTH_CHAINS"'
runtime_guard = 'self.msa_policy != "EXPLICIT_EMPTY_BOTH_CHAINS"'
if authoritative not in runtime_text or runtime_guard not in runtime_text:
    raise SystemExit("installed Boltz2 runtime policy is not recognized")
text = stage.read_text(encoding="utf-8")
old = '"msa_policy": "LOCAL_OR_PRECOMPUTED_ONLY_NO_REMOTE_SERVER",'
new = '"msa_policy": "EXPLICIT_EMPTY_BOTH_CHAINS",'
if old in text:
    if text.count(old) != 1 or new in text:
        raise SystemExit("Stage 120F15 MSA-policy audit anchor differs")
    stage.write_text(text.replace(old, new, 1), encoding="utf-8")
elif text.count(new) != 1:
    raise SystemExit("Stage 120F15 is neither original nor already repaired")
print("AUTHORITATIVE_RUNTIME_MSA_POLICY=EXPLICIT_EMPTY_BOTH_CHAINS")
print("WRAPPER_ASSERTION_REPAIRED=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage" >> "$log_file" 2>&1 || syntax_rc=$?
    fi
    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ]; then
        cp "$backup" "$stage"
        {
            echo 'STAGE_120F15_R1_STATUS=FAIL'
            echo 'RC=12172'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    PROJECT="$project" PYTHON="$python_bin" \
    BOLTZ_PY="${BOLTZ_PY:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}" \
    BOLTZ="${BOLTZ:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}" \
    BOLTZ_CACHE="${BOLTZ_CACHE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}" \
    bash "$stage" >> "$log_file" 2>&1
    run_rc=$?

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" \
                "$log_root/120F15_SUMMARY.txt" \
                "$log_root/120F15_real_interleaved_boltz2_run.json" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import sys

project = pathlib.Path(sys.argv[1]).resolve()
summary = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8")
result = json.loads(pathlib.Path(sys.argv[3]).read_text(encoding="utf-8"))
required_lines = (
    "STAGE_120F15_STATUS=PASS",
    "OFFLINE_BOLTZ2_ASSET_CONTRACT_VERIFIED=true",
    "HASH_BOUND_RUNTIME_POLICY_VERIFIED=true",
    "REAL_INTERLEAVED_BOLTZ2_RUN_COMPLETE=true",
    "CACHE_HIT_COUNT_BEFORE_EXECUTION=2",
    "PREDICTION_REQUEST_COUNT_EXECUTED=0",
    "REAL_BOLTZ_CALLED=false",
    "COMPLEX_INTERFACE_EVALUATION_PENDING=true",
    "ACTIVE_CHECKPOINT_UNCHANGED=true",
)
if any(line not in summary for line in required_lines):
    raise SystemExit("repaired Stage 120F15 summary differs")
required = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "boltz2_workplan_sha256": "fbb28bff4b5d02d85c2e49edc8b89d90f2f3381bfe5daf1bf28afd0466d23715",
    "msa_policy": "EXPLICIT_EMPTY_BOTH_CHAINS",
    "selected_task_count": 2,
    "cache_hit_count_before_execution": 2,
    "prediction_request_count_executed": 0,
    "verified_record_count": 2,
    "real_boltz_called": False,
    "complex_prediction_stage_status": "COMPLETE",
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"repaired Stage 120F15 result differs: {key}={result.get(key)!r}")
digest = result["artifact_sha256"]
path = pathlib.Path(result["cache_path"]).resolve()
expected = project / "cache" / "boltz2_complex_runs" / f"{digest}.json"
if path != expected or not path.is_file() \
        or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("Boltz2 run artifact is absent or changed")
print("REPAIRED_BOLTZ2_MSA_POLICY_AUDIT=PASS")
PY
    fi

    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        cp "$backup" "$stage"
        {
            echo 'STAGE_120F15_R1_STATUS=FAIL'
            echo 'RC=12179'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo 'BOLTZ2_DATA_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local run_sha run_path
    run_sha="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' \
        "$log_root/120F15_real_interleaved_boltz2_run.json")"
    run_path="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
        "$log_root/120F15_real_interleaved_boltz2_run.json")"
    {
        echo 'STAGE_120F15_R1_STATUS=PASS'
        echo 'AUTHORITATIVE_MSA_POLICY_ASSERTION_REPAIRED=true'
        echo 'MSA_POLICY=EXPLICIT_EMPTY_BOTH_CHAINS'
        echo 'RUNTIME_CODE_UNCHANGED=true'
        echo 'BOLTZ2_DATA_UNCHANGED=true'
        echo 'BOLTZ2_CACHE_IDENTITY_UNCHANGED=true'
        echo 'TWO_CACHED_COMPLEX_RECORDS_VERIFIED=true'
        echo 'REAL_BOLTZ_CALLED=false'
        echo 'GPU_REQUIRED=false'
        echo 'COMPLEX_INTERFACE_EVALUATION_PENDING=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'ROLLBACK_APPLIED=false'
        echo "BOLTZ2_RUN_SHA256=$run_sha"
        echo "BOLTZ2_RUN=$run_path"
        echo "BACKUP=$backup"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
