#!/usr/bin/env python3
"""Reconcile MCTS terminal packing intent with observed Boltz2 interface chemistry."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.anchor_realization import AnchorRealizationError, evaluate_root_anchor_realization
from foldbindrl.mcts.portfolio_anchor_realization import (
    MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
    MCTSPortfolioAnchorRealizationError,
    candidate_packing_root_view,
)
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_anchor_realization"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioAnchorRealizationError("content-addressed portfolio anchor collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--simultaneous-packing-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--on-demand-packing", action="store_true")
    parser.add_argument("--context-artifact", type=Path)
    parser.add_argument("--field-artifact", type=Path)
    parser.add_argument("--rotamer-index-artifact", type=Path)
    parser.add_argument("--geometry-audit", type=Path)
    parser.add_argument("--scaffold-root", type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--on-demand-candidate-limit", type=int, default=16)
    parser.add_argument("--on-demand-cumulative-probability", type=float, default=0.99)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact, MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        packing_path, packing = load_content_addressed(
            args.simultaneous_packing_artifact, "simultaneous-sidechain-packing-v1",
        )
        if chemistry.get("source_validity_gate_sha256") != gate_path.stem \
                or roots.get("verified_context_artifact_sha256") != verified_path.stem \
                or verified.get("packing_artifact_sha256") != packing_path.stem:
            raise MCTSPortfolioAnchorRealizationError("portfolio anchor source provenance differs")
        targets = {value.get("target_id") for value in (chemistry, gate, roots, verified, packing)}
        if len(targets) != 1:
            raise MCTSPortfolioAnchorRealizationError("portfolio anchor source targets differ")
        if int(chemistry.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(chemistry.get("rl_replay_record_count", -1)) != 0:
            raise MCTSPortfolioAnchorRealizationError("chemistry artifact contains learning state")
        rows = chemistry.get("results")
        if not isinstance(rows, list) or len(rows) != int(chemistry.get("candidate_count", -1)) \
                or len(rows) != args.expected_candidate_count:
            raise MCTSPortfolioAnchorRealizationError("chemistry candidate inventory differs")
        passing_ids = {
            str(value["candidate_id"]) for value in gate["decisions"]
            if value["validity_status"] == "PASS"
        }
        if passing_ids != {str(value["candidate_id"]) for value in rows}:
            raise MCTSPortfolioAnchorRealizationError("chemistry candidates differ from validity gate")

        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        packing_by_id = {str(value["context_id"]): value for value in packing["contexts"]}
        replayer = None
        if args.on_demand_packing:
            required_runtime = (
                args.context_artifact, args.field_artifact,
                args.rotamer_index_artifact, args.geometry_audit,
                args.scaffold_root, args.receptor,
            )
            if any(value is None for value in required_runtime):
                raise MCTSPortfolioAnchorRealizationError(
                    "on-demand terminal replay assets are incomplete"
                )
            replayer = OnDemandTerminalPackingReplayer(
                project_root=args.project_root,
                context_artifact=args.context_artifact,
                verified_context_artifact=args.verified_context_artifact,
                field_artifact=args.field_artifact,
                rotamer_index_artifact=args.rotamer_index_artifact,
                geometry_audit=args.geometry_audit,
                scaffold_root=args.scaffold_root,
                receptor=args.receptor,
                candidate_limit=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            )
        results = []
        for row in sorted(rows, key=lambda value: str(value["candidate_id"])):
            seed_root = root_by_id.get(str(row["root_id"]))
            verified_context = verified_by_id.get(str(row["context_id"]))
            if seed_root is None or verified_context is None:
                raise MCTSPortfolioAnchorRealizationError("candidate seed root or context is absent")
            packing_context = packing_by_id.get(str(seed_root["source_context_id"]))
            if packing_context is None:
                raise MCTSPortfolioAnchorRealizationError("candidate packing context is absent")
            if replayer is None:
                root_view = candidate_packing_root_view(
                    row, seed_root=seed_root, verified_context=verified_context,
                    packing_context=packing_context,
                )
                evaluation_verified_context = verified_context
                evaluation_packing_context = packing_context
                replay_fingerprint = None
            else:
                replayed = replayer.replay(row, seed_root=seed_root)
                root_view = replayed["root"]
                evaluation_verified_context = replayed["verified_context"]
                evaluation_packing_context = replayed["packing_context"]
                replay_fingerprint = replayed["replay_fingerprint"]
            realization = evaluate_root_anchor_realization(
                root=root_view, verified_context=evaluation_verified_context,
                packing_context=evaluation_packing_context,
                observed_interactions=row["chemistry"]["interaction_inventory"],
            )
            results.append({
                "candidate_id": row["candidate_id"], "root_id": row["root_id"],
                "task_id": row["task_id"], "context_id": row["context_id"],
                "scaffold_static_id": row["scaffold_static_id"],
                "scaffold_id": row["scaffold_id"], "pose_id": row["pose_id"],
                "sequence": row["sequence"], "mutation_history": row["mutation_history"],
                "search_path_node_ids": row["search_path_node_ids"],
                "path_fingerprint": row["path_fingerprint"],
                "runtime_request_key": row["runtime_request_key"],
                "structure_sha256": row["structure_sha256"],
                "validity_decision_fingerprint": row["validity_decision_fingerprint"],
                "chemistry_fingerprint": row["chemistry"]["chemistry_fingerprint"],
                "terminal_compatible_packing_fingerprints": row[
                    "terminal_compatible_packing_fingerprints"
                ],
                "terminal_packing_evidence_mode": (
                    "ON_DEMAND_DETERMINISTIC_REPLAY"
                    if replayer is not None else "PRECOMPUTED_INVENTORY"
                ),
                "terminal_packing_replay_fingerprint": replay_fingerprint,
                "anchor_realization": realization,
                "anchor_realization_fraction": realization["anchor_realization_fraction"],
                "weighted_anchor_realization": realization["weighted_anchor_realization"],
                "anchor_position_realization_fraction": realization[
                    "anchor_position_realization_fraction"
                ],
                "native_terminal_backup_status": "PENDING_TERMINAL_METRIC_MAPPING",
                "native_terminal_tree_backup_count": 0,
                "rl_replay_record_count": 0,
            })
        values = [float(value["weighted_anchor_realization"]) for value in results]
        document = {
            "contract": MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
            "target_id": chemistry["target_id"],
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_packing_root_artifact_sha256": roots_path.stem,
            "source_verified_context_artifact_sha256": verified_path.stem,
            "source_simultaneous_packing_artifact_sha256": packing_path.stem,
            "source_portfolio_sha256": chemistry["source_portfolio_sha256"],
            "candidate_count": len(results),
            "root_realization_count": len(results),
            "results": results,
            "weighted_anchor_realization_minimum": min(values),
            "weighted_anchor_realization_median": statistics.median(values),
            "weighted_anchor_realization_maximum": max(values),
            "zero_anchor_realization_candidate_count": sum(value == 0.0 for value in values),
            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "terminal_packing_evidence_mode": (
                "ON_DEMAND_DETERMINISTIC_REPLAY"
                if replayer is not None else "PRECOMPUTED_INVENTORY"
            ),
            "on_demand_terminal_replay_count": (
                len(results) if replayer is not None else 0
            ),
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": "PENDING_METRIC_MAPPING",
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
            "root_realization_count": document["root_realization_count"],
            "weighted_anchor_realization_minimum": document["weighted_anchor_realization_minimum"],
            "weighted_anchor_realization_median": document["weighted_anchor_realization_median"],
            "weighted_anchor_realization_maximum": document["weighted_anchor_realization_maximum"],
            "zero_anchor_realization_candidate_count": document[
                "zero_anchor_realization_candidate_count"
            ],
            "full_anchor_realization_candidate_count": document[
                "full_anchor_realization_candidate_count"
            ],
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": "PENDING_METRIC_MAPPING",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (AnchorRealizationError, MCTSPortfolioAnchorRealizationError, KeyError,
            OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
