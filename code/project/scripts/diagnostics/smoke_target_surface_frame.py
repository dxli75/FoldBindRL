#!/usr/bin/env python3
"""Build and verify the target surface frame from a registered target manifest and patch."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        validated = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        surface = TargetSurfaceFrameBuilder().build(
            validated.loaded_structure,
            chain_id=validated.patch.chain_id,
            target_residues=validated.patch.residues,
        )
        frame = surface.frame
        roundtrip = frame.world_to_local().compose(frame.local_to_world())
        print(json.dumps({
            "status": "PASS",
            "target_id": validated.target_id,
            "chain_id": surface.chain_id,
            "residue_count": len(surface.target_residues),
            "origin": frame.origin.as_tuple(),
            "tangent_x": frame.x_axis.as_tuple(),
            "bitangent_y": frame.y_axis.as_tuple(),
            "outward_normal_z": frame.z_axis.as_tuple(),
            "patch_rms_radius": surface.patch_rms_radius,
            "patch_max_radius": surface.patch_max_radius,
            "orthogonality_max_abs_dot": max(
                abs(frame.x_axis.dot(frame.y_axis)),
                abs(frame.x_axis.dot(frame.z_axis)),
                abs(frame.y_axis.dot(frame.z_axis)),
            ),
            "roundtrip_pose_id": roundtrip.pose_id(),
            "receptor_sha256": surface.receptor_sha256,
            "registry_fingerprint": validated.registry_fingerprint,
            "frame_fingerprint": surface.frame_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
