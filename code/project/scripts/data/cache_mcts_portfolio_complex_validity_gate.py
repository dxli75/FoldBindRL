#!/usr/bin/env python3
"""Apply frozen non-compensatory complex validity to MCTS portfolio candidates."""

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
from foldbindrl.evaluators.complex_validity_gate import ComplexValidityGateConfig
from foldbindrl.mcts.portfolio_complex_interface import (
    MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
)
from foldbindrl.mcts.portfolio_complex_validity import (
    MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
    MCTSPortfolioComplexValidityError,
    evaluate_candidate_complex_validity,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_complex_validity_gates"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioComplexValidityError("content-addressed portfolio validity collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = load_content_addressed(
            args.interface_evidence_artifact,
            MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
        )
        records = source.get("results")
        if not isinstance(records, list) \
                or len(records) != int(source.get("candidate_count", -1)) \
                or source.get("complex_interface_geometry_status") != "COMPLETE" \
                or source.get("candidate_provenance_status") != "CURRENT_MCTS_WORKPLAN_BOUND":
            raise MCTSPortfolioComplexValidityError("portfolio interface evidence is incomplete")
        if len(records) != args.expected_candidate_count:
            raise MCTSPortfolioComplexValidityError("portfolio candidate count differs")
        if int(source.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(source.get("rl_replay_record_count", -1)) != 0:
            raise MCTSPortfolioComplexValidityError("interface evidence contains learning state")

        config = ComplexValidityGateConfig()
        config.validate()
        decisions = [
            evaluate_candidate_complex_validity(value, config=config) for value in records
        ]
        candidate_ids = [str(value["candidate_id"]) for value in decisions]
        fingerprints = [str(value["decision_fingerprint"]) for value in decisions]
        if len(set(candidate_ids)) != len(decisions) \
                or len(set(fingerprints)) != len(decisions):
            raise MCTSPortfolioComplexValidityError("candidate validity identity is duplicated")
        failures = Counter(
            reason for value in decisions for reason in value["failure_reasons"]
        )
        passing = [value for value in decisions if value["validity_status"] == "PASS"]
        interface_confidences = [float(value["interface_confidence"]) for value in decisions]
        document = {
            "contract": MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
            "target_id": source["target_id"],
            "source_interface_evidence_sha256": source_path.stem,
            "source_boltz_run_sha256": source["source_boltz_run_sha256"],
            "source_boltz_workplan_sha256": source["source_boltz_workplan_sha256"],
            "source_monomer_gate_sha256": source["source_monomer_gate_sha256"],
            "source_portfolio_sha256": source["source_portfolio_sha256"],
            "target_registry_fingerprint": source["target_registry_fingerprint"],
            "target_patch_fingerprint": source["target_patch_fingerprint"],
            "gate_config": asdict(config),
            "gate_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "validity_pass_count": len(passing),
            "validity_fail_count": len(decisions) - len(passing),
            "failure_reason_counts": dict(sorted(failures.items())),
            "interface_confidence_minimum": min(interface_confidences),
            "interface_confidence_median": statistics.median(interface_confidences),
            "interface_confidence_maximum": max(interface_confidences),
            "eligible_candidate_ids": sorted(value["candidate_id"] for value in passing),
            "decisions": decisions,
            "threshold_policy": "FROZEN_INSTALLED_STRUCTURE_REWARD_VALIDITY_THRESHOLDS",
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_recalibrated_on_current_portfolio": False,
            "gate_semantics": "NON_COMPENSATORY_CANDIDATE_COMPLEX_VALIDITY_NOT_AFFINITY",
            "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
            "terminal_reward_status": "PENDING",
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
            "validity_pass_count": document["validity_pass_count"],
            "validity_fail_count": document["validity_fail_count"],
            "failure_reason_counts": document["failure_reason_counts"],
            "interface_confidence_minimum": document["interface_confidence_minimum"],
            "interface_confidence_median": document["interface_confidence_median"],
            "interface_confidence_maximum": document["interface_confidence_maximum"],
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_recalibrated_on_current_portfolio": False,
            "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSPortfolioComplexValidityError, KeyError, OSError, TypeError,
            ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
