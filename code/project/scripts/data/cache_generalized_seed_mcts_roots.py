#!/usr/bin/env python3
"""Generate legal deterministic seeds and dynamic-only dry-run MCTS roots."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.seed.generalized_seed_roots import (
    GeneralizedSeedConfig, GeneralizedSeedError, GeneralizedSeedRootBuilder,
    GeneralizedSeedRootStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-mutation-limit", type=int, default=6)
    parser.add_argument("--mcts-mutation-budget", type=int, default=12)
    parser.add_argument("--chemistry-boost", type=float, default=1.20)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, context_document = load_content_addressed(
            args.context_artifact,
            "generalized-multi-scaffold-pose-context-collection-v1",
        )
        config = GeneralizedSeedConfig(
            args.seed_mutation_limit, args.mcts_mutation_budget, args.chemistry_boost,
        )
        document = GeneralizedSeedRootBuilder(config).build(context_path.stem, context_document)
        stored = GeneralizedSeedRootStore(args.project_root).write(document) if args.write else None
        roots = document["roots"]
        mutations = [int(item["seed_mutation_count"]) for item in roots]
        affiliation = Counter(scheme for item in roots for scheme in item["schemes"])
        per_context = Counter(str(item["context_id"]) for item in roots)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "scaffold_count": document["scaffold_count"],
            "context_count": document["context_count"], "root_count": len(roots),
            "unique_root_id_count": len({item["root_id"] for item in roots}),
            "roots_per_context_minimum": min(per_context.values()),
            "roots_per_context_median": statistics.median(per_context.values()),
            "roots_per_context_maximum": max(per_context.values()),
            "mutation_count_minimum": min(mutations),
            "mutation_count_median": statistics.median(mutations),
            "mutation_count_maximum": max(mutations),
            "parent_root_count": sum(value == 0 for value in mutations),
            "mutated_root_count": sum(value > 0 for value in mutations),
            "scheme_affiliation_counts": dict(sorted(affiliation.items())),
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "mcts_root_dynamic_fields": [
                "context_id", "sequence", "mutation_history", "remaining_budget",
            ],
            "rotamer_provider_readiness": "DEFERRED",
            "monomer_prescreen_status": "PENDING",
            "dry_run_mcts_roots_ready": True,
            "production_mcts_eligible": False,
            "rl_tensorization_ready": True,
            "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "collection_fingerprint": document["collection_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (GeneralizedSeedError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
