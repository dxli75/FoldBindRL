"""Deterministic global-budget allocation for scaffold x face x separation pose tasks."""

from __future__ import annotations

import hashlib
import json
import math
import os
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


class PoseWorkPlanError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class WorkPlanScaffold:
    rank: int
    scaffold_id: str
    source_family: str
    relative_path: str
    structure_sha256: str
    chain_id: str
    length: int
    target_fit_score: float
    topology_fingerprint: str


@dataclass(frozen=True, slots=True)
class LoadedTargetQuery:
    artifact_sha256: str
    target_id: str
    spec_fingerprint: str
    target_frame_fingerprint: str
    offline_index_sha256: str
    scaffolds: tuple[WorkPlanScaffold, ...]


@dataclass(frozen=True, slots=True)
class PoseWorkTask:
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
class PoseWorkPlan:
    target_id: str
    spec_fingerprint: str
    target_query_sha256: str
    target_frame_fingerprint: str
    offline_index_sha256: str
    coarse_pose_budget: int
    refine_pose_budget: int
    poses_per_task: int
    separation_shells: tuple[float, ...]
    face_ids: tuple[str, ...]
    shard_count: int
    tasks: tuple[PoseWorkTask, ...]
    plan_fingerprint: str


@dataclass(frozen=True, slots=True)
class StoredPoseWorkPlan:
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


class TargetQueryArtifactReader:
    def load(self, source: str | Path) -> LoadedTargetQuery:
        path = Path(source).resolve()
        if not path.is_file() or path.stem != _sha256(path):
            raise PoseWorkPlanError("target-query artifact is absent or not SHA256 named")
        try:
            document = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise PoseWorkPlanError(f"cannot read target-query artifact: {error}") from error
        if document.get("contract") != "target-conditioned-hhh-query-v1":
            raise PoseWorkPlanError("unsupported target-query artifact contract")
        selected = document.get("selected")
        if not isinstance(selected, list) or len(selected) != int(document.get("selected_count", -1)):
            raise PoseWorkPlanError("target-query selected count mismatch")
        scaffolds = tuple(WorkPlanScaffold(
            rank=index,
            scaffold_id=str(item["scaffold_id"]), source_family=str(item["source_family"]),
            relative_path=str(item["relative_path"]), structure_sha256=str(item["structure_sha256"]),
            chain_id=str(item["chain_id"]), length=int(item["length"]),
            target_fit_score=float(item["target_fit_score"]),
            topology_fingerprint=str(item["topology_fingerprint"]),
        ) for index, item in enumerate(selected, start=1))
        if len({item.scaffold_id for item in scaffolds}) != len(scaffolds):
            raise PoseWorkPlanError("target-query scaffold IDs are not unique")
        return LoadedTargetQuery(
            path.stem, str(document["target_id"]), str(document["spec_fingerprint"]),
            str(document["target_frame_fingerprint"]), str(document["offline_index_sha256"]),
            scaffolds,
        )


