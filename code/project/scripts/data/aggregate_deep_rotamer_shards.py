#!/usr/bin/env python3
"""Aggregate all deep-rotamer shards and select inputs for directional geometry."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.rotamer_library.deep_aggregate import (
    DeepRotamerAggregateError,
    DeepRotamerAggregator,
    DeepRotamerAggregateStore,
)
from foldbindrl.rotamer_library.deep_workplan import load_sentinel_aggregate
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT,
    RotamerScreenWorkplanReader,
)
from foldbindrl.rotamer_library.sentinel_aggregate import load_complete_shards


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--source-sentinel-aggregate", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--output-context-limit", default=32, type=int)
    parser.add_argument("--minimum-pass-positions", default=1, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project_root = args.project_root.resolve()
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        context_path, contexts = load_content_addressed(
            args.context_artifact, CONTEXT_CONTRACT
        )
        source_path, source = load_sentinel_aggregate(args.source_sentinel_aggregate)
        if context_path.stem != workplan["context_artifact_sha256"]:
            raise DeepRotamerAggregateError(
                "deep workplan/context artifact provenance mismatch"
            )
        expected_root = (
            project_root / "cache" / "rotamer_screen_shards" / workplan_path.stem
        )
        if args.shard_root.resolve() != expected_root:
            raise DeepRotamerAggregateError(
                "shard root differs from content-addressed deep-workplan root"
            )
        shards = load_complete_shards(expected_root, workplan)
        document = DeepRotamerAggregator().aggregate(
            workplan=workplan,
            contexts=contexts,
            shards=shards,
            workplan_sha256=workplan_path.stem,
            source_aggregate=source,
            source_aggregate_sha256=source_path.stem,
            output_context_limit=args.output_context_limit,
            minimum_pass_positions=args.minimum_pass_positions,
        )
        stored_path = artifact_sha = None
        roundtrip_verified = False
        if args.write:
            stored_path, artifact_sha = DeepRotamerAggregateStore(project_root).write(
                document
            )
            roundtrip_verified = stored_path.read_bytes() == canonical(document)
            if not roundtrip_verified:
                raise DeepRotamerAggregateError(
                    "stored deep aggregate failed semantic roundtrip"
                )
        selected = document["selected"]
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "artifact_sha256": artifact_sha,
                    "cache_path": str(stored_path) if stored_path else None,
                    "target_id": document["target_id"],
                    "source_shard_count": document["source_shard_count"],
                    "source_task_count": document["source_task_count"],
                    "expected_task_count": document["expected_task_count"],
                    "maximum_candidate_screen_count": document[
                        "maximum_candidate_screen_count"
                    ],
                    "candidate_screen_count": document["candidate_screen_count"],
                    "candidate_screen_fraction_of_theoretical_maximum": document[
                        "candidate_screen_fraction_of_theoretical_maximum"
                    ],
                    "status_counts": document["status_counts"],
                    "coarse_geometry_pass_count": document[
                        "coarse_geometry_pass_count"
                    ],
                    "context_count": document["context_count"],
                    "context_with_pass_count": document["context_with_pass_count"],
                    "scaffold_with_pass_count": document["scaffold_with_pass_count"],
                    "source_family_with_pass_counts": document[
                        "source_family_with_pass_counts"
                    ],
                    "selected_context_count": document["selection"][
                        "selected_context_count"
                    ],
                    "selected_scaffold_count": document["selection"][
                        "selected_scaffold_count"
                    ],
                    "selected_source_family_counts": document["selection"][
                        "selected_source_family_counts"
                    ],
                    "ranking_semantics": document["ranking_semantics"],
                    "top_context": selected[0] if selected else None,
                    "deep_rotamer_evaluation_status": document[
                        "deep_rotamer_evaluation_status"
                    ],
                    "directional_interaction_geometry_status": document[
                        "directional_interaction_geometry_status"
                    ],
                    "simultaneous_sidechain_packing_status": document[
                        "simultaneous_sidechain_packing_status"
                    ],
                    "production_rotamer_feasibility_ready": False,
                    "production_mcts_eligible": False,
                    "production_rl_training_eligible": False,
                    "roundtrip_verified": roundtrip_verified,
                    "written": args.write,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DeepRotamerAggregateError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
