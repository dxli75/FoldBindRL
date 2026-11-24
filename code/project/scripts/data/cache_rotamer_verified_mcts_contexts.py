#!/usr/bin/env python3
"""Create immutable rotamer-verified MCTS contexts from simultaneous packings."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.context.rotamer_verified import (
    RotamerVerifiedContextBuilder,
    RotamerVerifiedContextError,
    RotamerVerifiedContextStore,
    SOURCE_CONTEXT_CONTRACT,
    load_packing_artifact,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--packing-artifact", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, contexts = load_content_addressed(
            args.context_artifact, SOURCE_CONTEXT_CONTRACT
        )
        packing_path, packing = load_packing_artifact(args.packing_artifact)
        document = RotamerVerifiedContextBuilder().build(
            source_contexts=contexts,
            source_context_sha256=context_path.stem,
            packing=packing,
            packing_sha256=packing_path.stem,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = RotamerVerifiedContextStore(args.project_root).write(
                document
            )
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise RotamerVerifiedContextError("verified context failed semantic roundtrip")
        action_counts = [value["rotamer_verified_action_count"] for value in document["contexts"]]
        position_counts = [value["rotamer_verified_position_count"] for value in document["contexts"]]
        alternative_counts = [value["packing_alternative_count"] for value in document["contexts"]]
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "total_rotamer_verified_action_count": document[
                "total_rotamer_verified_action_count"
            ],
            "rotamer_verified_action_count_minimum": min(action_counts),
            "rotamer_verified_action_count_median": statistics.median(action_counts),
            "rotamer_verified_action_count_maximum": max(action_counts),
            "rotamer_verified_position_count_minimum": min(position_counts),
            "rotamer_verified_position_count_median": statistics.median(position_counts),
            "rotamer_verified_position_count_maximum": max(position_counts),
            "total_packing_alternative_count": document["total_packing_alternative_count"],
            "packing_alternative_count_minimum": min(alternative_counts),
            "packing_alternative_count_median": statistics.median(alternative_counts),
            "packing_alternative_count_maximum": max(alternative_counts),
            "rotamer_provider_readiness": document["eligibility"][
                "rotamer_provider_readiness"
            ],
            "rotamer_feasibility_status": document["eligibility"][
                "rotamer_feasibility_status"
            ],
            "mcts_static_context_ready": document["eligibility"][
                "mcts_static_context_ready"
            ],
            "mcts_seed_root_upgrade_status": document["eligibility"][
                "mcts_seed_root_upgrade_status"
            ],
            "mcts_context_upgrade_status": document["mcts_context_upgrade_status"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (RotamerVerifiedContextError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
