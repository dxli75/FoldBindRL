#!/usr/bin/env python3
"""Audit recovery of known simultaneous packings through the F3 runtime chain."""

from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import statistics
import sys

from foldbindrl.mcts.on_demand_packing_positive_control import (
    build_known_packing_positive_controls,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path: Path):
    with path.open(encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValueError("artifact root must be an object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--request-limit", default=32, type=int)
    parser.add_argument("--minimum-feasible-count", default=1, type=int)
    parser.add_argument("--candidate-limit", default=16, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    args = parser.parse_args(argv)
    try:
        if args.minimum_feasible_count < 1:
            raise ValueError("minimum feasible count must be positive")
        contexts = load(args.context_artifact.resolve())
        verified = load(args.verified_context_artifact.resolve())
        controls = build_known_packing_positive_controls(
            generalized_contexts=contexts,
            verified_contexts=verified,
            request_limit=args.request_limit,
        )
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
            evaluated = []
            for control in controls:
                geometry = resolver.resolve(control.request.context_id)
                first = provider.evaluate(control.request, geometry)
                second = provider.evaluate(control.request, geometry)
                if first.decision_fingerprint != second.decision_fingerprint:
                    raise ValueError("positive-control cache replay is non-deterministic")
                evaluated.append((control, first))
        feasible = [(control, value) for control, value in evaluated if value.feasible]
        if len(feasible) < args.minimum_feasible_count:
            raise ValueError(
                "known-packing positive controls were not recovered: "
                f"feasible={len(feasible)}, required={args.minimum_feasible_count}, "
                f"reasons={dict(Counter(value.reason for _, value in evaluated))}"
            )
        reasons = Counter(value.reason for _, value in evaluated)
        candidate_counts = [value.evaluated_candidate_count for _, value in evaluated]
        result = {
            "status": "PASS",
            "audit_contract": "known-packing-on-demand-positive-control-audit-v1",
            "provider_id": provider.provider_id,
            "positive_control_request_count": len(evaluated),
            "positive_control_feasible_count": len(feasible),
            "positive_control_infeasible_count": len(evaluated) - len(feasible),
            "positive_control_recovery_fraction": len(feasible) / len(evaluated),
            "decision_reason_counts": dict(sorted(reasons.items())),
            "distinct_context_count": len({x.request.context_id for x, _ in evaluated}),
            "real_bbdep_called": sum(candidate_counts) > 0,
            "real_simultaneous_packing_observed": True,
            "proposal_containment_gate_observed": all(
                value.packing_fingerprints for _, value in feasible
            ),
            "evaluated_candidate_count_total": sum(candidate_counts),
            "evaluated_candidate_count_median": statistics.median(candidate_counts),
            "source_packing_fingerprint_count": len({
                control.source_packing_fingerprint for control, _ in evaluated
            }),
            "recovered_context_ids": sorted({
                control.request.context_id for control, _ in feasible
            }),
            "recovered_request_fingerprints": sorted(
                control.request.request_fingerprint for control, _ in feasible
            ),
            "production_mcts_wired": False,
            "packing_action_mask_behavior_changed": False,
            "gpu_required": False,
        }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
