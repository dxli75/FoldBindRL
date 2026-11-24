#!/usr/bin/env python3
"""Execute real on-demand packing on legal actions outside the old packing mask."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("artifact must contain one JSON object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--request-limit", default=8, type=int)
    parser.add_argument("--candidate-limit", default=8, type=int)
    parser.add_argument("--cumulative-probability", default=0.95, type=float)
    args = parser.parse_args(argv)
    try:
        if args.request_limit < 1:
            raise ValueError("request limit must be positive")
        contexts = load(args.context_artifact.resolve())
        verified = load(args.verified_context_artifact.resolve())
        roots = load(args.packing_root_artifact.resolve())
        source_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        root_values = sorted(roots["roots"], key=lambda value: str(value["root_id"]))
        requests = []
        for root in root_values:
            context_id = str(root["context_id"])
            verified_context = verified_by_id[context_id]
            source = source_by_id[str(verified_context["source_context_id"])]
            static = static_by_id[str(source["scaffold_static_id"])]
            order = str(static["amino_acid_order"])
            old_mask = verified_context["rotamer_verified_action_mask"]
            sequence = str(root["sequence"])
            options = []
            for position, row in enumerate(static["legal_action_mask"]):
                if position <= 0 or position >= len(sequence) - 1:
                    continue
                for aa_index, allowed in enumerate(row):
                    aa = order[aa_index]
                    score = float(source["interaction_opportunity"][position][aa_index])
                    if allowed and score > 0.0 and aa != sequence[position]:
                        outside_old_mask = not bool(old_mask[position][aa_index])
                        options.append((not outside_old_mask, -score, position, aa))
            if not options:
                continue
            _, _, position, aa = sorted(options)[0]
            requests.append(OnDemandPackingRequest.create(
                context_id=context_id,
                scaffold_id=str(root["scaffold_id"]),
                pose_id=str(root["pose_id"]),
                current_sequence=sequence,
                position=position,
                target_amino_acid=aa,
                remaining_budget=int(root["initial_mcts_state"]["remaining_budget"]),
                mutation_history=tuple(root["initial_mcts_state"].get("mutation_history", ())),
            ))
            if len(requests) >= args.request_limit:
                break
        if not requests:
            raise ValueError("no legal positive-opportunity smoke requests were found")

        resolver = StaticGeometryResolver(
            project_root=args.project_root,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        config = OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=args.candidate_limit,
            cumulative_probability=args.cumulative_probability,
        )
        with BBDepOnDemandPackingProvider(
            project_root=args.project_root,
            resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=config,
        ) as raw:
            provider = CachedOnDemandPackingProvider(raw)
            decisions = []
            for request in requests:
                geometry = resolver.resolve(request.context_id)
                first = provider.evaluate(request, geometry)
                second = provider.evaluate(request, geometry)
                if first.decision_fingerprint != second.decision_fingerprint:
                    raise ValueError("cached on-demand decision is non-deterministic")
                decisions.append((request, first))
            reasons = Counter(value.reason for _, value in decisions)
            counts = [value.evaluated_candidate_count for _, value in decisions]
            result = {
                "status": "PASS",
                "provider_id": provider.provider_id,
                "request_count": len(decisions),
                "distinct_context_count": len({value.context_id for value, _ in decisions}),
                "feasible_count": sum(value.feasible for _, value in decisions),
                "infeasible_count": sum(not value.feasible for _, value in decisions),
                "decision_reason_counts": dict(sorted(reasons.items())),
                "evaluated_candidate_count_total": sum(counts),
                "evaluated_candidate_count_median": statistics.median(counts),
                "real_bbdep_called": sum(counts) > 0,
                "real_simultaneous_packing_observed": any(value.feasible for _, value in decisions),
                "decision_cache_count": len(provider.cache),
                "packing_role": "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE",
                "production_mcts_wired": False,
                "packing_action_mask_behavior_changed": False,
            }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
