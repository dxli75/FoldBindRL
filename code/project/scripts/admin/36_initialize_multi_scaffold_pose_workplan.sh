#!/usr/bin/env bash
# FoldBindRL_next Stage 9E: deterministic budget-aware multi-scaffold pose work plan.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/36_initialize_multi_scaffold_pose_workplan.log"
    local payload="${log_root}/payload.36.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/scaffold_library/target_conditioned_query.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_design_spec_strict_contract.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/rigid_body_sampler.py" ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=261\nREASON=STAGE_9B_9D_OR_6A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 261
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.input.target_design_spec import TargetDesignSpecLoader; from foldbindrl.pose.rigid_body_sampler import PoseGridConfig' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=262\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 262
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/orchestration" "$payload/scripts/data" \
        "$payload/tests/unit/orchestration" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9E_STATUS=FAIL\nRC=263\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 263
    }

    cat >"$payload/src/foldbindrl/orchestration/multi_scaffold_pose_workplan.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/build_multi_scaffold_pose_workplan.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/orchestration/test_multi_scaffold_pose_workplan.py" <<'PY'
from foldbindrl.orchestration.multi_scaffold_pose_workplan import (
    LoadedTargetQuery, MultiScaffoldPoseWorkPlanner, WorkPlanScaffold,
)


def _query(count: int = 5) -> LoadedTargetQuery:
    scaffolds = tuple(WorkPlanScaffold(
        index + 1, f"s{index}", "HHH_bc", f"HHH_bc/s{index}.pdb", f"{index:064x}",
        "A", 55, 1.0 - index * 0.01, f"topology-{index}",
    ) for index in range(count))
    return LoadedTargetQuery("a" * 64, "target", "b" * 64, "c" * 64, "d" * 64, scaffolds)


def test_budget_is_never_exceeded_and_every_scaffold_is_scheduled_fairly() -> None:
    plan = MultiScaffoldPoseWorkPlanner().build(
        _query(), spec_target_id="target", spec_fingerprint="b" * 64,
        separation_minimum=6.0, separation_maximum=12.0,
        coarse_pose_budget=1620, refine_pose_budget=10,
        poses_per_task=108, shard_count=4,
    )
    assert len(plan.tasks) == 15
    assert len(plan.tasks) * plan.poses_per_task <= plan.coarse_pose_budget
    counts = {scaffold: sum(task.scaffold_id == scaffold for task in plan.tasks)
              for scaffold in {task.scaffold_id for task in plan.tasks}}
    assert set(counts.values()) == {3}
    assert {task.face_id for task in plan.tasks} == {"HHH_FACE_1", "HHH_FACE_2", "HHH_FACE_3"}


def test_partial_round_favors_higher_rank_only_after_full_fair_rounds() -> None:
    plan = MultiScaffoldPoseWorkPlanner().build(
        _query(), spec_target_id="target", spec_fingerprint="b" * 64,
        separation_minimum=6.0, separation_maximum=12.0,
        coarse_pose_budget=1728, refine_pose_budget=10,
        poses_per_task=108, shard_count=4,
    )
    counts = {index: sum(task.scaffold_rank == index for task in plan.tasks) for index in range(1, 6)}
    assert counts == {1: 4, 2: 3, 3: 3, 4: 3, 5: 3}
PY

    cat >"$payload/docs/architecture/multi_scaffold_pose_workplan.md" <<'MD'
# Multi-Scaffold Pose Work Plan

Stage 9E converts a 512-scaffold target query into a bounded, deterministic execution plan. A full expansion would exceed
the configured coarse-pose budget, so work is allocated in fair rounds:

```text
target-conditioned scaffolds ranked by coarse fit
                       |
separation shells ordered nearest the configured midpoint
                       |
each shell: HHH_FACE_1 -> HHH_FACE_2 -> HHH_FACE_3
                       |
each face level visits all scaffolds before the next level
                       |
global coarse-pose budget cutoff + deterministic shards
```

One task represents one scaffold, one HHH face, and one interface-separation shell. It expands to the existing default
108-pose local grid during execution. With a 200,000-pose budget, 1,851 tasks plan 199,908 poses and leave 92 unused slots.
Every one of 512 scaffolds receives three central-shell face tasks before higher-ranked scaffolds receive a fourth task.

This stage schedules work only. Backbone clash admission, anchor matching, opportunity maps, rotamer feasibility, and MCTS
remain pending. Shards are balanced for later parallel or resumable execution without changing task identity.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=264\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 264
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=265\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 265
    fi
    chmod 750 "$project/scripts/data/build_multi_scaffold_pose_workplan.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9E_STATUS=FAIL\nRC=266\nTEST_RC=%s\nREASON=POSE_WORKPLAN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 266
    fi
    printf 'STAGE_9E_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nTARGET_QUERY_READER_READY=true\nGLOBAL_POSE_BUDGET_READY=true\nFAIR_SCAFFOLD_FACE_SCHEDULING_READY=true\nDETERMINISTIC_SHARDING_READY=true\nPOSE_EXECUTION_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
