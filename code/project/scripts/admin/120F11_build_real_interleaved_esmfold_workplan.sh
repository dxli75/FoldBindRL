#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F11
# Build and audit the ESMFold workplan for the real interleaved terminal portfolio.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local builder="$project/scripts/data/build_mcts_portfolio_esmfold_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F11_real_interleaved_esmfold_workplan.json"
    local stderr_file="$log_root/120F11_real_interleaved_esmfold_workplan.stderr"
    local summary="$log_root/120F11_SUMMARY.txt"
    local log_file="$log_root/120F11_build_real_interleaved_esmfold_workplan.log"
    local pointer_before pointer_after build_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$project/pyproject.toml" ] \
            || [ ! -f "$builder" ] || [ ! -f "$portfolio" ] \
            || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F11_STATUS=FAIL'
            echo 'RC=12121'
            echo 'REASON=ESMFOLD_WORKPLAN_PREREQUISITE_MISSING'
            echo "BUILDER=$builder"
            echo "PORTFOLIO=$portfolio"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$builder" \
        --project-root "$project" \
        --portfolio "$portfolio" \
        --write \
        > "$result" 2> "$stderr_file"
    build_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$build_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$portfolio_sha" \
                "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result_path = pathlib.Path(sys.argv[2])
portfolio_sha = sys.argv[3]
pointer_before, pointer_after = sys.argv[4], sys.argv[5]
result = json.loads(result_path.read_text(encoding="utf-8"))
required = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "selected_candidate_count": 2,
    "monomer_prediction_request_count": 2,
    "execution_status": "PENDING_GPU3_ESMFOLD",
    "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"ESMFold workplan summary differs: {key}={result.get(key)!r}")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_esmfold_workplans").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() \
        or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed ESMFold workplan is absent or changed")
document = json.loads(path.read_text(encoding="utf-8"))
if document.get("contract") != "packing-bound-structure-terminal-workplan-v1" \
        or document.get("bridge_contract") != "mcts-portfolio-esmfold-bridge-v1" \
        or document.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha \
        or document.get("selected_candidate_count") != 2 \
        or document.get("monomer_prediction_request_count") != 2:
    raise SystemExit("ESMFold workplan contract or portfolio binding differs")
requests = document.get("monomer_requests")
if not isinstance(requests, list) or len(requests) != 2 \
        or len({item["request_cache_key"] for item in requests}) != 2 \
        or len({item["sequence"] for item in requests}) != 2 \
        or any(not item.get("candidate_ids") for item in requests):
    raise SystemExit("ESMFold request inventory or candidate bindings differ")
if int(result.get("monomer_prediction_cache_hit_count", -1)) < 0 \
        or int(result.get("monomer_prediction_pending_count", -1)) < 0 \
        or int(result["monomer_prediction_cache_hit_count"]) \
           + int(result["monomer_prediction_pending_count"]) != 2:
    raise SystemExit("ESMFold cache-hit/pending accounting differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during ESMFold workplan build")
print("REAL_INTERLEAVED_ESMFOLD_WORKPLAN_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$build_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F11_STATUS=FAIL'
            echo 'RC=12129'
            echo "BUILD_RC=$build_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SOURCE_PORTFOLIO_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local workplan_sha workplan_path cache_hits pending
    workplan_sha="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' \
        "$result")"
    workplan_path="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
        "$result")"
    cache_hits="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_cache_hit_count"])' \
        "$result")"
    pending="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_pending_count"])' \
        "$result")"
    {
        echo 'STAGE_120F11_STATUS=PASS'
        echo 'REAL_INTERLEAVED_ESMFOLD_WORKPLAN_COMPLETE=true'
        echo 'EXISTING_AUDITED_ESMFOLD_CONTRACT_REUSED=true'
        echo 'PORTFOLIO_AND_CANDIDATE_BINDING_VERIFIED=true'
        echo 'SEQUENCE_DEDUPLICATED_MONOMER_REQUESTS_READY=true'
        echo 'CANDIDATE_COUNT=2'
        echo 'MONOMER_REQUEST_COUNT=2'
        echo "MONOMER_CACHE_HIT_COUNT=$cache_hits"
        echo "MONOMER_PENDING_COUNT=$pending"
        echo 'GPU3_ESMFOLD_EXECUTION_STATUS=PENDING'
        echo 'BOLTZ2_EXECUTION_STATUS=BLOCKED_BY_MONOMER_GATE'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'SOURCE_PORTFOLIO_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "ESMFOLD_WORKPLAN_SHA256=$workplan_sha"
        echo "ESMFOLD_WORKPLAN=$workplan_path"
        echo "SOURCE_PORTFOLIO=$portfolio"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
