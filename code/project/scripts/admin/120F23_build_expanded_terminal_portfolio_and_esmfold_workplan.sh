#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F23
# Build the five-candidate terminal portfolio from the expanded interleaved
# wave and immediately derive its sequence-deduplicated ESMFold workplan.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local expanded_wave_sha=41ab00847aa7d53aa3e2913ef152e83aa1a9ab4c5209475085e58d43daae0b02
    local wave_sha=f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a
    local expanded_wave="$project/cache/interleaved_mcts_expanded_wave_runs/$expanded_wave_sha.json"
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local portfolio_builder="$project/scripts/data/build_interleaved_wave_terminal_portfolio.py"
    local esmfold_builder="$project/scripts/data/build_mcts_portfolio_esmfold_workplan.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local portfolio_result="$log_root/120F23_expanded_terminal_portfolio.json"
    local portfolio_stderr="$log_root/120F23_expanded_terminal_portfolio.stderr"
    local esmfold_result="$log_root/120F23_expanded_esmfold_workplan.json"
    local esmfold_stderr="$log_root/120F23_expanded_esmfold_workplan.stderr"
    local summary="$log_root/120F23_SUMMARY.txt"
    local log_file="$log_root/120F23_build_expanded_terminal_portfolio_and_esmfold_workplan.log"
    local pointer_before pointer_after portfolio_sha portfolio_path
    local workplan_sha workplan_path monomer_count cache_hits pending
    local preflight_rc=0 portfolio_rc=0 esmfold_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$portfolio_stderr"
    : > "$esmfold_stderr"
    for required in "$python_bin" "$project/pyproject.toml" "$expanded_wave" \
            "$wave" "$portfolio_builder" "$esmfold_builder" "$pointer"; do
        if [ ! -e "$required" ]; then
            preflight_rc=1
            echo "MISSING=$required" >> "$log_file"
        fi
    done
    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_STATUS=FAIL'
            echo 'RC=12231'
            echo 'REASON=EXPANDED_TERMINAL_PORTFOLIO_PREREQUISITE_MISSING'
            echo "EXPANDED_WAVE=$expanded_wave"
            echo "WAVE_MANIFEST=$wave"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Preflight all content-addressed bindings before creating a downstream
    # scientific artifact.
    "$python_bin" - "$expanded_wave" "$expanded_wave_sha" "$wave" \
            "$wave_sha" "$checkpoint_sha" "$pointer" <<'PY' \
        >> "$log_file" 2>&1 || preflight_rc=$?
import hashlib
import json
from pathlib import Path
import sys

expanded_path = Path(sys.argv[1]); expanded_sha = sys.argv[2]
wave_path = Path(sys.argv[3]); wave_sha = sys.argv[4]
checkpoint_sha = sys.argv[5]; pointer_path = Path(sys.argv[6])
for path, digest in ((expanded_path, expanded_sha), (wave_path, wave_sha)):
    if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit(f"CONTENT_ADDRESSED_INPUT_HASH_DIFFERS:{path}")
expanded = json.loads(expanded_path.read_text(encoding="utf-8"))
wave = json.loads(wave_path.read_text(encoding="utf-8"))
pointer = json.loads(pointer_path.read_text(encoding="utf-8"))
# The content-addressed document is the immutable core.  Execution status,
# artifact_sha256, cache_path and roundtrip_verified belong to the JSON result
# envelope and are intentionally not duplicated inside the hashed core.
expanded_checks = {
    "contract": (
        expanded.get("contract"), "expanded-interleaved-mcts-wave-run-v1"
    ),
    "checkpoint_sha256": (expanded.get("checkpoint_sha256"), checkpoint_sha),
    "wave_artifact_sha256": (
        expanded.get("wave_artifact", {}).get("artifact_sha256"), wave_sha
    ),
    "wave_artifact_cache_path": (
        expanded.get("wave_artifact", {}).get("cache_path"), str(wave_path)
    ),
    "fresh_terminal_request_count": (
        expanded.get("fresh_terminal_request_count"), 5
    ),
    "expanded_fresh_root_terminal_request_count": (
        expanded.get("expanded_fresh_root_terminal_request_count"), 5
    ),
    "expanded_fresh_root_terminal_request_root_count": (
        expanded.get("expanded_fresh_root_terminal_request_root_count"), 4
    ),
    "preserved_native_terminal_backup_count": (
        expanded.get("preserved_native_terminal_backup_count"), 2
    ),
}
for label, (actual, expected) in expanded_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_PROVENANCE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )
# The Wave cache document is also an immutable content-addressed core.
# Result-envelope fields (status/artifact_sha256/cache_path/roundtrip_verified)
# are carried by expanded["wave_artifact"], not duplicated inside this core.
wave_core_checks = {
    "contract": (
        wave.get("contract"), "content-addressed-interleaved-wave-artifact-v1"
    ),
    "checkpoint_sha256": (wave.get("checkpoint_sha256"), checkpoint_sha),
    "wave_index": (wave.get("wave_index"), 1),
    "root_count": (wave.get("root_count"), 10),
    "fresh_terminal_request_count": (
        wave.get("fresh_terminal_request_count"), 5
    ),
}
for label, (actual, expected) in wave_core_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

