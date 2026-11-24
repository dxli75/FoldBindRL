#!/usr/bin/env python3
"""Scan separation shells and run hard geometry admission on real HHH/target poses."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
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
        scaffold_backbone = extract_atom_positions(
            scaffold, chain_id=args.chain, atom_names=frozenset({"N", "CA", "C", "O"})
        )
        receptor_heavy = extract_atom_positions(
            target_resource.loaded_structure, chain_id=target_resource.patch.chain_id
        )
        gate = PoseAdmissionGate(SpatialAtomIndex(receptor_heavy, cell_size=8.0))
        sampler = FrameAwarePoseSampler()
        rejection_counts: Counter[str] = Counter()
        per_shell: dict[str, dict[str, object]] = {}
        per_face: dict[str, dict[str, int]] = {
            face.face_id: {"candidate_count": 0, "accepted_count": 0} for face in faces
        }
        accepted_ids: list[str] = []
        decision_fingerprints: list[str] = []
        candidate_count = 0
        minimum_observed_distance = float("inf")
        maximum_observed_distance = 0.0
        for separation in separations:
            placements = BasePlacementBuilder(BasePlacementConfig(
                interface_separation=separation
            )).build_all(faces, target_surface)
            shell_candidates = 0
            shell_accepted = 0
            for face, placement in zip(faces, placements, strict=True):
                for pose in sampler.sample(placement):
                    decision = gate.evaluate(
                        pose_id=pose.pose_id,
                        transform=pose.transform,
                        scaffold_backbone_positions=scaffold_backbone,
                        scaffold_face_origin=face.frame.origin,
                        scaffold_face_outward=face.frame.z_axis,
                        target_frame=target_surface.frame,
                    )
                    candidate_count += 1
                    shell_candidates += 1
                    per_face[face.face_id]["candidate_count"] += 1
                    decision_fingerprints.append(decision.decision_fingerprint)
                    minimum_observed_distance = min(
                        minimum_observed_distance, decision.clash_metrics.minimum_distance
                    )
                    maximum_observed_distance = max(
                        maximum_observed_distance, decision.clash_metrics.minimum_distance
                    )
                    if decision.accepted:
                        shell_accepted += 1
                        per_face[face.face_id]["accepted_count"] += 1
                        accepted_ids.append(pose.pose_id)
                    else:
                        rejection_counts.update(decision.rejection_reasons)
            per_shell[f"{separation:.1f}"] = {
                "candidate_count": shell_candidates,
                "accepted_count": shell_accepted,
                "rejected_count": shell_candidates - shell_accepted,
            }
        if not accepted_ids:
            raise ValueError("separation scan produced no admitted poses")
        if not rejection_counts["HARD_BACKBONE_CLASH"]:
            raise ValueError("smoke scan did not exercise the hard-clash rejection path")
        inventory = hashlib.sha256("\n".join(sorted(decision_fingerprints)).encode("ascii")).hexdigest()
        print(json.dumps({
            "status": "PASS",
            "target_id": target_resource.target_id,
            "scaffold": str(scaffold.source_path),
            "chain": args.chain,
            "separation_shells": list(separations),
            "face_count": len(faces),
            "pose_count_per_face_per_shell": 108,
            "candidate_count": candidate_count,
            "accepted_count": len(accepted_ids),
            "rejected_count": candidate_count - len(accepted_ids),
            "acceptance_fraction": len(accepted_ids) / candidate_count,
            "per_shell": per_shell,
            "per_face": per_face,
            "rejection_reason_counts": dict(sorted(rejection_counts.items())),
            "minimum_observed_backbone_heavy_distance": minimum_observed_distance,
            "maximum_observed_backbone_heavy_distance": maximum_observed_distance,
            "first_admitted_pose_ids": sorted(accepted_ids)[:12],
            "decision_inventory_sha256": inventory,
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "topology_fingerprint": topology.fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