class MultiScaffoldPoseWorkPlanner:
    FACE_IDS = ("HHH_FACE_1", "HHH_FACE_2", "HHH_FACE_3")

    @staticmethod
    def separation_shells(minimum: float, maximum: float, step: float = 2.0) -> tuple[float, ...]:
        if not 0.0 < minimum < maximum or step <= 0.0:
            raise PoseWorkPlanError("invalid separation-shell interval")
        count = int(math.floor((maximum - minimum) / step))
        shells = tuple(round(minimum + index * step, 6) for index in range(count + 1))
        if shells[-1] < maximum - 1e-8:
            shells += (round(maximum, 6),)
        midpoint = (minimum + maximum) / 2.0
        return tuple(sorted(shells, key=lambda value: (abs(value - midpoint), value)))

    def build(self, query: LoadedTargetQuery, *, spec_target_id: str, spec_fingerprint: str,
              separation_minimum: float, separation_maximum: float,
              coarse_pose_budget: int, refine_pose_budget: int,
              poses_per_task: int, shard_count: int) -> PoseWorkPlan:
        if query.target_id != spec_target_id or query.spec_fingerprint != spec_fingerprint:
            raise PoseWorkPlanError("target-query artifact differs from TargetDesignSpec")
        if not query.scaffolds or coarse_pose_budget < poses_per_task or refine_pose_budget < 1:
            raise PoseWorkPlanError("pose budgets cannot schedule any work")
        if poses_per_task < 1 or shard_count < 1:
            raise PoseWorkPlanError("poses_per_task and shard_count must be positive")
        shells = self.separation_shells(separation_minimum, separation_maximum)
        capacity = coarse_pose_budget // poses_per_task
        unslotted = []
        # Round-robin over every scaffold for one face/shell level before advancing levels.
        for shell in shells:
            for face in self.FACE_IDS:
                for scaffold in query.scaffolds:
                    if len(unslotted) == capacity:
                        break
                    core = {
                        "contract": "multi-scaffold-pose-task-v1",
                        "target_query_sha256": query.artifact_sha256,
                        "scaffold_id": scaffold.scaffold_id, "structure_sha256": scaffold.structure_sha256,
                        "face_id": face, "interface_separation": shell,
                        "poses_per_task": poses_per_task,
                    }
                    unslotted.append((hashlib.sha256(_canonical(core)).hexdigest(), scaffold, face, shell))
                if len(unslotted) == capacity:
                    break
            if len(unslotted) == capacity:
                break
        if not unslotted:
            raise PoseWorkPlanError("pose work plan is empty")
        tasks = tuple(PoseWorkTask(
            task_id=task_id, shard_id=index % shard_count,
            scaffold_rank=scaffold.rank, scaffold_id=scaffold.scaffold_id,
            source_family=scaffold.source_family, relative_path=scaffold.relative_path,
            structure_sha256=scaffold.structure_sha256, chain_id=scaffold.chain_id,
            length=scaffold.length, target_fit_score=scaffold.target_fit_score,
            topology_fingerprint=scaffold.topology_fingerprint,
            face_id=face, interface_separation=shell, expected_pose_count=poses_per_task,
        ) for index, (task_id, scaffold, face, shell) in enumerate(unslotted))
        identity = {
            "contract": "multi-scaffold-pose-workplan-v1", "target_id": query.target_id,
            "spec_fingerprint": spec_fingerprint, "target_query_sha256": query.artifact_sha256,
            "target_frame_fingerprint": query.target_frame_fingerprint,
            "offline_index_sha256": query.offline_index_sha256,
            "coarse_pose_budget": coarse_pose_budget, "refine_pose_budget": refine_pose_budget,
            "poses_per_task": poses_per_task, "separation_shells": shells,
            "face_ids": self.FACE_IDS, "shard_count": shard_count,
            "task_ids": [task.task_id for task in tasks],
        }
        return PoseWorkPlan(
            query.target_id, spec_fingerprint, query.artifact_sha256,
            query.target_frame_fingerprint, query.offline_index_sha256,
            coarse_pose_budget, refine_pose_budget, poses_per_task, shells,
            self.FACE_IDS, shard_count, tasks,
            hashlib.sha256(_canonical(identity)).hexdigest(),
        )


class PoseWorkPlanStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "pose_workplans"

    def write(self, plan: PoseWorkPlan) -> StoredPoseWorkPlan:
        per_scaffold = Counter(task.scaffold_id for task in plan.tasks)
        per_shard = Counter(task.shard_id for task in plan.tasks)
        document = {
            "contract": "multi-scaffold-pose-workplan-v1", "target_id": plan.target_id,
            "spec_fingerprint": plan.spec_fingerprint,
            "target_query_sha256": plan.target_query_sha256,
            "target_frame_fingerprint": plan.target_frame_fingerprint,
            "offline_index_sha256": plan.offline_index_sha256,
            "coarse_pose_budget": plan.coarse_pose_budget,
            "refine_pose_budget": plan.refine_pose_budget,
            "poses_per_task": plan.poses_per_task,
            "planned_pose_count": len(plan.tasks) * plan.poses_per_task,
            "unused_coarse_pose_budget": plan.coarse_pose_budget - len(plan.tasks) * plan.poses_per_task,
            "separation_shells": list(plan.separation_shells), "face_ids": list(plan.face_ids),
            "shard_count": plan.shard_count, "task_count": len(plan.tasks),
            "scheduled_scaffold_count": len(per_scaffold),
            "tasks_per_scaffold_minimum": min(per_scaffold.values()),
            "tasks_per_scaffold_maximum": max(per_scaffold.values()),
            "tasks_per_shard": {str(key): per_shard[key] for key in range(plan.shard_count)},
            "plan_fingerprint": plan.plan_fingerprint,
            "execution_status": "PENDING", "pose_admission_status": "PENDING",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False,
            "tasks": [task.__dict__ if hasattr(task, "__dict__") else {
                field: getattr(task, field) for field in task.__dataclass_fields__
            } for task in plan.tasks],
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise PoseWorkPlanError("content-addressed work-plan collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = hashlib.sha256(output.read_bytes()).hexdigest() == digest
        if not verified:
            raise PoseWorkPlanError("pose work-plan roundtrip failed")
        return StoredPoseWorkPlan(digest, output, True)