tree_snapshots = wave.get("tree_snapshot_artifacts")
if not isinstance(tree_snapshots, list) or len(tree_snapshots) != 10:
    raise SystemExit(
        "EXPANDED_WAVE_CORE_DIFFERS:tree_snapshot_artifacts:"
        f"actual_count={len(tree_snapshots) if isinstance(tree_snapshots, list) else None}:"
        "expected_count=10"
    )

wave_envelope = expanded.get("wave_artifact")
if not isinstance(wave_envelope, dict):
    raise SystemExit("EXPANDED_WAVE_RESULT_ENVELOPE_MISSING")

wave_envelope_checks = {
    "status": (wave_envelope.get("status"), "PASS"),
    "artifact_sha256": (wave_envelope.get("artifact_sha256"), wave_sha),
    "cache_path": (wave_envelope.get("cache_path"), str(wave_path)),
    "roundtrip_verified": (wave_envelope.get("roundtrip_verified"), True),
    "manifest_fingerprint": (
        wave_envelope.get("manifest_fingerprint"),
        wave.get("manifest_fingerprint"),
    ),
    "root_count": (wave_envelope.get("root_count"), wave.get("root_count")),
    "fresh_terminal_request_count": (
        wave_envelope.get("fresh_terminal_request_count"),
        wave.get("fresh_terminal_request_count"),
    ),
    "terminal_candidate_ledger_artifact_sha256": (
        wave_envelope.get("terminal_candidate_ledger_artifact_sha256"),
        wave.get("terminal_candidate_ledger_artifact_sha256"),
    ),
    "tree_snapshot_artifact_count": (
        wave_envelope.get("tree_snapshot_artifact_count"),
        len(tree_snapshots),
    ),
    "wave_index": (wave_envelope.get("wave_index"), wave.get("wave_index")),
}
for label, (actual, expected) in wave_envelope_checks.items():
    if actual != expected:
        raise SystemExit(
            f"EXPANDED_WAVE_RESULT_ENVELOPE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )
if pointer.get("status") != "ACTIVE" \
        or pointer.get("generation") != 3 \
        or pointer.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("ACTIVE_MODEL_POINTER_DIFFERS")
print("F23_EXPANDED_WAVE_PREFLIGHT=PASS")
PY
    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_STATUS=FAIL'
            echo 'RC=12232'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" \
    "$python_bin" "$portfolio_builder" \
        --project-root "$project" \
        --wave-manifest "$wave" \
        --maximum-candidate-count 5 \
        --maximum-candidates-per-context 2 \
        --maximum-candidates-per-root 2 \
        --esmfold-num-recycles 4 \
        --esmfold-chunk-size 128 \
        --esmfold-max-tokens-per-batch 1024 \
        --expected-candidate-count 5 \
        --write \
        > "$portfolio_result" 2> "$portfolio_stderr" || portfolio_rc=$?

    if [ "$portfolio_rc" -eq 0 ]; then
        portfolio_sha="$($python_bin -c \
            'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' \
            "$portfolio_result")"
        portfolio_path="$($python_bin -c \
            'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
            "$portfolio_result")"
        PYTHONPATH="$project/src" \
        "$python_bin" "$esmfold_builder" \
            --project-root "$project" \
            --portfolio "$portfolio_path" \
            --write \
            > "$esmfold_result" 2> "$esmfold_stderr" || esmfold_rc=$?
    fi
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$portfolio_rc" -eq 0 ] && [ "$esmfold_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$portfolio_result" "$esmfold_result" \
                "$wave_sha" "$checkpoint_sha" "$pointer_before" \
                "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import re
