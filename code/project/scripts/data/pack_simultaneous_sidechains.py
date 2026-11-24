#!/usr/bin/env python3
"""Build deterministic simultaneous side-chain packings from directional-ready rotamers."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.rotamer_library.directional_geometry import DIRECTIONAL_GEOMETRY_CONTRACT
from foldbindrl.rotamer_library.simultaneous_packing import (
    SimultaneousPackingCollectionBuilder,
    SimultaneousPackingConfig,
    SimultaneousPackingError,
    SimultaneousPackingStore,
)


def _load(source: Path):
    path = source.resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise SimultaneousPackingError("directional artifact is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise SimultaneousPackingError("directional artifact is not valid JSON") from error
    if document.get("contract") != DIRECTIONAL_GEOMETRY_CONTRACT:
        raise SimultaneousPackingError("unsupported directional artifact contract")
    return path, document


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--directional-artifact", required=True, type=Path)
    parser.add_argument("--hard-clash-distance", default=1.80, type=float)
    parser.add_argument("--minimum-packed-positions", default=2, type=int)
    parser.add_argument("--maximum-candidates-per-position", default=12, type=int)
    parser.add_argument("--solution-limit-per-context", default=16, type=int)
    parser.add_argument("--search-node-limit-per-context", default=500000, type=int)
    parser.add_argument("--output-context-limit", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = _load(args.directional_artifact)
        config = SimultaneousPackingConfig(
            hard_clash_distance_angstrom=args.hard_clash_distance,
            minimum_packed_positions=args.minimum_packed_positions,
            maximum_candidates_per_position=args.maximum_candidates_per_position,
            solution_limit_per_context=args.solution_limit_per_context,
            search_node_limit_per_context=args.search_node_limit_per_context,
        )
        document = SimultaneousPackingCollectionBuilder(config).build(
            directional=source,
            directional_sha256=source_path.stem,
            output_context_limit=args.output_context_limit,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = SimultaneousPackingStore(args.project_root).write(document)
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise SimultaneousPackingError("packing artifact failed semantic roundtrip")
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "source_context_count": document["source_context_count"],
            "source_candidate_count": document["source_candidate_count"],
            "evaluated_cross_position_pair_count": document[
                "evaluated_cross_position_pair_count"
            ],
            "compatible_pair_count": document["compatible_pair_count"],
            "conflict_pair_count": document["conflict_pair_count"],
            "total_search_node_count": document["total_search_node_count"],
            "packable_context_count": document["packable_context_count"],
            "packable_scaffold_count": document["packable_scaffold_count"],
            "selected_context_count": document["selection"]["selected_context_count"],
            "selected_scaffold_count": document["selection"]["selected_scaffold_count"],
            "selected_source_family_counts": document["selection"][
                "selected_source_family_counts"
            ],
            "best_packed_position_count_minimum": document[
                "best_packed_position_count_minimum"
            ],
            "best_packed_position_count_median": document[
                "best_packed_position_count_median"
            ],
            "best_packed_position_count_maximum": document[
                "best_packed_position_count_maximum"
            ],
            "top_context": document["selected"][0] if document["selected"] else None,
            "score_semantics": document["score_semantics"],
            "simultaneous_sidechain_packing_status": document[
                "simultaneous_sidechain_packing_status"
            ],
            "production_rotamer_feasibility_ready": document[
                "production_rotamer_feasibility_ready"
            ],
            "mcts_context_upgrade_status": document["mcts_context_upgrade_status"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (SimultaneousPackingError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
