"""Strict work-plan reader and content-addressed result writer for pose-execution shards."""

from __future__ import annotations

import hashlib
import json
import os
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


class ShardedPoseExecutionError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class ShardTask:
    task_id: str
    shard_id: int
    scaffold_rank: int
    scaffold_id: str
    source_family: str
    relative_path: str
    structure_sha256: str
    chain_id: str
    length: int
    target_fit_score: float
    topology_fingerprint: str
    face_id: str
    interface_separation: float
    expected_pose_count: int


@dataclass(frozen=True, slots=True)
class LoadedPoseWorkShard:
    workplan_sha256: str
    plan_fingerprint: str
    target_id: str
    spec_fingerprint: str
    target_frame_fingerprint: str
    shard_id: int
    shard_count: int
    poses_per_task: int
    tasks: tuple[ShardTask, ...]


@dataclass(frozen=True, slots=True)
class AcceptedPose:
    pose_id: str
    scaffold_id: str
    structure_sha256: str
    chain_id: str
    face_id: str
    interface_separation: float
    task_id: str
    rotation: tuple[tuple[float, float, float], ...]
    translation: tuple[float, float, float]
    minimum_distance: float
    contacting_scaffold_atom_count: int
    normal_angle_degrees: float
    face_center_separation: float
    decision_fingerprint: str


@dataclass(frozen=True, slots=True)
class StoredShardResult:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


def _canonical(value: Mapping[str, Any]) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


class PoseWorkPlanShardReader:
    def load(self, source: str | Path, *, shard_id: int) -> LoadedPoseWorkShard:
        path = Path(source).resolve()
        if not path.is_file() or path.stem != _sha256(path):
            raise ShardedPoseExecutionError("work plan is absent or not SHA256 named")
        try:
            document = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise ShardedPoseExecutionError(f"cannot read work plan: {error}") from error
        if document.get("contract") != "multi-scaffold-pose-workplan-v1":
            raise ShardedPoseExecutionError("unsupported pose-workplan contract")
        shard_count = int(document.get("shard_count", 0))
        if not 0 <= shard_id < shard_count:
            raise ShardedPoseExecutionError(f"shard_id must be in [0,{shard_count})")
        raw_tasks = document.get("tasks")
        if not isinstance(raw_tasks, list) or len(raw_tasks) != int(document.get("task_count", -1)):
            raise ShardedPoseExecutionError("pose-workplan task count mismatch")
        tasks = tuple(ShardTask(
            task_id=str(item["task_id"]), shard_id=int(item["shard_id"]),
            scaffold_rank=int(item["scaffold_rank"]), scaffold_id=str(item["scaffold_id"]),
            source_family=str(item["source_family"]), relative_path=str(item["relative_path"]),
            structure_sha256=str(item["structure_sha256"]), chain_id=str(item["chain_id"]),
            length=int(item["length"]), target_fit_score=float(item["target_fit_score"]),
            topology_fingerprint=str(item["topology_fingerprint"]), face_id=str(item["face_id"]),
            interface_separation=float(item["interface_separation"]),
            expected_pose_count=int(item["expected_pose_count"]),
        ) for item in raw_tasks if int(item["shard_id"]) == shard_id)
        if not tasks or len({item.task_id for item in tasks}) != len(tasks):
            raise ShardedPoseExecutionError("selected shard is empty or contains duplicate task IDs")
        expected = int(document["poses_per_task"])
        if any(task.shard_id != shard_id or task.expected_pose_count != expected for task in tasks):
            raise ShardedPoseExecutionError("shard task metadata differs from work-plan contract")
        return LoadedPoseWorkShard(
            path.stem, str(document["plan_fingerprint"]), str(document["target_id"]),
            str(document["spec_fingerprint"]), str(document["target_frame_fingerprint"]),
            shard_id, shard_count, expected, tasks,
        )


def canonical_transform(transform) -> tuple[tuple[tuple[float, float, float], ...], tuple[float, float, float]]:
    rotation = tuple(tuple(round(float(value), 12) for value in row) for row in transform.rotation.rows)
    translation = tuple(round(float(value), 12) for value in transform.translation.as_tuple())
    return rotation, translation


class PoseShardResultStore:
    def __init__(self, project_root: str | Path) -> None:
        self.project_root = Path(project_root).resolve()

    def write(self, *, shard: LoadedPoseWorkShard, receptor_sha256: str,
              registry_fingerprint: str, target_frame_fingerprint: str,
              raw_candidate_count: int, accepted_decision_count: int,
              rejection_reason_counts: Mapping[str, int], accepted: Sequence[AcceptedPose],
              per_scaffold: Mapping[str, Mapping[str, int]]) -> StoredShardResult:
        if target_frame_fingerprint != shard.target_frame_fingerprint:
            raise ShardedPoseExecutionError("executed target frame differs from work plan")
        # A pose identifier is transform-derived; ownership is still scaffold-specific.
        # The shard contract therefore deduplicates by the composite identity used by
        # the executor instead of incorrectly treating equal IDs across scaffolds as one.
        unique = {(item.scaffold_id, item.pose_id) for item in accepted}
        if len(unique) != len(accepted):
            raise ShardedPoseExecutionError("accepted shard result contains duplicate pose IDs")
        document = {
            "contract": "multi-scaffold-pose-execution-shard-v1",
            "workplan_sha256": shard.workplan_sha256,
            "plan_fingerprint": shard.plan_fingerprint, "target_id": shard.target_id,
            "spec_fingerprint": shard.spec_fingerprint, "receptor_sha256": receptor_sha256,
            "registry_fingerprint": registry_fingerprint,
            "target_frame_fingerprint": target_frame_fingerprint,
            "shard_id": shard.shard_id, "shard_count": shard.shard_count,
            "task_count": len(shard.tasks), "poses_per_task": shard.poses_per_task,
            "raw_candidate_count": raw_candidate_count,
            "accepted_decision_count": accepted_decision_count,
            "unique_accepted_pose_count": len(accepted),
            "duplicate_accepted_decision_count": accepted_decision_count - len(accepted),
            "rejection_reason_counts": dict(sorted(rejection_reason_counts.items())),
            "per_scaffold": {key: dict(value) for key, value in sorted(per_scaffold.items())},
            "execution_status": "PASS", "pose_admission_status": "COMPLETE",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False,
            "accepted_poses": [{
                field: getattr(item, field) for field in item.__dataclass_fields__
            } for item in sorted(accepted, key=lambda value: (value.scaffold_id, value.pose_id))],
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        root = self.project_root / "cache" / "pose_execution_shards" / shard.workplan_sha256
        root.mkdir(parents=True, exist_ok=True)
        output = root / f"shard_{shard.shard_id:03d}_{digest}.json"
        existing = tuple(root.glob(f"shard_{shard.shard_id:03d}_*.json"))
        if existing and output not in existing:
            raise ShardedPoseExecutionError("different result already exists for this work-plan shard")
        if output.exists() and output.read_bytes() != payload:
            raise ShardedPoseExecutionError("content-addressed shard-result collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = hashlib.sha256(output.read_bytes()).hexdigest() == digest
        if not verified:
            raise ShardedPoseExecutionError("pose-execution shard roundtrip failed")
        return StoredShardResult(digest, output, True)
