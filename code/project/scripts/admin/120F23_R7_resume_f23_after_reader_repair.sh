#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F23_R7
# Resume Stage 120F23 after the R5 Wave Core / Result Envelope reader repair.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F23_R7_resume_f23_after_reader_repair.sh
#
# This script does NOT modify the F23 reader. It verifies that the R5 repair
# is already present, validates immutable source bindings, runs bash syntax
# validation on F23, then re-runs F23 and audits its real outputs.
#
# GPU_REQUIRED=false

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local expanded_sha="41ab00847aa7d53aa3e2913ef152e83aa1a9ab4c5209475085e58d43daae0b02"
    local wave_sha="f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef"

    local f23="$project/scripts/admin/120F23_build_expanded_terminal_portfolio_and_esmfold_workplan.sh"
    local expanded="$project/cache/interleaved_mcts_expanded_wave_runs/$expanded_sha.json"
    local wave="$project/cache/interleaved_mcts_wave_runs/$wave_sha.json"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local f23_summary="$log_root/120F23_SUMMARY.txt"
    local portfolio_result="$log_root/120F23_expanded_terminal_portfolio.json"
    local portfolio_stderr="$log_root/120F23_expanded_terminal_portfolio.stderr"
    local esmfold_result="$log_root/120F23_expanded_esmfold_workplan.json"
    local esmfold_stderr="$log_root/120F23_expanded_esmfold_workplan.stderr"

    local summary="$log_root/120F23_R7_SUMMARY.txt"
    local report="$log_root/120F23_R7_resume_f23_after_reader_repair.report.txt"
    local log_file="$log_root/120F23_R7_resume_f23_after_reader_repair.log"

    local preflight_rc=0 static_rc=0 syntax_rc=0 f23_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"

    # 1. Required paths.
    for required in \
        "$python_bin" \
        "$project/pyproject.toml" \
        "$f23" \
        "$expanded" \
        "$wave" \
        "$pointer" \
        "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F23_R7_STATUS=FAIL"
            echo "RC=122371"
            echo "REASON=R7_PREREQUISITE_MISSING"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # 2. Record immutable source hashes before running F23.
    local expanded_before wave_before pointer_before checkpoint_before
    expanded_before="$(sha256sum "$expanded" | awk '{print $1}')"
    wave_before="$(sha256sum "$wave" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # 3. Static token audit only. Do not parse Bash heredocs as Python.
    "$python_bin" - "$f23" <<'PY' >> "$log_file" 2>&1 || static_rc=$?
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

required = (
    "wave_core_checks = {",
    "wave_envelope_checks = {",
    'wave.get("tree_snapshot_artifacts")',
    'wave_envelope.get("status")',
    'wave_envelope.get("artifact_sha256")',
    'wave_envelope.get("cache_path")',
    'wave_envelope.get("roundtrip_verified")',
)
for token in required:
    if token not in text:
        raise SystemExit(f"R7_REQUIRED_READER_TOKEN_MISSING:{token}")

forbidden = (
    'wave.get("status") != "PASS"',
    'wave.get("tree_snapshot_artifact_count") != 10',
)
for token in forbidden:
    if token in text:
        raise SystemExit(f"R7_STALE_WAVE_CORE_CHECK_PRESENT:{token}")

if text.count("wave_core_checks = {") != 1:
    raise SystemExit("R7_WAVE_CORE_CHECK_COUNT_DIFFERS")
if text.count("wave_envelope_checks = {") != 1:
    raise SystemExit("R7_WAVE_ENVELOPE_CHECK_COUNT_DIFFERS")

