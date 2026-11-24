#!/usr/bin/env python3
"""Build content-addressed packing-aware policy/value features."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.model.packing_policy_features import (
    PackingPolicyFeatureCollectionBuilder,
    PackingPolicyFeatureError,
    PackingPolicyFeatureStore,
    load_inputs,
)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-seed-root-artifact", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    try:
        context_path, contexts, root_path, roots = load_inputs(
            args.verified_context_artifact, args.packing_seed_root_artifact,
        )
        document = PackingPolicyFeatureCollectionBuilder().build(
            verified_contexts=contexts,
            verified_context_sha256=context_path.stem,
            seed_roots=roots,
            seed_root_sha256=root_path.stem,
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha = PackingPolicyFeatureStore(args.project_root).write(document)
            roundtrip = cache_path.is_file() and cache_path.stem == artifact_sha
        action_counts = [
            int(value["packing_supported_action_count"]) for value in document["records"]
        ]
        compatible_counts = [
            len(value["terminal_compatible_packing_fingerprints"])
            for value in document["records"]
        ]
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "target_id": document["target_id"],
            "root_count": document["root_count"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "packing_action_feature_shape": document["feature_schema"][
                "packing_action_feature_shape"
            ],
            "packing_state_feature_shape": document["feature_schema"][
                "packing_state_feature_shape"
            ],
            "packing_supported_action_count_minimum": min(action_counts),
            "packing_supported_action_count_median": statistics.median(action_counts),
            "packing_supported_action_count_maximum": max(action_counts),
            "terminal_compatible_packing_count_minimum": min(compatible_counts),
            "terminal_compatible_packing_count_median": statistics.median(compatible_counts),
            "terminal_compatible_packing_count_maximum": max(compatible_counts),
            "terminal_ready_root_count": document["terminal_ready_root_count"],
            "policy_value_packing_feature_status": document[
                "policy_value_packing_feature_status"
            ],
            "packing_feature_network_fusion_status": document[
                "packing_feature_network_fusion_status"
            ],
            "production_terminal_evaluator_status": document[
                "production_terminal_evaluator_status"
            ],
            "production_mcts_eligible": document["production_mcts_eligible"],
            "production_rl_training_eligible": document[
                "production_rl_training_eligible"
            ],
            "roundtrip_verified": roundtrip,
            "collection_fingerprint": document["collection_fingerprint"],
            "written": bool(args.write),
        }, sort_keys=True))
        return 0
    except (PackingPolicyFeatureError, KeyError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