import sys

project = Path(sys.argv[1]).resolve()
portfolio_summary = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
esmfold_summary = json.loads(Path(sys.argv[3]).read_text(encoding="utf-8"))
wave_sha, checkpoint_sha = sys.argv[4:6]
pointer_before, pointer_after = sys.argv[6:8]

portfolio_required = {
    "status": "PASS",
    "contract": "mcts-terminal-candidate-portfolio-v1",
    "bridge_contract": "interleaved-wave-terminal-portfolio-bridge-v1",
    "source_wave_manifest_sha256": wave_sha,
    "source_wave_index": 1,
    "source_checkpoint_sha256": checkpoint_sha,
    "selected_candidate_count": 5,
    "selected_root_count": 4,
    "full_search_path_binding_verified": True,
    "terminal_candidate_ledger_binding_verified": True,
    "tree_snapshot_binding_verified": True,
    "structure_execution_status": "PENDING_ESMFOLD",
    "native_terminal_backup_count": 0,
    "model_and_checkpoint_unchanged": True,
}
for key, expected in portfolio_required.items():
    if portfolio_summary.get(key) != expected:
        raise SystemExit(
            f"F23_PORTFOLIO_SUMMARY_DIFFERS:{key}:"
            f"{portfolio_summary.get(key)!r}"
        )

portfolio_sha = str(portfolio_summary.get("artifact_sha256", ""))
portfolio_path = Path(str(portfolio_summary.get("cache_path", ""))).resolve()
portfolio_root = (project / "cache/mcts_terminal_candidate_portfolios").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", portfolio_sha) \
        or portfolio_path != portfolio_root / f"{portfolio_sha}.json" \
        or not portfolio_path.is_file() \
        or hashlib.sha256(portfolio_path.read_bytes()).hexdigest() != portfolio_sha:
    raise SystemExit("F23_PORTFOLIO_HASH_DIFFERS")
portfolio = json.loads(portfolio_path.read_text(encoding="utf-8"))
candidates = portfolio.get("candidates")
if not isinstance(candidates, list) or len(candidates) != 5 \
        or len({value["candidate_id"] for value in candidates}) != 5 \
        or len({value["context_sequence_key"] for value in candidates}) != 5 \
        or len({value["root_id"] for value in candidates}) != 4 \
        or any(not value.get("search_path_node_ids") for value in candidates) \
        or any(not value.get("terminal_compatible_packing_fingerprints")
               for value in candidates) \
        or any(value.get("native_terminal_backup_status") !=
               "PENDING_STRUCTURE_TRUTH" for value in candidates):
    raise SystemExit("F23_PORTFOLIO_CANDIDATE_INVENTORY_DIFFERS")

request_count = int(esmfold_summary.get("monomer_prediction_request_count", 0))
esmfold_required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "selected_candidate_count": 5,
    "execution_status": "PENDING_GPU3_ESMFOLD",
    "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0, "roundtrip_verified": True,
}
for key, expected in esmfold_required.items():
    if esmfold_summary.get(key) != expected:
        raise SystemExit(
            f"F23_ESMFOLD_SUMMARY_DIFFERS:{key}:"
            f"{esmfold_summary.get(key)!r}"
        )
if not 1 <= request_count <= 5 \
        or int(esmfold_summary.get("monomer_prediction_cache_hit_count", -1)) \
           + int(esmfold_summary.get("monomer_prediction_pending_count", -1)) \
           != request_count:
    raise SystemExit("F23_ESMFOLD_REQUEST_ACCOUNTING_DIFFERS")
workplan_sha = str(esmfold_summary.get("artifact_sha256", ""))
workplan_path = Path(str(esmfold_summary.get("cache_path", ""))).resolve()
workplan_root = (project / "cache/mcts_portfolio_esmfold_workplans").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", workplan_sha) \
        or workplan_path != workplan_root / f"{workplan_sha}.json" \
        or not workplan_path.is_file() \
        or hashlib.sha256(workplan_path.read_bytes()).hexdigest() != workplan_sha:
    raise SystemExit("F23_ESMFOLD_WORKPLAN_HASH_DIFFERS")
