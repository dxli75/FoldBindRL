#!/usr/bin/env python3
"""Map all MCTS portfolio candidates to frozen terminal values without tree mutation."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from dataclasses import asdict
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.portfolio_anchor_realization import MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT
from foldbindrl.mcts.portfolio_complex_interface import MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
    MCTSPortfolioTerminalEvaluationError,
    evaluate_portfolio_candidate,
)
from foldbindrl.terminal.production_terminal_evaluator import ProductionTerminalMetricConfig


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_terminal_evaluations"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioTerminalEvaluationError("content-addressed terminal evaluation collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _by_candidate(rows, label):
    result = {str(value.get("candidate_id", "")): value for value in rows}
    if "" in result or len(result) != len(rows):
        raise MCTSPortfolioTerminalEvaluationError(f"{label} candidate identity is duplicated")
    return result


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--portfolio-artifact", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--anchor-realization-artifact", required=True, type=Path)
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
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact, MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
        )
        anchor_path, anchor = load_content_addressed(
            args.anchor_realization_artifact, MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
        )
        if monomer.get("source_portfolio_sha256") != portfolio_path.stem \
                or interface.get("source_monomer_gate_sha256") != monomer_path.stem \
                or gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or chemistry.get("source_validity_gate_sha256") != gate_path.stem \
                or anchor.get("source_chemistry_artifact_sha256") != chemistry_path.stem \
                or anchor.get("source_validity_gate_sha256") != gate_path.stem:
            raise MCTSPortfolioTerminalEvaluationError("portfolio terminal provenance differs")
        sources = (portfolio, monomer, interface, gate, chemistry, anchor)
        if len({value.get("target_id") for value in sources}) != 1:
            raise MCTSPortfolioTerminalEvaluationError("portfolio terminal targets differ")
        for source in sources:
            backup = source.get("native_terminal_tree_backup_count", 0)
            if int(backup) != 0 or int(source.get("rl_replay_record_count", -1)) != 0:
                raise MCTSPortfolioTerminalEvaluationError("terminal source contains learning state")

        candidates = portfolio.get("candidates")
        if not isinstance(candidates, list) \
                or len(candidates) != int(portfolio.get("selected_candidate_count", -1)) \
                or len(candidates) != args.expected_candidate_count:
            raise MCTSPortfolioTerminalEvaluationError("portfolio candidate inventory differs")
        candidate_by_id = _by_candidate(candidates, "portfolio")
        monomer_by_id = _by_candidate(monomer["results"], "monomer")
        interface_by_id = _by_candidate(interface["results"], "interface")
        validity_by_id = _by_candidate(gate["decisions"], "validity")
        chemistry_by_id = _by_candidate(chemistry["results"], "chemistry")
        anchor_by_id = _by_candidate(anchor["results"], "anchor")
        if set(candidate_by_id) != set(monomer_by_id):
            raise MCTSPortfolioTerminalEvaluationError("portfolio/monomer candidates differ")
        monomer_pass = {
            value for value, row in monomer_by_id.items() if row["gate_status"] == "PASS"
        }
        validity_pass = {
            value for value, row in validity_by_id.items() if row["validity_status"] == "PASS"
        }
        if set(interface_by_id) != monomer_pass or set(validity_by_id) != monomer_pass \
                or set(chemistry_by_id) != validity_pass or set(anchor_by_id) != validity_pass:
            raise MCTSPortfolioTerminalEvaluationError("terminal stage candidate coverage differs")

        config = ProductionTerminalMetricConfig()
        config.validate()
        decisions = []
        for candidate_id in sorted(candidate_by_id):
            monomer_row = monomer_by_id[candidate_id]
            interface_row = interface_by_id.get(candidate_id)
            validity_row = validity_by_id.get(candidate_id)
            decisions.append(evaluate_portfolio_candidate(
                candidate=candidate_by_id[candidate_id], monomer=monomer_row,
                interface=interface_row, validity=validity_row,
                chemistry=chemistry_by_id.get(candidate_id), anchor=anchor_by_id.get(candidate_id),
                config=config,
            ))
        if len({value["decision_fingerprint"] for value in decisions}) != len(decisions):
            raise MCTSPortfolioTerminalEvaluationError("terminal decision identity is duplicated")
        status_counts = Counter(value["terminal_status"] for value in decisions)
        rewarded = [value for value in decisions if value["terminal_status"] == "PASS_REWARD_READY"]
        rewards = [float(value["terminal_reward"]) for value in rewarded]
        if not rewarded or len(decisions) != len(candidates):
            raise MCTSPortfolioTerminalEvaluationError("terminal evaluation is incomplete")
        document = {
            "contract": MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
            "target_id": portfolio["target_id"],
            "source_search_run_sha256": portfolio.get("source_search_run_sha256", portfolio.get("source_wave_receipt_fingerprint")),
            "source_portfolio_sha256": portfolio_path.stem,
            "source_monomer_gate_sha256": monomer_path.stem,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_anchor_realization_sha256": anchor_path.stem,
            "metric_config": asdict(config), "metric_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "terminal_status_counts": dict(sorted(status_counts.items())),
            "rewarded_candidate_count": len(rewarded),
            "backup_ready_count": sum(bool(value["backup_ready"]) for value in decisions),
            "terminal_reward_minimum": min(rewards),
            "terminal_reward_median": statistics.median(rewards),
            "terminal_reward_maximum": max(rewards),
            "decisions": decisions,
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "reward_semantics": "HARD_GATES_THEN_NON_COMPENSATORY_INTERFACE_REWARD",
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
            "rewarded_candidate_count": document["rewarded_candidate_count"],
            "backup_ready_count": document["backup_ready_count"],
            "terminal_reward_minimum": document["terminal_reward_minimum"],
            "terminal_reward_median": document["terminal_reward_median"],
            "terminal_reward_maximum": document["terminal_reward_maximum"],
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSPortfolioTerminalEvaluationError, KeyError, OSError, TypeError,
            ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
