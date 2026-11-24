#!/usr/bin/env python3
"""Verify rigid-body distance invariance on one real scaffold and a deterministic pose grid."""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose import RigidBodyGridSampler, RigidTransform


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    args = parser.parse_args(argv)
    try:
        loaded = StructureLoader().load(args.structure)
        if args.chain not in loaded.chain_ids:
            raise ValueError(f"chain {args.chain!r} not found: {loaded.chain_ids}")
        chain = loaded.first_model[args.chain]
        ca_positions = tuple(
            Vector3(*(float(value) for value in residue["CA"].coord))
            for residue in chain
            if "CA" in residue
        )
        if len(ca_positions) < 2:
            raise ValueError("at least two CA atoms are required")
        poses = RigidBodyGridSampler().sample(RigidTransform.identity())
        selected = poses[0]
        transformed = tuple(selected.transform.apply_position(value) for value in ca_positions)
        maximum_error = 0.0
        for index in range(len(ca_positions) - 1):
            before = ca_positions[index].distance_to(ca_positions[index + 1])
            after = transformed[index].distance_to(transformed[index + 1])
            maximum_error = max(maximum_error, abs(before - after))
        recovered = tuple(selected.transform.inverse().apply_position(value) for value in transformed)
        recovery_error = max(
            original.distance_to(value) for original, value in zip(ca_positions, recovered, strict=True)
        )
        print(json.dumps({
            "status": "PASS",
            "structure": str(loaded.source_path),
            "chain": args.chain,
            "ca_count": len(ca_positions),
            "pose_count": len(poses),
            "selected_pose_id": selected.pose_id,
            "maximum_adjacent_distance_error": maximum_error,
            "maximum_inverse_recovery_error": recovery_error,
            "rigid_invariant_pass": maximum_error < 1e-9 and recovery_error < 1e-9,
        }, sort_keys=True))
        return 0 if maximum_error < 1e-9 and recovery_error < 1e-9 else 2
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
