#!/usr/bin/env python3
"""Aggregate every completed pose shard and select a diverse global refine set."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.ranking.global_pose_selection import (
    GlobalPoseRefineSelectionStore, GlobalPoseRefineSelector, PoseShardAggregator,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--maximum-per-scaffold", type=int, default=4)
    parser.add_argument("--maximum-per-scaffold-face", type=int, default=2)
    parser.add_argument("--minimum-distinct-scaffolds", type=int, default=128)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        aggregator = PoseShardAggregator()
        workplan = aggregator.load_workplan(args.workplan)
        candidates, summary = aggregator.load_shards(workplan, args.shard_root)
        selected = GlobalPoseRefineSelector().select(
            candidates, limit=workplan.refine_pose_budget,
            maximum_per_scaffold=args.maximum_per_scaffold,
            maximum_per_scaffold_face=args.maximum_per_scaffold_face,
            minimum_distinct_scaffolds=args.minimum_distinct_scaffolds,
        )
        stored = GlobalPoseRefineSelectionStore(args.project_root).write(
            workplan=workplan, summary=summary, selected=selected,
            maximum_per_scaffold=args.maximum_per_scaffold,
            maximum_per_scaffold_face=args.maximum_per_scaffold_face,
            minimum_distinct_scaffolds=args.minimum_distinct_scaffolds,
        ) if args.write else None
        scores = sorted(item.normalized_coarse_score for item in selected)
        faces = Counter(item.candidate.face_id for item in selected)
        families = Counter(item.candidate.source_family for item in selected)
        per_scaffold = Counter(item.candidate.scaffold_id for item in selected)
        print(json.dumps({
            "status": "PASS", "target_id": workplan.target_id,
            "workplan_sha256": workplan.artifact_sha256,
            "source_shard_count": len(summary.source_shard_sha256s),
            "raw_candidate_count": summary.raw_candidate_count,
            "accepted_decision_count": summary.accepted_decision_count,
            "unique_admitted_pose_count": summary.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": summary.duplicate_accepted_decision_count,
            "rejection_reason_counts": dict(summary.rejection_reason_counts),
            "refine_pose_budget": workplan.refine_pose_budget,
            "selected_pose_count": len(selected),
            "selected_scaffold_count": len(per_scaffold),
            "poses_per_selected_scaffold_minimum": min(per_scaffold.values()),
            "poses_per_selected_scaffold_maximum": max(per_scaffold.values()),
            "selected_face_counts": dict(sorted(faces.items())),
            "selected_family_counts": dict(sorted(families.items())),
            "normalized_coarse_score_minimum": min(scores),
            "normalized_coarse_score_median": scores[len(scores) // 2],
            "normalized_coarse_score_maximum": max(scores),
            "score_semantics": "GEOMETRIC_COARSE_RANK_NOT_AFFINITY",
            "pose_execution_status": "COMPLETE", "global_coarse_ranking_status": "COMPLETE",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "selection_fingerprint": stored.selection_fingerprint if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
