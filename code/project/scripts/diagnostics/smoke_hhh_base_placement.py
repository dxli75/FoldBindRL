#!/usr/bin/env python3
"""Build three HHH face placements against a registered target and sample the frame-aware grid."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


def _ca_points(loaded, chain_id: str) -> tuple[Vector3, ...]:
    return tuple(
        Vector3(*(float(value) for value in residue["CA"].coord))
        for residue in loaded.first_model[chain_id]
        if "CA" in residue
    )


def _maximum_adjacent_error(points: tuple[Vector3, ...], transform) -> float:
    placed = tuple(transform.apply_position(point) for point in points)
    return max(
        abs(left.distance_to(right) - moved_left.distance_to(moved_right))
        for left, right, moved_left, moved_right in zip(
            points[:-1], points[1:], placed[:-1], placed[1:], strict=True
        )
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--interface-separation", type=float, default=8.0)
    args = parser.parse_args(argv)
    try:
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
        placements = BasePlacementBuilder(BasePlacementConfig(
            interface_separation=args.interface_separation
        )).build_all(faces, target_surface)
        sampler = FrameAwarePoseSampler()
        grids = tuple(sampler.sample(placement) for placement in placements)
        points = _ca_points(scaffold, args.chain)
        origin_errors = tuple(
            placement.transform.apply_position(placement.source_frame.origin).distance_to(
                placement.destination_frame.origin
            )
            for placement in placements
        )
        normal_dots = tuple(
            placement.transform.apply_direction(placement.source_frame.z_axis).dot(
                target_surface.frame.z_axis
            )
            for placement in placements
        )
        invariant_errors = tuple(
            _maximum_adjacent_error(points, placement.transform) for placement in placements
        )
        print(json.dumps({
            "status": "PASS",
            "target_id": target_resource.target_id,
            "scaffold": str(scaffold.source_path),
            "chain": args.chain,
            "topology_class": topology.topology_class,
            "helix_intervals": [[item.start, item.end] for item in topology.helix_segments],
            "face_count": len(faces),
            "face_ids": [face.face_id for face in faces],
            "face_frame_fingerprints": [face.frame_fingerprint for face in faces],
            "base_placement_count": len(placements),
            "base_pose_ids": [item.transform.pose_id() for item in placements],
            "placement_fingerprints": [item.placement_fingerprint for item in placements],
            "interface_separation": args.interface_separation,
            "pose_count_per_face": [len(grid) for grid in grids],
            "total_pose_count": sum(len(grid) for grid in grids),
            "maximum_face_origin_alignment_error": max(origin_errors),
            "scaffold_outward_to_target_outward_dot": list(normal_dots),
            "maximum_adjacent_distance_error": max(invariant_errors),
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "scaffold_sha256": annotation.structure_sha256,
            "dssp_annotation_sha256": annotation.annotation_sha256,
            "topology_fingerprint": topology.fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
