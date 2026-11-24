#!/usr/bin/env python3
"""Build a deep BBDep coverage workplan from sentinel-selected scaffold-pose contexts."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.rotamer_library.deep_workplan import (
    DeepRotamerWorkplanBuilder, DeepRotamerWorkplanConfig,
    DeepRotamerWorkplanError, load_sentinel_aggregate,
)
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanReader, RotamerScreenWorkplanStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--aggregate", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--position-limit-per-context", default=0, type=int)
    parser.add_argument("--amino-acid-limit-per-position", default=10, type=int)
    parser.add_argument("--candidate-limit-per-amino-acid", default=16, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    parser.add_argument("--shard-count", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        aggregate_path, aggregate = load_sentinel_aggregate(args.aggregate)
        context_path, contexts = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        config = DeepRotamerWorkplanConfig(
            args.position_limit_per_context, args.amino_acid_limit_per_position,
            args.candidate_limit_per_amino_acid, args.cumulative_probability,
            args.shard_count,
        )
        document = DeepRotamerWorkplanBuilder(config).build(
            aggregate=aggregate, contexts=contexts,
            aggregate_sha256=aggregate_path.stem,
            context_artifact_sha256=context_path.stem,
        )
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerScreenWorkplanStore(args.project_root).write(document)
            loaded_path, loaded = RotamerScreenWorkplanReader().load(stored_path)
            if loaded_path != stored_path or loaded != document:
                raise DeepRotamerWorkplanError("stored deep workplan failed semantic roundtrip")
        task_counts = [
            sum(int(task["shard_id"]) == shard for task in document["tasks"])
            for shard in range(config.shard_count)
        ]
        loads = document["shard_candidate_screen_loads"]
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "source_aggregate_sha256": document["source_aggregate_sha256"],
            "source_selected_context_count": document["source_selected_context_count"],
            "scheduled_context_count": document["scheduled_context_count"],
            "scheduled_scaffold_count": document["scheduled_scaffold_count"],
            "task_count": document["task_count"],
            "maximum_candidate_screen_count": document["maximum_candidate_screen_count"],
            "shard_count": config.shard_count,
            "tasks_per_shard_minimum": min(task_counts),
            "tasks_per_shard_maximum": max(task_counts),
            "candidate_screens_per_shard_minimum": min(loads),
            "candidate_screens_per_shard_maximum": max(loads),
            "candidate_screens_per_shard_median": statistics.median(loads),
            "screen_phase": document["screen_phase"],
            "execution_status": document["execution_status"],
            "threshold_policy": document["threshold_policy"],
            "directional_interaction_geometry_status": document["directional_interaction_geometry_status"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": bool(args.write), "written": args.write,
        }, sort_keys=True)); return 0
    except (DeepRotamerWorkplanError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
