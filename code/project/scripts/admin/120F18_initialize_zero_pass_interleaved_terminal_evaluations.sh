#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F18
# Install and execute the explicit zero-validity-pass terminal-evaluation path.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local portfolio_sha=c5a13106e08a7fa7fdf85c2f90e35362b9a0340d19ae6fc03c66a88edab7ccc0
    local monomer_sha=05eabe018a4253c9dd718b714cbb9ce8d86590333676037aa60cb7e320da2651
    local interface_sha=9faffcd9a095d3ae797548311ff209917d697117a54d5bfd9ef95980a4ce76df
    local validity_sha=a5b468320bcee2405fba628d9aca5b900dad49c9d8b6d62f37164c15b78f30eb
    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local monomer="$project/cache/mcts_portfolio_monomer_gates/$monomer_sha.json"
    local interface="$project/cache/mcts_portfolio_complex_interface_evidence/$interface_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local module="$project/src/foldbindrl/terminal/interleaved_zero_pass.py"
    local cli="$project/scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
    local test_file="$project/tests/unit/terminal/test_interleaved_zero_pass.py"
    local architecture="$project/docs/architecture/interleaved_zero_pass_terminal_evaluations.md"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F18_zero_pass_terminal_evaluations.json"
    local stderr_file="$log_root/120F18_zero_pass_terminal_evaluations.stderr"
    local summary="$log_root/120F18_SUMMARY.txt"
    local log_file="$log_root/120F18_initialize_zero_pass_interleaved_terminal_evaluations.log"
    local payload report pointer_before pointer_after
    local syntax_rc=0 import_rc=0 test_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$portfolio" ] \
            || [ ! -f "$monomer" ] || [ ! -f "$interface" ] \
            || [ ! -f "$validity" ] || [ ! -f "$pointer" ] \
            || [ ! -f "$project/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" ]; then
        {
            echo 'STAGE_120F18_STATUS=FAIL'
            echo 'RC=12181'
            echo 'REASON=ZERO_PASS_TERMINAL_PREREQUISITE_MISSING'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    report="$log_root/foldbindrl_stage120f18_$(date -u +%Y%m%d_%H%M%S)_$$"
    payload="$report/payload"
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        "$project/tests/unit/terminal" "$project/docs/architecture"

    cat > "$payload/src/foldbindrl/terminal/interleaved_zero_pass.py" <<'PY'
"""Strict zero-validity-pass terminal mapping for an interleaved MCTS wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


ZERO_PASS_TERMINAL_PATH_CONTRACT = "interleaved-zero-pass-terminal-path-v1"


class InterleavedZeroPassError(ValueError):
    """Raised when the zero-pass path is used outside its narrow authority."""


def validate_zero_pass_gate(gate: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    """Return decisions only when the gate truthfully contains zero passing rows."""
    decisions = gate.get("decisions")
    if not isinstance(decisions, list) or not decisions:
        raise InterleavedZeroPassError("complex-validity decisions are absent")
    if int(gate.get("candidate_count", -1)) != len(decisions):
        raise InterleavedZeroPassError("complex-validity candidate accounting differs")
    if int(gate.get("validity_pass_count", -1)) != 0:
        raise InterleavedZeroPassError(
            "zero-pass terminal path cannot consume a passing candidate"
        )
    if int(gate.get("validity_fail_count", -1)) != len(decisions):
        raise InterleavedZeroPassError("zero-pass failure accounting differs")
    for decision in decisions:
        if decision.get("validity_status") != "FAIL":
            raise InterleavedZeroPassError("non-failing validity decision is present")
        reasons = decision.get("failure_reasons")
        if not isinstance(reasons, list) or not reasons:
            raise InterleavedZeroPassError("failed decision lacks failure reasons")
        if decision.get("native_terminal_backup_status") != "PENDING_HARD_GATE_BACKUP":
            raise InterleavedZeroPassError("failed decision lacks pending backup state")
    return decisions


def validate_negative_terminal_decisions(
    decisions: Sequence[Mapping[str, Any]], *, expected_count: int,
) -> None:
    if len(decisions) != expected_count or expected_count < 1:
        raise InterleavedZeroPassError("negative terminal decision count differs")
    for decision in decisions:
        if decision.get("terminal_status") not in {
            "FAIL_MONOMER_GATE", "FAIL_COMPLEX_VALIDITY_GATE",
        }:
            raise InterleavedZeroPassError("zero-pass path emitted a rewarded decision")
        if float(decision.get("terminal_reward", 1.0)) != 0.0:
            raise InterleavedZeroPassError("hard-gate terminal reward must be zero")
        if float(decision.get("backup_value", 0.0)) != -1.0:
            raise InterleavedZeroPassError("hard-gate backup value must be negative one")
        if decision.get("backup_ready") is not True \
                or decision.get("backup_applied") is not False:
            raise InterleavedZeroPassError("negative terminal backup state differs")
        payload = decision.get("pending_backup_payload")
        if not isinstance(payload, Mapping) \
                or float(payload.get("target_value", 0.0)) != -1.0:
            raise InterleavedZeroPassError("negative pending backup payload differs")
PY

    cat > "$payload/scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py" <<'PY'
#!/usr/bin/env python3
"""Create truthful negative terminal labels when a wave has zero validity passes."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.portfolio_complex_interface import (
    MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
)
from foldbindrl.mcts.portfolio_complex_validity import (
    MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
)
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.interleaved_zero_pass import (
    ZERO_PASS_TERMINAL_PATH_CONTRACT,
    InterleavedZeroPassError,
    validate_negative_terminal_decisions,
    validate_zero_pass_gate,
)
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
    evaluate_portfolio_candidate,
)


