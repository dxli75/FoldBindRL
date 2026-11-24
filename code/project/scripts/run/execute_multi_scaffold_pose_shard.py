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
