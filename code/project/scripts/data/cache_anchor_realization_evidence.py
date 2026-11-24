#!/usr/bin/env python3
"""Join final chemistry to packing-bound roots and cache anchor realization."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.anchor_realization import (
    AnchorRealizationError, evaluate_root_anchor_realization,
)


CONTRACT = "predicted-complex-anchor-realization-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "anchor_realization_evidence"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise AnchorRealizationError("content-addressed anchor-realization collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--simultaneous-packing-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact,
            "boltz2-validity-passing-interface-chemistry-collection-v1",
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, "boltz2-complex-validity-gate-collection-v1",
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
            raise AnchorRealizationError("anchor-realization source provenance differs")
        targets = {value.get("target_id") for value in (chemistry, gate, roots, verified, packing)}
        if len(targets) != 1:
            raise AnchorRealizationError("anchor-realization source targets differ")
        if int(chemistry.get("mcts_backup_count", -1)) != 0 \
                or int(chemistry.get("rl_replay_record_count", -1)) != 0:
            raise AnchorRealizationError("chemistry artifact unexpectedly contains learning state")
        chemistry_rows = chemistry.get("results")
        if not isinstance(chemistry_rows, list) \
                or len(chemistry_rows) != int(chemistry.get("candidate_count", -1)):
            raise AnchorRealizationError("chemistry candidate inventory differs")
        if args.expected_candidate_count > 0 and len(chemistry_rows) != args.expected_candidate_count:
            raise AnchorRealizationError("chemistry candidate count differs from expectation")
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        packing_by_id = {str(value["context_id"]): value for value in packing["contexts"]}
        candidate_results = []
        all_root_results = []
        for row in chemistry_rows:
            root_ids = tuple(sorted(str(value) for value in row.get("root_ids", [])))
            if not root_ids:
                raise AnchorRealizationError("chemistry candidate has no packing-bound root")
            root_results = []
            for root_id in root_ids:
                root = root_by_id.get(root_id)
                if root is None or str(root["sequence"]) != str(row["binder_sequence"]):
                    raise AnchorRealizationError("Boltz binder sequence and packing root differ")
                context = verified_by_id.get(str(root["context_id"]))
                packed = packing_by_id.get(str(root["source_context_id"]))
                if context is None or packed is None:
                    raise AnchorRealizationError("root context is absent from packing provenance")
                result = evaluate_root_anchor_realization(
                    root=root, verified_context=context, packing_context=packed,
                    observed_interactions=row["chemistry"]["interaction_inventory"],
                )
                root_results.append(result); all_root_results.append(result)
            root_results.sort(key=lambda value: (
                -float(value["weighted_anchor_realization"]),
                -float(value["anchor_realization_fraction"]), value["root_id"],
            ))
            best = root_results[0]
            candidate_results.append({
                "runtime_request_key": row["runtime_request_key"],
                "binder_sequence": row["binder_sequence"],
                "structure_sha256": row["structure_sha256"],
                "chemistry_fingerprint": row["chemistry"]["chemistry_fingerprint"],
                "root_count": len(root_results),
                "best_root_id": best["root_id"],
                "anchor_realization_fraction": best["anchor_realization_fraction"],
                "weighted_anchor_realization": best["weighted_anchor_realization"],
                "anchor_position_realization_fraction": best["anchor_position_realization_fraction"],
                "root_realizations": root_results,
            })
        values = [float(value["weighted_anchor_realization"]) for value in candidate_results]
        document = {
            "contract": CONTRACT,
            "target_id": chemistry["target_id"],
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_packing_root_artifact_sha256": roots_path.stem,
            "source_verified_context_artifact_sha256": verified_path.stem,
            "source_simultaneous_packing_artifact_sha256": packing_path.stem,
            "candidate_count": len(candidate_results),
            "root_realization_count": len(all_root_results),
            "results": candidate_results,
            "weighted_anchor_realization_minimum": min(values),
            "weighted_anchor_realization_median": statistics.median(values),
            "weighted_anchor_realization_maximum": max(values),
            "zero_anchor_realization_candidate_count": sum(value == 0.0 for value in values),
            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "anchor_realization_status": "COMPLETE",
            "score_semantics": "DESIGN_INTENT_REALIZATION_NOT_AFFINITY",
            "terminal_reward_status": "PENDING_COMPLEX_METRIC_MAPPING_AND_TERMINAL_EVALUATOR",
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "root_realization_count": document["root_realization_count"],
            "weighted_anchor_realization_minimum": document["weighted_anchor_realization_minimum"],
            "weighted_anchor_realization_median": document["weighted_anchor_realization_median"],
            "weighted_anchor_realization_maximum": document["weighted_anchor_realization_maximum"],
            "zero_anchor_realization_candidate_count": document["zero_anchor_realization_candidate_count"],
            "full_anchor_realization_candidate_count": document["full_anchor_realization_candidate_count"],
            "anchor_realization_status": "COMPLETE",
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (AnchorRealizationError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
