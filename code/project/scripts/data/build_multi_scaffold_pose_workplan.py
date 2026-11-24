#!/usr/bin/env python3
"""Build a global-budget, sharded work plan from one target-conditioned HHH artifact."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.input.target_design_spec import TargetDesignSpecLoader
from foldbindrl.orchestration.multi_scaffold_pose_workplan import (
    MultiScaffoldPoseWorkPlanner, PoseWorkPlanStore, TargetQueryArtifactReader,
)
from foldbindrl.pose.rigid_body_sampler import PoseGridConfig


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--target-query-artifact", required=True, type=Path)
    parser.add_argument("--shard-count", type=int, default=32)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        query = TargetQueryArtifactReader().load(args.target_query_artifact)
        grid = PoseGridConfig()
        poses_per_task = (
            len(grid.normal_offsets) * len(grid.tilt_x_degrees)
            * len(grid.tilt_y_degrees) * len(grid.axial_rotations_degrees)
        )
        plan = MultiScaffoldPoseWorkPlanner().build(
            query, spec_target_id=spec.target_id, spec_fingerprint=spec.spec_fingerprint,
            separation_minimum=spec.pose_search.separation_minimum,
            separation_maximum=spec.pose_search.separation_maximum,
            coarse_pose_budget=spec.pose_search.coarse_pose_limit,
            refine_pose_budget=spec.pose_search.refine_pose_limit,
            poses_per_task=poses_per_task, shard_count=args.shard_count,
        )
        stored = PoseWorkPlanStore(args.project_root).write(plan) if args.write else None
        per_scaffold = Counter(task.scaffold_id for task in plan.tasks)
        per_shard = Counter(task.shard_id for task in plan.tasks)
        print(json.dumps({
            "status": "PASS", "target_id": plan.target_id,
            "spec_fingerprint": plan.spec_fingerprint,
            "target_query_sha256": plan.target_query_sha256,
            "target_frame_fingerprint": plan.target_frame_fingerprint,
            "source_scaffold_count": len(query.scaffolds),
            "scheduled_scaffold_count": len(per_scaffold),
            "coarse_pose_budget": plan.coarse_pose_budget,
            "planned_pose_count": len(plan.tasks) * plan.poses_per_task,
            "unused_coarse_pose_budget": plan.coarse_pose_budget - len(plan.tasks) * plan.poses_per_task,
            "refine_pose_budget": plan.refine_pose_budget,
            "poses_per_task": plan.poses_per_task,
            "task_count": len(plan.tasks),
            "tasks_per_scaffold_minimum": min(per_scaffold.values()),
            "tasks_per_scaffold_median": sorted(per_scaffold.values())[len(per_scaffold) // 2],
            "tasks_per_scaffold_maximum": max(per_scaffold.values()),
            "separation_shell_priority": list(plan.separation_shells),
            "face_ids": list(plan.face_ids), "shard_count": plan.shard_count,
            "tasks_per_shard_minimum": min(per_shard.values()),
            "tasks_per_shard_maximum": max(per_shard.values()),
            "plan_fingerprint": plan.plan_fingerprint,
            "execution_status": "PENDING", "pose_admission_status": "PENDING",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False,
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