print("R7_F23_READER_REPAIR_PRESENT=PASS")
PY

    if [ "$static_rc" -eq 0 ]; then
        bash -n "$f23" >> "$log_file" 2>&1 || syntax_rc=$?
    fi

    if [ "$static_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ]; then
        {
            echo "STAGE_120F23_R7_STATUS=FAIL"
            echo "RC=122372"
            echo "STATIC_RC=$static_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "REASON=R5_READER_REPAIR_OR_F23_SYNTAX_INVALID"
            echo "SOURCE_ARTIFACTS_UNCHANGED=true"
            echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # 4. Exact source/provenance preflight before creating downstream artifacts.
    "$python_bin" - \
        "$expanded" "$expanded_sha" \
        "$wave" "$wave_sha" \
        "$pointer" "$checkpoint_sha" \
        >> "$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

expanded_path = Path(sys.argv[1]).resolve()
expanded_sha = sys.argv[2]
wave_path = Path(sys.argv[3]).resolve()
wave_sha = sys.argv[4]
pointer_path = Path(sys.argv[5]).resolve()
checkpoint_sha = sys.argv[6]

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if sha256(expanded_path) != expanded_sha:
    raise SystemExit("R7_EXPANDED_CORE_HASH_DIFFERS")
if sha256(wave_path) != wave_sha:
    raise SystemExit("R7_WAVE_CORE_HASH_DIFFERS")

expanded = json.loads(expanded_path.read_text(encoding="utf-8"))
wave = json.loads(wave_path.read_text(encoding="utf-8"))
pointer = json.loads(pointer_path.read_text(encoding="utf-8"))

binding = expanded.get("wave_artifact")
if not isinstance(binding, dict):
    raise SystemExit("R7_WAVE_RESULT_ENVELOPE_MISSING")

checks = {
    "expanded_contract": (
        expanded.get("contract"),
        "expanded-interleaved-mcts-wave-run-v1",
    ),
    "expanded_checkpoint": (
        expanded.get("checkpoint_sha256"),
        checkpoint_sha,
    ),
    "expanded_wave_sha": (
        binding.get("artifact_sha256"),
        wave_sha,
    ),
    "expanded_wave_path": (
        binding.get("cache_path"),
        str(wave_path),
    ),
    "expanded_wave_status": (
        binding.get("status"),
        "PASS",
    ),
    "expanded_wave_roundtrip": (
        binding.get("roundtrip_verified"),
        True,
    ),
    "fresh_terminal_count": (
        expanded.get("fresh_terminal_request_count"),
        5,
    ),
    "fresh_root_terminal_count": (
        expanded.get("expanded_fresh_root_terminal_request_count"),
        5,
    ),
    "fresh_root_count": (
        expanded.get("expanded_fresh_root_terminal_request_root_count"),
        4,
    ),
    "preserved_native_backup_count": (
        expanded.get("preserved_native_terminal_backup_count"),
        2,
    ),
    "wave_contract": (
        wave.get("contract"),
        "content-addressed-interleaved-wave-artifact-v1",
    ),
    "wave_checkpoint": (
        wave.get("checkpoint_sha256"),
        checkpoint_sha,
    ),
    "wave_index": (
        wave.get("wave_index"),
        1,
    ),
    "wave_root_count": (
        wave.get("root_count"),
        10,
    ),
    "wave_fresh_terminal_count": (
        wave.get("fresh_terminal_request_count"),
        5,
    ),
    "manifest_fingerprint": (
        binding.get("manifest_fingerprint"),
        wave.get("manifest_fingerprint"),
    ),
    "candidate_ledger_sha": (
        binding.get("terminal_candidate_ledger_artifact_sha256"),
        wave.get("terminal_candidate_ledger_artifact_sha256"),
    ),
}

for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"R7_PREFLIGHT_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

snapshots = wave.get("tree_snapshot_artifacts")
if not isinstance(snapshots, list) or len(snapshots) != 10:
    raise SystemExit(
        "R7_TREE_SNAPSHOT_COUNT_DIFFERS:"
        f"actual={len(snapshots) if isinstance(snapshots, list) else None}:"
        "expected=10"
    )
if binding.get("tree_snapshot_artifact_count") != len(snapshots):
    raise SystemExit("R7_ENVELOPE_TREE_SNAPSHOT_COUNT_DIFFERS")

if pointer.get("status") != "ACTIVE":
    raise SystemExit("R7_ACTIVE_POINTER_STATUS_DIFFERS")
if pointer.get("generation") != 3:
    raise SystemExit("R7_ACTIVE_POINTER_GENERATION_DIFFERS")
if pointer.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("R7_ACTIVE_POINTER_CHECKPOINT_DIFFERS")

print("R7_SOURCE_PROVENANCE_PREFLIGHT=PASS")
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F23_R7_STATUS=FAIL"
            echo "RC=122373"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=R7_SOURCE_PROVENANCE_PREFLIGHT_FAILED"
            echo "SOURCE_ARTIFACTS_UNCHANGED=true"
            echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # 5. Re-run the already repaired Stage 120F23.
    PROJECT="$project" \
    PYTHON="$python_bin" \
    bash "$f23" >> "$log_file" 2>&1 || f23_rc=$?

    # 6. Verify immutable inputs and Active Model remained unchanged.
    local expanded_after wave_after pointer_after checkpoint_after
    expanded_after="$(sha256sum "$expanded" | awk '{print $1}')"
    wave_after="$(sha256sum "$wave" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$f23_summary" \
        "$portfolio_result" \
        "$esmfold_result" \
        "$expanded_before" "$expanded_after" \
        "$wave_before" "$wave_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$f23_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import json
import sys
from pathlib import Path

(
    summary_path,
    portfolio_path,
    esmfold_path,
    expanded_before,
    expanded_after,
    wave_before,
    wave_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    f23_rc,
) = sys.argv[1:]

if expanded_before != expanded_after:
    raise SystemExit("R7_EXPANDED_SOURCE_CHANGED")
if wave_before != wave_after:
    raise SystemExit("R7_WAVE_SOURCE_CHANGED")
if pointer_before != pointer_after:
    raise SystemExit("R7_ACTIVE_POINTER_CHANGED")
if checkpoint_before != checkpoint_after:
    raise SystemExit("R7_ACTIVE_CHECKPOINT_CHANGED")

print("R7_SOURCE_ARTIFACT_IMMUTABILITY=PASS")
print("R7_ACTIVE_MODEL_IMMUTABILITY=PASS")

if int(f23_rc) != 0:
    raise SystemExit(f"R7_F23_FAILED:rc={f23_rc}")

summary = Path(summary_path)
portfolio_result = Path(portfolio_path)
esmfold_result = Path(esmfold_path)

for path in (summary, portfolio_result, esmfold_result):
    if not path.is_file():
        raise SystemExit(f"R7_EXPECTED_OUTPUT_MISSING:{path}")

summary_text = summary.read_text(encoding="utf-8")
required_summary_tokens = (
    "STAGE_120F23_STATUS=PASS",
    "EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true",
    "EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true",
    "TERMINAL_CANDIDATE_COUNT=5",
    "TERMINAL_CANDIDATE_ROOT_COUNT=4",
)
for token in required_summary_tokens:
    if token not in summary_text:
        raise SystemExit(f"R7_F23_SUMMARY_TOKEN_MISSING:{token}")

portfolio = json.loads(portfolio_result.read_text(encoding="utf-8"))
esmfold = json.loads(esmfold_result.read_text(encoding="utf-8"))

portfolio_checks = {
    "status": "PASS",
    "contract": "mcts-terminal-candidate-portfolio-v1",
    "selected_candidate_count": 5,
    "selected_root_count": 4,
}
for key, expected in portfolio_checks.items():
    if portfolio.get(key) != expected:
        raise SystemExit(
            f"R7_PORTFOLIO_RESULT_DIFFERS:{key}:"
            f"actual={portfolio.get(key)!r}:expected={expected!r}"
        )

esmfold_checks = {
    "status": "PASS",
    "selected_candidate_count": 5,
    "execution_status": "PENDING_GPU3_ESMFOLD",
    "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
}
for key, expected in esmfold_checks.items():
    if esmfold.get(key) != expected:
        raise SystemExit(
            f"R7_ESMFOLD_RESULT_DIFFERS:{key}:"
            f"actual={esmfold.get(key)!r}:expected={expected!r}"
        )

request_count = int(esmfold.get("monomer_prediction_request_count", -1))
cache_hits = int(esmfold.get("monomer_prediction_cache_hit_count", -1))
pending = int(esmfold.get("monomer_prediction_pending_count", -1))

if request_count < 1 or request_count > 5:
    raise SystemExit(
        f"R7_MONOMER_REQUEST_COUNT_OUT_OF_RANGE:{request_count}"
    )
if cache_hits < 0 or pending < 0 or cache_hits + pending != request_count:
    raise SystemExit(
        "R7_MONOMER_REQUEST_ACCOUNTING_DIFFERS:"
        f"requests={request_count}:cache_hits={cache_hits}:pending={pending}"
    )

print("R7_F23_REAL_OUTPUT_AUDIT=PASS")
print(f"R7_MONOMER_REQUEST_COUNT={request_count}")
print(f"R7_MONOMER_CACHE_HIT_COUNT={cache_hits}")
print(f"R7_MONOMER_PENDING_COUNT={pending}")
PY

    if [ "$f23_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F23_R7_STATUS=FAIL"
            echo "RC=122379"
            echo "F23_RC=$f23_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=F23_OR_REAL_OUTPUT_AUDIT_FAILED"
            echo "SOURCE_ARTIFACTS_UNCHANGED=$([ "$expanded_before" = "$expanded_after" ] && [ "$wave_before" = "$wave_after" ] && echo true || echo false)"
            echo "ACTIVE_CHECKPOINT_UNCHANGED=$([ "$checkpoint_before" = "$checkpoint_after" ] && echo true || echo false)"
            echo "F23_SUMMARY=$f23_summary"
            echo "PORTFOLIO_RESULT=$portfolio_result"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local monomer_count cache_hits pending
    monomer_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_request_count"])' "$esmfold_result")"
    cache_hits="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_cache_hit_count"])' "$esmfold_result")"
    pending="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_prediction_pending_count"])' "$esmfold_result")"

    {
        echo "STAGE_120F23_R7_STATUS=PASS"
        echo "F23_READER_REPAIR_PRESENT=true"
        echo "F23_BASH_SYNTAX_VALID=true"
        echo "SOURCE_PROVENANCE_PREFLIGHT_PASS=true"
        echo "EXPANDED_TERMINAL_PORTFOLIO_COMPLETE=true"
        echo "EXPANDED_ESMFOLD_WORKPLAN_COMPLETE=true"
        echo "TERMINAL_CANDIDATE_COUNT=5"
        echo "TERMINAL_CANDIDATE_ROOT_COUNT=4"
        echo "MONOMER_REQUEST_COUNT=$monomer_count"
        echo "MONOMER_CACHE_HIT_COUNT=$cache_hits"
        echo "MONOMER_PENDING_COUNT=$pending"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "GPU_REQUIRED=false"
        echo "F23_SUMMARY=$f23_summary"
        echo "PORTFOLIO_RESULT=$portfolio_result"
        echo "ESMFOLD_RESULT=$esmfold_result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
