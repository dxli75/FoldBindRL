#!/usr/bin/env python3
"""Generate packing-bound seed roots for rotamer-verified MCTS contexts."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.context.rotamer_verified import VERIFIED_CONTEXT_CONTRACT
from foldbindrl.seed.packing_bound import (
    PackingBoundSeedConfig,
    PackingBoundSeedError,
    PackingBoundSeedRootBuilder,
    PackingBoundSeedRootStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--mcts-mutation-budget", default=12, type=int)
    parser.add_argument("--maximum-roots-per-context", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, contexts = load_content_addressed(
            args.verified_context_artifact, VERIFIED_CONTEXT_CONTRACT
        )
        config = PackingBoundSeedConfig(
            initial_mcts_mutation_budget=args.mcts_mutation_budget,
            maximum_roots_per_context=args.maximum_roots_per_context,
        )
        document = PackingBoundSeedRootBuilder(config).build(
            verified_contexts=contexts,
            verified_context_sha256=context_path.stem,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = PackingBoundSeedRootStore(args.project_root).write(
                document
            )
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise PackingBoundSeedError("packing-bound seeds failed semantic roundtrip")
        roots = document["roots"]
        mutations = [int(value["seed_mutation_count"]) for value in roots]
        support_counts = [int(value["compatible_packing_count"]) for value in roots]
        per_context = list(document["roots_per_context"].values())
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "root_count": document["root_count"],
            "unique_root_id_count": len({value["root_id"] for value in roots}),
            "unique_sequence_count": document["unique_sequence_count"],
            "roots_per_context_minimum": min(per_context),
            "roots_per_context_median": statistics.median(per_context),
            "roots_per_context_maximum": max(per_context),
            "seed_mutation_count_minimum": min(mutations),
            "seed_mutation_count_median": statistics.median(mutations),
            "seed_mutation_count_maximum": max(mutations),
            "compatible_packing_count_minimum": min(support_counts),
            "compatible_packing_count_median": statistics.median(support_counts),
            "compatible_packing_count_maximum": max(support_counts),
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "mcts_root_dynamic_fields": document["mcts_root_contract"]["dynamic_fields"],
            "rotamer_feasibility_status": document["rotamer_feasibility_status"],
            "mcts_seed_root_upgrade_status": document["mcts_seed_root_upgrade_status"],
            "packing_terminal_consistency_gate_ready": document[
                "packing_terminal_consistency_gate_ready"
            ],
            "policy_value_packing_feature_status": document[
                "policy_value_packing_feature_status"
            ],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "rl_experience_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (PackingBoundSeedError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
