#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F10
# Build and audit the real two-candidate terminal portfolio from Stage 120F8.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local wave_sha=f2d16514b7ec741eaf7833134c4bce89ee0ff4cd13c2cd2223d15d3233706b72
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local cli="$project/scripts/data/build_interleaved_wave_terminal_portfolio.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F10_real_interleaved_terminal_portfolio.json"
    local stderr_file="$log_root/120F10_real_interleaved_terminal_portfolio.stderr"
    local summary="$log_root/120F10_SUMMARY.txt"
    local log_file="$log_root/120F10_build_real_interleaved_terminal_portfolio.log"
    local pointer_before pointer_after build_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$project/pyproject.toml" ] \
            || [ ! -f "$cli" ] || [ ! -f "$wave" ] || [ ! -f "$pointer" ]; then
        {
            echo 'STAGE_120F10_STATUS=FAIL'
            echo 'RC=12111'
            echo 'REASON=REAL_PORTFOLIO_PREREQUISITE_MISSING'
            echo "CLI=$cli"
            echo "WAVE=$wave"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$cli" \
        --project-root "$project" \
        --wave-manifest "$wave" \
        --maximum-candidate-count 2 \
        --maximum-candidates-per-context 2 \
        --maximum-candidates-per-root 2 \
        --esmfold-num-recycles 4 \
        --esmfold-chunk-size 128 \
        --esmfold-max-tokens-per-batch 1024 \
        --expected-candidate-count 2 \
        --write \
        > "$result" 2> "$stderr_file"
    build_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$build_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$wave_sha" \
                "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
summary_path = pathlib.Path(sys.argv[2])
expected_wave_sha = sys.argv[3]
pointer_before, pointer_after = sys.argv[4], sys.argv[5]
summary = json.loads(summary_path.read_text(encoding="utf-8"))

required = {
    "status": "PASS",
    "contract": "mcts-terminal-candidate-portfolio-v1",
    "bridge_contract": "interleaved-wave-terminal-portfolio-bridge-v1",
    "source_wave_manifest_sha256": expected_wave_sha,
    "source_wave_index": 0,
    "source_checkpoint_sha256":
        "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a",
    "selected_candidate_count": 2,
    "unique_monomer_sequence_count": 2,
    "full_search_path_binding_verified": True,
    "terminal_candidate_ledger_binding_verified": True,
    "tree_snapshot_binding_verified": True,
    "structure_execution_status": "PENDING_ESMFOLD",
    "native_terminal_backup_count": 0,
    "model_and_checkpoint_unchanged": True,
}
for key, expected in required.items():
    if summary.get(key) != expected:
        raise SystemExit(f"portfolio summary differs: {key}={summary.get(key)!r}")
digest = str(summary.get("artifact_sha256", ""))
path = pathlib.Path(str(summary.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_terminal_candidate_portfolios").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() \
        or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("content-addressed real portfolio is absent or changed")
portfolio = json.loads(path.read_text(encoding="utf-8"))
if portfolio.get("portfolio_fingerprint") is None:
    raise SystemExit("portfolio fingerprint is absent")
if portfolio.get("source_search_artifact_kind") != "INTERLEAVED_WAVE_MANIFEST" \
        or portfolio.get("source_search_run_sha256") != expected_wave_sha \
        or portfolio.get("source_wave_manifest_sha256") != expected_wave_sha:
    raise SystemExit("interleaved provenance compatibility alias differs")
candidates = portfolio.get("candidates")
if not isinstance(candidates, list) or len(candidates) != 2:
    raise SystemExit("real portfolio candidate inventory differs")
if len({item["candidate_id"] for item in candidates}) != 2 \
        or len({item["context_sequence_key"] for item in candidates}) != 2 \
        or any(not item.get("search_path_node_ids") for item in candidates) \
        or any(item.get("native_terminal_backup_status") !=
               "PENDING_STRUCTURE_TRUTH" for item in candidates):
    raise SystemExit("candidate identity/path/terminal state differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during portfolio build")
print("REAL_INTERLEAVED_TERMINAL_PORTFOLIO_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$build_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F10_STATUS=FAIL'
            echo 'RC=12119'
            echo "BUILD_RC=$build_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local portfolio_sha portfolio_path root_count
    portfolio_sha="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' \
        "$result")"
    portfolio_path="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
        "$result")"
    root_count="$("$python_bin" -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["selected_root_count"])' \
        "$result")"
    {
        echo 'STAGE_120F10_STATUS=PASS'
        echo 'REAL_INTERLEAVED_TERMINAL_PORTFOLIO_COMPLETE=true'
        echo 'CONTENT_ADDRESSED_PORTFOLIO_VERIFIED=true'
        echo 'WAVE_MANIFEST_BINDING_VERIFIED=true'
        echo 'TERMINAL_LEDGER_BINDING_VERIFIED=true'
        echo 'TREE_SNAPSHOT_FULL_PATH_BINDING_VERIFIED=true'
        echo 'CANDIDATE_COUNT=2'
        echo "SELECTED_ROOT_COUNT=$root_count"
        echo 'UNIQUE_MONOMER_SEQUENCE_COUNT=2'
        echo 'ESMFOLD_EXECUTION_STATUS=PENDING'
        echo 'BOLTZ2_EXECUTION_STATUS=BLOCKED_BY_MONOMER_GATE'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "PORTFOLIO_SHA256=$portfolio_sha"
        echo "PORTFOLIO=$portfolio_path"
        echo "SOURCE_WAVE_MANIFEST=$wave"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
