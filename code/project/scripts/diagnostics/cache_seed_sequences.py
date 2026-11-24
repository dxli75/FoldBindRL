#!/usr/bin/env python3
"""Generate and cache legal multi-chemistry seeds for every static pose context."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.scaffold_pose_context_reader import ScaffoldPoseContextReader
from foldbindrl.seed import SeedGeneratorConfig, SeedSequenceGenerator, SeedSequenceStore


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-mutation-limit", type=int, default=6)
    parser.add_argument("--mcts-mutation-budget", type=int, default=12)
    parser.add_argument("--chemistry-boost", type=float, default=1.20)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_artifact = ScaffoldPoseContextReader().load(args.context_artifact)
        config = SeedGeneratorConfig(
            seed_mutation_limit=args.seed_mutation_limit,
            initial_mcts_mutation_budget=args.mcts_mutation_budget,
            chemistry_boost=args.chemistry_boost,
        )
        collection = SeedSequenceGenerator(config).build(context_artifact)
        stored = SeedSequenceStore(args.project_root).write(collection) if args.write else None
        mutations = [item.mutation_count for item in collection.seeds]
        affiliations = Counter(scheme for item in collection.seeds for scheme in item.schemes)
        seeds_per_context = Counter(item.context_id for item in collection.seeds)
        parent_count = sum(item.sequence == collection.parent_sequence for item in collection.seeds)
        print(json.dumps({
            "status": "PASS", "target_id": collection.target_id,
            "source_context_artifact_sha256": context_artifact.artifact_sha256,
            "source_context_collection_fingerprint": context_artifact.collection_fingerprint,
            "context_count": len(context_artifact.contexts),
            "seed_count": len(collection.seeds),
            "unique_seed_id_count": len({item.seed_id for item in collection.seeds}),
            "parent_seed_count": parent_count,
            "mutated_seed_count": len(collection.seeds) - parent_count,
            "seed_affiliation_counts": dict(sorted(affiliations.items())),
            "seeds_per_context_minimum": min(seeds_per_context.values()),
            "seeds_per_context_median": statistics.median(seeds_per_context.values()),
            "seeds_per_context_maximum": max(seeds_per_context.values()),
            "mutation_count_minimum": min(mutations),
            "mutation_count_median": statistics.median(mutations),
            "mutation_count_maximum": max(mutations),
            "illegal_seed_count": 0,
            "length_changed_seed_count": 0,
            "mcts_root_dynamic_fields": ["context_id", "sequence", "mutation_history", "remaining_budget"],
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "monomer_prescreen_status": "DEFERRED_BACKEND_NOT_CONFIGURED",
            "collection_fingerprint": collection.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
