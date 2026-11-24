#!/usr/bin/env bash
# FoldBindRL_next Stage 9F: resumable execution of one multi-scaffold pose-work shard.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/37_initialize_sharded_pose_execution.log"
    local payload="${log_root}/payload.37.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/orchestration/multi_scaffold_pose_workplan.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/pose_admission.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/scaffold_reference_frame.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=271\nREASON=STAGE_9E_6D_6C_OR_4B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 271
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose.pose_admission import PoseAdmissionGate; from foldbindrl.pose.base_placement import FrameAwarePoseSampler; from foldbindrl.topology.dssp import DsspRunner' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=272\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 272
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/orchestration" "$payload/scripts/run" \
        "$payload/tests/unit/orchestration" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9F_STATUS=FAIL\nRC=273\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 273
    }

    cat >"$payload/src/foldbindrl/orchestration/sharded_pose_execution.py" <<'PY'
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
PY

    cat >"$payload/scripts/run/execute_multi_scaffold_pose_shard.py" <<'PY'
#!/usr/bin/env python3
"""Execute one deterministic multi-scaffold pose shard through backbone admission."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_design_spec import TargetDesignSpecLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.orchestration.sharded_pose_execution import (
    AcceptedPose, PoseShardResultStore, PoseWorkPlanShardReader, canonical_transform,
)
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.pose_admission import PoseAdmissionGate
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.spatial_clash import SpatialAtomIndex, extract_atom_positions
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--shard-id", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        shard = PoseWorkPlanShardReader().load(args.workplan, shard_id=args.shard_id)
        if shard.target_id != spec.target_id or shard.spec_fingerprint != spec.spec_fingerprint:
            raise ValueError("work-plan shard differs from TargetDesignSpec")
        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        surface = TargetSurfaceFrameBuilder().build(
            target.loaded_structure, chain_id=target.patch.chain_id,
            target_residues=target.patch.residues,
        )
        if surface.frame_fingerprint != shard.target_frame_fingerprint:
            raise ValueError("target surface frame differs from work plan")
        receptor = extract_atom_positions(target.loaded_structure, chain_id=target.patch.chain_id)
        gate = PoseAdmissionGate(SpatialAtomIndex(receptor, cell_size=8.0))
        dssp, adapter, loader = DsspRunner(args.mkdssp), HHHAdapter(), StructureLoader()
        sampler = FrameAwarePoseSampler()
        scaffold_root = args.scaffold_root.resolve()
        tasks_by_scaffold = defaultdict(list)
        for task in shard.tasks:
            tasks_by_scaffold[task.scaffold_id].append(task)
        raw_count = 0
        accepted_decisions = 0
        rejection_counts: Counter[str] = Counter()
        accepted_by_pose = {}
        per_scaffold = {}
        for scaffold_id in sorted(tasks_by_scaffold):
            tasks = sorted(tasks_by_scaffold[scaffold_id], key=lambda task: task.task_id)
            representative = tasks[0]
            path = (scaffold_root / representative.relative_path).resolve()
            if not path.is_relative_to(scaffold_root) or _sha256(path) != representative.structure_sha256:
                raise ValueError(f"scaffold path/hash mismatch: {scaffold_id}")
            annotation = dssp.annotate(path)
            topology = adapter.parse(
                annotation.sequence_for_chain(representative.chain_id),
                annotation.secondary_structure_for_chain(representative.chain_id),
            )
            if topology.fingerprint != representative.topology_fingerprint:
                raise ValueError(f"topology fingerprint changed: {scaffold_id}")
            structure = loader.load(path)
            faces = HHHScaffoldReferenceFrameBuilder().build(
                structure, chain_id=representative.chain_id,
                annotation=annotation, topology=topology,
            )
            faces_by_id = {face.face_id: face for face in faces}
            backbone = extract_atom_positions(
                structure, chain_id=representative.chain_id,
                atom_names=frozenset({"N", "CA", "C", "O"}),
            )
            scaffold_raw = scaffold_accepted = 0
            for task in tasks:
                if task.structure_sha256 != representative.structure_sha256 or task.chain_id != representative.chain_id:
                    raise ValueError(f"inconsistent tasks for scaffold: {scaffold_id}")
                face = faces_by_id.get(task.face_id)
                if face is None:
                    raise ValueError(f"planned face absent after DSSP: {scaffold_id}/{task.face_id}")
                placement = BasePlacementBuilder(BasePlacementConfig(
                    interface_separation=task.interface_separation
                )).build(face, surface)
                poses = sampler.sample(placement)
                if len(poses) != task.expected_pose_count:
                    raise ValueError(f"pose-grid count changed for task: {task.task_id}")
                for pose in poses:
                    decision = gate.evaluate(
                        pose_id=pose.pose_id, transform=pose.transform,
                        scaffold_backbone_positions=backbone,
                        scaffold_face_origin=face.frame.origin,
                        scaffold_face_outward=face.frame.z_axis,
                        target_frame=surface.frame,
                    )
                    raw_count += 1
                    scaffold_raw += 1
                    if not decision.accepted:
                        rejection_counts.update(decision.rejection_reasons)
                        continue
                    accepted_decisions += 1
                    scaffold_accepted += 1
                    rotation, translation = canonical_transform(pose.transform)
                    record = AcceptedPose(
                        pose.pose_id, scaffold_id, representative.structure_sha256,
                        representative.chain_id, task.face_id, task.interface_separation,
                        task.task_id, rotation, translation,
                        round(decision.clash_metrics.minimum_distance, 8),
                        decision.clash_metrics.contacting_scaffold_atom_count,
                        round(decision.normal_angle_degrees, 8),
                        round(decision.face_center_separation, 8),
                        decision.decision_fingerprint,
                    )
                    prior = accepted_by_pose.get((scaffold_id, pose.pose_id))
                    if prior is not None and (prior.rotation, prior.translation) != (rotation, translation):
                        raise ValueError(f"pose_id collision with unequal transform: {scaffold_id}/{pose.pose_id}")
                    accepted_by_pose.setdefault((scaffold_id, pose.pose_id), record)
            per_scaffold[scaffold_id] = {
                "task_count": len(tasks), "raw_candidate_count": scaffold_raw,
                "accepted_decision_count": scaffold_accepted,
                "unique_accepted_pose_count": sum(key[0] == scaffold_id for key in accepted_by_pose),
            }
        accepted = tuple(accepted_by_pose.values())
        stored = PoseShardResultStore(args.project_root).write(
            shard=shard, receptor_sha256=surface.receptor_sha256,
            registry_fingerprint=target.registry_fingerprint,
            target_frame_fingerprint=surface.frame_fingerprint,
            raw_candidate_count=raw_count, accepted_decision_count=accepted_decisions,
            rejection_reason_counts=rejection_counts, accepted=accepted,
            per_scaffold=per_scaffold,
        ) if args.write else None
        print(json.dumps({
            "status": "PASS", "target_id": shard.target_id,
            "workplan_sha256": shard.workplan_sha256,
            "plan_fingerprint": shard.plan_fingerprint,
            "shard_id": shard.shard_id, "shard_count": shard.shard_count,
            "task_count": len(shard.tasks), "scaffold_count": len(tasks_by_scaffold),
            "raw_candidate_count": raw_count,
            "accepted_decision_count": accepted_decisions,
            "unique_accepted_pose_count": len(accepted),
            "duplicate_accepted_decision_count": accepted_decisions - len(accepted),
            "acceptance_fraction": accepted_decisions / raw_count if raw_count else 0.0,
            "rejection_reason_counts": dict(sorted(rejection_counts.items())),
            "execution_status": "PASS", "pose_admission_status": "COMPLETE",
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

    cat >"$payload/tests/unit/orchestration/test_sharded_pose_execution.py" <<'PY'
import hashlib
import json
from pathlib import Path

from foldbindrl.orchestration.sharded_pose_execution import PoseWorkPlanShardReader


def _artifact(tmp_path: Path) -> Path:
    tasks = [{
        "task_id": f"task-{index}", "shard_id": index % 2,
        "scaffold_rank": index + 1, "scaffold_id": f"s{index}",
        "source_family": "HHH_bc", "relative_path": f"HHH_bc/s{index}.pdb",
        "structure_sha256": f"{index:064x}", "chain_id": "A", "length": 55,
        "target_fit_score": 0.9, "topology_fingerprint": f"topology-{index}",
        "face_id": "HHH_FACE_1", "interface_separation": 14.0,
        "expected_pose_count": 108,
    } for index in range(4)]
    document = {
        "contract": "multi-scaffold-pose-workplan-v1", "plan_fingerprint": "p" * 64,
        "target_id": "target", "spec_fingerprint": "s" * 64,
        "target_frame_fingerprint": "f" * 64, "shard_count": 2,
        "poses_per_task": 108, "task_count": len(tasks), "tasks": tasks,
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    path = tmp_path / f"{hashlib.sha256(payload).hexdigest()}.json"
    path.write_bytes(payload)
    return path


def test_reader_selects_exact_shard_and_preserves_pose_count_contract(tmp_path: Path) -> None:
    source = _artifact(tmp_path)
    shard = PoseWorkPlanShardReader().load(source, shard_id=1)
    assert shard.shard_id == 1 and shard.shard_count == 2
    assert [task.task_id for task in shard.tasks] == ["task-1", "task-3"]
    assert all(task.expected_pose_count == shard.poses_per_task == 108 for task in shard.tasks)
PY

    cat >"$payload/docs/architecture/sharded_pose_execution.md" <<'MD'
# Sharded Multi-Scaffold Pose Execution

Stage 9F executes exactly one deterministic work-plan shard through real HHH frame construction and the existing backbone
admission gate:

```text
one work-plan shard
       |
group tasks by scaffold -> one structure load and DSSP annotation per scaffold
       |
rebuild three HHH face frames and verify topology fingerprint
       |
base placement at task separation -> existing 108-pose local grid
       |
backbone clash + orientation + face separation + coarse contact gates
       |
deduplicate accepted rigid transforms by (scaffold_id, pose_id)
       |
content-addressed shard result
```

Each shard is independently repeatable and cannot overwrite a different result for the same work plan. The result retains
full rotation/translation transforms, geometric admission metrics, rejection counts, task provenance, and per-scaffold
summaries. Opportunity-map construction, rotamer feasibility, and MCTS remain pending.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=274\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 274
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=275\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 275
    fi
    chmod 750 "$project/scripts/run/execute_multi_scaffold_pose_shard.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9F_STATUS=FAIL\nRC=276\nTEST_RC=%s\nREASON=SHARDED_POSE_EXECUTION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 276
    fi
    printf 'STAGE_9F_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSTRICT_WORKPLAN_SHARD_READER_READY=true\nREAL_HHH_FACE_REBUILD_READY=true\nBACKBONE_POSE_ADMISSION_EXECUTOR_READY=true\nACCEPTED_POSE_DEDUPLICATION_READY=true\nCONTENT_ADDRESSED_SHARD_RESULT_READY=true\nOPPORTUNITY_MAP_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