def _by_candidate(rows, label):
    result = {str(value.get("candidate_id", "")): value for value in rows}
    if "" in result or len(result) != len(rows):
        raise InterleavedZeroPassError(f"{label} candidate identity is duplicated")
    return result


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_terminal_evaluations"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedZeroPassError("content-addressed terminal artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--portfolio-artifact", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio_artifact, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        monomer_path, monomer = load_content_addressed(
            args.monomer_gate_artifact, MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
        )
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact, MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
        )
        validate_zero_pass_gate(gate)
        if monomer.get("source_portfolio_sha256") != portfolio_path.stem \
                or interface.get("source_monomer_gate_sha256") != monomer_path.stem \
                or gate.get("source_interface_evidence_sha256") != interface_path.stem:
            raise InterleavedZeroPassError("zero-pass terminal provenance differs")
        sources = (portfolio, monomer, interface, gate)
        if len({value.get("target_id") for value in sources}) != 1:
            raise InterleavedZeroPassError("zero-pass terminal targets differ")
        for source in sources:
            if int(source.get("native_terminal_tree_backup_count", 0)) != 0 \
                    or int(source.get("rl_replay_record_count", 0)) != 0:
                raise InterleavedZeroPassError("terminal source contains learning state")

        candidates = portfolio.get("candidates")
        if not isinstance(candidates, list) \
                or len(candidates) != args.expected_candidate_count \
                or len(candidates) != int(portfolio.get("selected_candidate_count", -1)):
            raise InterleavedZeroPassError("portfolio candidate inventory differs")
        candidate_by_id = _by_candidate(candidates, "portfolio")
        monomer_by_id = _by_candidate(monomer.get("results", []), "monomer")
        interface_by_id = _by_candidate(interface.get("results", []), "interface")
        validity_by_id = _by_candidate(gate.get("decisions", []), "validity")
        if set(candidate_by_id) != set(monomer_by_id):
            raise InterleavedZeroPassError("portfolio/monomer candidate coverage differs")
        monomer_pass = {
            key for key, row in monomer_by_id.items() if row.get("gate_status") == "PASS"
        }
        if set(interface_by_id) != monomer_pass or set(validity_by_id) != monomer_pass:
            raise InterleavedZeroPassError("complex evidence candidate coverage differs")

        decisions = []
        for candidate_id in sorted(candidate_by_id):
            decisions.append(evaluate_portfolio_candidate(
                candidate=candidate_by_id[candidate_id],
                monomer=monomer_by_id[candidate_id],
                interface=interface_by_id.get(candidate_id),
                validity=validity_by_id.get(candidate_id),
            ))
        validate_negative_terminal_decisions(
            decisions, expected_count=args.expected_candidate_count,
        )
        if len({value["decision_fingerprint"] for value in decisions}) != len(decisions):
            raise InterleavedZeroPassError("terminal decision identity is duplicated")
        status_counts = Counter(value["terminal_status"] for value in decisions)
        backup_values = [float(value["backup_value"]) for value in decisions]
        document = {
            "contract": MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
            "zero_pass_path_contract": ZERO_PASS_TERMINAL_PATH_CONTRACT,
            "target_id": portfolio["target_id"],
            "source_search_run_sha256": portfolio["source_search_run_sha256"],
            "source_portfolio_sha256": portfolio_path.stem,
            "source_monomer_gate_sha256": monomer_path.stem,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_chemistry_artifact_sha256": None,
            "source_anchor_realization_sha256": None,
            "candidate_count": len(decisions),
            "terminal_status_counts": dict(sorted(status_counts.items())),
            "rewarded_candidate_count": 0,
            "negative_terminal_candidate_count": len(decisions),
            "backup_ready_count": len(decisions),
            "terminal_reward_minimum": 0.0,
            "terminal_reward_median": 0.0,
            "terminal_reward_maximum": 0.0,
            "backup_value_minimum": min(backup_values),
            "backup_value_median": statistics.median(backup_values),
            "backup_value_maximum": max(backup_values),
            "decisions": decisions,
            "terminal_metric_mapping_status": "FROZEN_ZERO_PASS_HARD_GATE_PATH",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "chemistry_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
            "anchor_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
            "reward_semantics": "HARD_GATE_NEGATIVE_TRUTH_WITHOUT_FABRICATED_CHEMISTRY",
            "score_is_affinity": False,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "terminal_status_counts": document["terminal_status_counts"],
            "rewarded_candidate_count": 0,
            "negative_terminal_candidate_count": document["negative_terminal_candidate_count"],
            "backup_ready_count": document["backup_ready_count"],
            "backup_value_minimum": document["backup_value_minimum"],
            "backup_value_median": document["backup_value_median"],
            "backup_value_maximum": document["backup_value_maximum"],
            "chemistry_execution_status": document["chemistry_execution_status"],
            "anchor_execution_status": document["anchor_execution_status"],
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": None if cache_path is None else str(cache_path),
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ValueError, KeyError, OSError, TypeError) as exc:
        print(json.dumps({"status": "FAIL", "reason": str(exc)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$payload/tests/unit/terminal/test_interleaved_zero_pass.py" <<'PY'
import pytest

from foldbindrl.terminal.interleaved_zero_pass import (
    InterleavedZeroPassError,
    validate_negative_terminal_decisions,
    validate_zero_pass_gate,
)


def _gate(status="FAIL"):
    decision = {
        "candidate_id": "a" * 64,
        "validity_status": status,
        "failure_reasons": ["LOW_CONFIDENCE"] if status == "FAIL" else [],
        "native_terminal_backup_status": (
            "PENDING_HARD_GATE_BACKUP" if status == "FAIL" else "PENDING_INTERFACE_CHEMISTRY"
        ),
    }
    return {
        "candidate_count": 1,
        "validity_pass_count": 0 if status == "FAIL" else 1,
        "validity_fail_count": 1 if status == "FAIL" else 0,
        "decisions": [decision],
    }


def test_zero_pass_gate_accepts_only_all_failure_inventory():
    assert len(validate_zero_pass_gate(_gate())) == 1
    with pytest.raises(InterleavedZeroPassError):
        validate_zero_pass_gate(_gate("PASS"))


def test_negative_terminal_payload_is_backup_ready():
    decision = {
        "terminal_status": "FAIL_COMPLEX_VALIDITY_GATE",
        "terminal_reward": 0.0,
        "backup_value": -1.0,
        "backup_ready": True,
        "backup_applied": False,
        "pending_backup_payload": {"target_value": -1.0},
    }
    validate_negative_terminal_decisions([decision], expected_count=1)
    with pytest.raises(InterleavedZeroPassError):
        validate_negative_terminal_decisions(
            [{**decision, "backup_value": 0.0}], expected_count=1,
        )
PY

    cat > "$payload/docs/architecture/interleaved_zero_pass_terminal_evaluations.md" <<'MD'
# Interleaved zero-pass terminal evaluations

When every candidate in an interleaved wave fails a frozen structural hard gate,
the absence of chemistry and anchor artifacts is a valid scientific outcome, not
an execution failure. This path maps every failed candidate to terminal reward 0
and MCTS backup value -1 while preserving candidate, root, terminal-node, complete
search-path and decision fingerprints.

The path is deliberately narrow: it rejects any complex-validity artifact that
contains a passing candidate. Passing candidates must use the complete interface
chemistry and anchor-realization reward path. No empty chemistry metric is created,
no gate threshold is relaxed, and no tree statistic is mutated in this stage.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/interleaved_zero_pass.py" \
        "$module" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0750 "$payload/scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py" \
        "$cli" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/tests/unit/terminal/test_interleaved_zero_pass.py" \
        "$test_file" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/docs/architecture/interleaved_zero_pass_terminal_evaluations.md" \
        "$architecture" >> "$log_file" 2>&1 || syntax_rc=1
    if [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$cli" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -c \
            'from foldbindrl.terminal.interleaved_zero_pass import ZERO_PASS_TERMINAL_PATH_CONTRACT; print(ZERO_PASS_TERMINAL_PATH_CONTRACT)' \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
            >> "$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F18_STATUS=FAIL'
            echo 'RC=12182'
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    PYTHONPATH="$project/src" "$python_bin" "$cli" \
        --project-root "$project" \
        --portfolio-artifact "$portfolio" \
        --monomer-gate-artifact "$monomer" \
        --interface-evidence-artifact "$interface" \
        --validity-gate-artifact "$validity" \
        --expected-candidate-count 2 \
        --write > "$result" 2> "$stderr_file" || run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$portfolio_sha" "$monomer_sha" \
                "$interface_sha" "$validity_sha" "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
import pathlib
import re
import sys

project = pathlib.Path(sys.argv[1]).resolve()
result = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
portfolio_sha, monomer_sha, interface_sha, validity_sha = sys.argv[3:7]
pointer_before, pointer_after = sys.argv[7:9]
required = {
    "status": "PASS",
    "target_id": "pdl1_generic_v1",
    "candidate_count": 2,
    "rewarded_candidate_count": 0,
    "negative_terminal_candidate_count": 2,
    "backup_ready_count": 2,
    "backup_value_minimum": -1.0,
    "backup_value_median": -1.0,
    "backup_value_maximum": -1.0,
    "chemistry_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "anchor_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "production_terminal_evaluator_status": "COMPLETE",
    "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"zero-pass terminal result differs: {key}={result.get(key)!r}")
digest = str(result.get("artifact_sha256", ""))
path = pathlib.Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache" / "mcts_portfolio_terminal_evaluations").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest) or path != root / f"{digest}.json" \
        or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("zero-pass content-addressed terminal artifact differs")
document = json.loads(path.read_text(encoding="utf-8"))
required_document = {
    "contract": "mcts-portfolio-terminal-evaluation-v1",
    "zero_pass_path_contract": "interleaved-zero-pass-terminal-path-v1",
    "source_portfolio_sha256": portfolio_sha,
    "source_monomer_gate_sha256": monomer_sha,
    "source_interface_evidence_sha256": interface_sha,
    "source_validity_gate_sha256": validity_sha,
    "source_chemistry_artifact_sha256": None,
    "source_anchor_realization_sha256": None,
    "candidate_count": 2,
    "rewarded_candidate_count": 0,
    "negative_terminal_candidate_count": 2,
    "backup_ready_count": 2,
    "chemistry_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "anchor_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "score_is_affinity": False,
}
for key, expected in required_document.items():
    if document.get(key) != expected:
        raise SystemExit(f"stored zero-pass terminal artifact differs: {key}")
decisions = document.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 2:
    raise SystemExit("zero-pass terminal decision inventory differs")
for decision in decisions:
    if decision.get("terminal_status") != "FAIL_COMPLEX_VALIDITY_GATE" \
            or float(decision.get("backup_value", 0.0)) != -1.0 \
            or float(decision.get("terminal_reward", 1.0)) != 0.0 \
            or decision.get("backup_ready") is not True:
        raise SystemExit("zero-pass negative terminal semantics differ")
    payload = decision.get("pending_backup_payload")
    path_nodes = decision.get("search_path_node_ids")
    if not isinstance(payload, dict) or not isinstance(path_nodes, list) or not path_nodes \
            or payload.get("search_path_node_ids") != path_nodes \
            or payload.get("terminal_node_id") != path_nodes[-1]:
        raise SystemExit("zero-pass full-path backup binding differs")
if pointer_before != pointer_after:
    raise SystemExit("active model pointer changed during zero-pass terminal mapping")
print("ZERO_PASS_INTERLEAVED_TERMINAL_AUDIT=PASS")
print("NEGATIVE_TERMINAL_CANDIDATE_COUNT=2")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F18_STATUS=FAIL'
            echo 'RC=12189'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'FROZEN_THRESHOLDS_UNCHANGED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local terminal_sha terminal_path status_counts
    terminal_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    terminal_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    status_counts="$("$python_bin" -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["terminal_status_counts"],sort_keys=True,separators=(",",":")))' "$result")"
    {
        echo 'STAGE_120F18_STATUS=PASS'
        echo 'ZERO_PASS_INTERLEAVED_TERMINAL_PATH_READY=true'
        echo 'ZERO_PASS_INTERLEAVED_TERMINAL_EVALUATION_COMPLETE=true'
        echo 'VALIDITY_PASS_COUNT=0'
        echo 'VALIDITY_FAIL_COUNT=2'
        echo 'CHEMISTRY_EXECUTION_STATUS=SKIPPED_NO_VALID_CANDIDATES'
        echo 'ANCHOR_EXECUTION_STATUS=SKIPPED_NO_VALID_CANDIDATES'
        echo 'FABRICATED_CHEMISTRY_METRICS_PREVENTED=true'
        echo 'TERMINAL_CANDIDATE_COUNT=2'
        echo 'NEGATIVE_TERMINAL_CANDIDATE_COUNT=2'
        echo "TERMINAL_STATUS_COUNTS=$status_counts"
        echo 'TERMINAL_REWARD=0.0'
        echo 'MCTS_BACKUP_VALUE=-1.0'
        echo 'FULL_SEARCH_PATH_BACKUP_PAYLOAD_READY=true'
        echo 'EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT'
        echo 'NATIVE_TERMINAL_BACKUP_COUNT=0'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'FROZEN_THRESHOLDS_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo "TERMINAL_EVALUATION_SHA256=$terminal_sha"
        echo "TERMINAL_EVALUATION=$terminal_path"
        echo "MODULE=$module"
        echo "CLI=$cli"
        echo "TEST=$test_file"
        echo "ARCHITECTURE=$architecture"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
