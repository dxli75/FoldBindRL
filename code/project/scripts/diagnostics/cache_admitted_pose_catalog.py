#!/usr/bin/env python3
"""Rebuild real admitted poses, deduplicate them, and optionally cache the canonical catalog."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.admission_catalog import (
    AdmissionCatalogStore, AdmittedPoseCatalogBuilder, AdmittedPoseObservation, PoseOrigin,
)
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.pose_admission import PoseAdmissionGate
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.spatial_clash import SpatialAtomIndex, extract_atom_positions
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


DEFAULT_SEPARATIONS = (8.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 22.0)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--separation", action="append", type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        separations = tuple(sorted(set(args.separation or DEFAULT_SEPARATIONS)))
        paths = ProjectPaths.from_project_root(args.project_root)
        target_resource = TargetRegistryLoader(paths).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        target_surface = TargetSurfaceFrameBuilder().build(
            target_resource.loaded_structure,
            chain_id=target_resource.patch.chain_id,
            target_residues=target_resource.patch.residues,
        )
        annotation = DsspRunner(args.mkdssp).annotate(args.scaffold)
        topology = HHHAdapter().parse(
            annotation.sequence_for_chain(args.chain),
            annotation.secondary_structure_for_chain(args.chain),
        )
        scaffold = StructureLoader().load(args.scaffold)
        faces = HHHScaffoldReferenceFrameBuilder().build(
            scaffold, chain_id=args.chain, annotation=annotation, topology=topology
        )
        backbone = extract_atom_positions(
            scaffold, chain_id=args.chain, atom_names=frozenset({"N", "CA", "C", "O"})
        )
        receptor = extract_atom_positions(
            target_resource.loaded_structure, chain_id=target_resource.patch.chain_id
        )
        gate = PoseAdmissionGate(SpatialAtomIndex(receptor, cell_size=8.0))
        sampler = FrameAwarePoseSampler()
        observations: list[AdmittedPoseObservation] = []
        raw_count = 0
        for separation in separations:
            placements = BasePlacementBuilder(BasePlacementConfig(
                interface_separation=separation
            )).build_all(faces, target_surface)
            for face, placement in zip(faces, placements, strict=True):
                for pose in sampler.sample(placement):
                    raw_count += 1
                    decision = gate.evaluate(
                        pose_id=pose.pose_id,
                        transform=pose.transform,
                        scaffold_backbone_positions=backbone,
                        scaffold_face_origin=face.frame.origin,
                        scaffold_face_outward=face.frame.z_axis,
                        target_frame=target_surface.frame,
                    )
                    if decision.accepted:
                        observations.append(AdmittedPoseObservation(
                            pose_id=pose.pose_id,
                            transform=pose.transform,
                            origin=PoseOrigin(
                                face.face_id, separation, pose.normal_offset,
                                pose.tilt_x_degrees, pose.tilt_y_degrees,
                                pose.axial_rotation_degrees,
                            ),
                            scaffold_frame_fingerprint=face.frame_fingerprint,
                            decision_fingerprint=decision.decision_fingerprint,
                            minimum_distance=decision.clash_metrics.minimum_distance,
                            contacting_scaffold_atom_count=(
                                decision.clash_metrics.contacting_scaffold_atom_count
                            ),
                        ))
        catalog = AdmittedPoseCatalogBuilder().build(
            tuple(observations),
            target_id=target_resource.target_id,
            scaffold_sha256=annotation.structure_sha256,
            target_frame_fingerprint=target_surface.frame_fingerprint,
            topology_fingerprint=topology.fingerprint,
            separation_shells=separations,
            raw_candidate_count=raw_count,
        )
        stored = AdmissionCatalogStore(args.project_root).write(catalog) if args.write else None
        origin_counts = [len(record.origins) for record in catalog.records]
        print(json.dumps({
            "status": "PASS",
            "target_id": catalog.target_id,
            "raw_candidate_count": catalog.raw_candidate_count,
            "accepted_decision_count": catalog.accepted_decision_count,
            "unique_admitted_pose_count": catalog.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": catalog.duplicate_accepted_decision_count,
            "deduplication_fraction": (
                catalog.duplicate_accepted_decision_count / catalog.accepted_decision_count
            ),
            "maximum_origin_count_per_pose": max(origin_counts),
            "multi_origin_pose_count": sum(value > 1 for value in origin_counts),
            "catalog_fingerprint": catalog.catalog_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else False,
            "separation_shells": list(catalog.separation_shells),
            "scaffold_sha256": catalog.scaffold_sha256,
            "target_frame_fingerprint": catalog.target_frame_fingerprint,
            "topology_fingerprint": catalog.topology_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