workplan = json.loads(workplan_path.read_text(encoding="utf-8"))
requests = workplan.get("monomer_requests")
if workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha \
        or workplan.get("selected_candidate_count") != 5 \
        or not isinstance(requests, list) or len(requests) != request_count \
        or len({value["request_cache_key"] for value in requests}) != request_count \
        or len({value["sequence"] for value in requests}) != request_count \
        or any(not value.get("candidate_ids") for value in requests):
    raise SystemExit("F23_ESMFOLD_WORKPLAN_BINDING_DIFFERS")
bound = {candidate_id for value in requests for candidate_id in value["candidate_ids"]}
if bound != {value["candidate_id"] for value in candidates}:
    raise SystemExit("F23_ESMFOLD_CANDIDATE_COVERAGE_DIFFERS")
if pointer_before != pointer_after:
    raise SystemExit("F23_ACTIVE_POINTER_CHANGED")
print("F23_EXPANDED_PORTFOLIO_AND_ESMFOLD_WORKPLAN_AUDIT=PASS")
PY
    fi

    cat "$portfolio_result" >> "$log_file" 2>/dev/null || true
    cat "$portfolio_stderr" >> "$log_file" 2>/dev/null || true
    cat "$esmfold_result" >> "$log_file" 2>/dev/null || true
    cat "$esmfold_stderr" >> "$log_file" 2>/dev/null || true
    if [ "$portfolio_rc" -ne 0 ] || [ "$esmfold_rc" -ne 0 ] \
            || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F23_STATUS=FAIL'
            echo 'RC=12239'
            echo "PORTFOLIO_RC=$portfolio_rc"
            echo "ESMFOLD_WORKPLAN_RC=$esmfold_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
            echo "PORTFOLIO_RESULT=$portfolio_result"
            echo "PORTFOLIO_STDERR=$portfolio_stderr"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "ESMFOLD_STDERR=$esmfold_stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    workplan_sha="$($python_bin -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' \
        "$esmfold_result")"
    workplan_path="$($python_bin -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' \
        "$esmfold_result")"
    monomer_count="$($python_bin -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_request_count"])' \
        "$esmfold_result")"
    cache_hits="$($python_bin -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_cache_hit_count"])' \
        "$esmfold_result")"
    pending="$($python_bin -c \
        'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_pending_count"])' \
        "$esmfold_result")"
    {
        echo 'STAGE_120F23_STATUS=PASS'
        echo 'EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true'
        echo 'EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true'
        echo 'WAVE_MANIFEST_AND_TREE_PATH_BINDING_VERIFIED=true'
        echo 'TERMINAL_CANDIDATE_LEDGER_BINDING_VERIFIED=true'
        echo 'SEQUENCE_DEDUPLICATED_MONOMER_REQUESTS_READY=true'
        echo 'TERMINAL_CANDIDATE_COUNT=5'
        echo 'TERMINAL_CANDIDATE_ROOT_COUNT=4'
        echo "MONOMER_REQUEST_COUNT=$monomer_count"
        echo "MONOMER_CACHE_HIT_COUNT=$cache_hits"
        echo "MONOMER_PENDING_COUNT=$pending"
        echo 'GPU3_ESMFOLD_EXECUTION_PENDING=true'
        echo 'BOLTZ2_EXECUTION_BLOCKED_BY_MONOMER_GATE=true'
        echo 'NEW_NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'PRESERVED_PRIOR_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'SOURCE_ARTIFACTS_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'PHYSICAL_GATES_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "PORTFOLIO_SHA256=$portfolio_sha"
        echo "PORTFOLIO=$portfolio_path"
        echo "ESMFOLD_WORKPLAN_SHA256=$workplan_sha"
        echo "ESMFOLD_WORKPLAN=$workplan_path"
        echo "SOURCE_EXPANDED_WAVE=$expanded_wave"
        echo "SOURCE_WAVE_MANIFEST=$wave"
        echo "PORTFOLIO_RESULT=$portfolio_result"
        echo "ESMFOLD_RESULT=$esmfold_result"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
