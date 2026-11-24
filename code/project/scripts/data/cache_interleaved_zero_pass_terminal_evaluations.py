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
