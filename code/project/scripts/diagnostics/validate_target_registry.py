#!/usr/bin/env python3
"""Validate one target manifest/patch pair against actual structure content."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.runtime import ProjectPaths


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        validated = TargetRegistryLoader(
            ProjectPaths.from_project_root(args.project_root)
        ).load(manifest_path=args.manifest, patch_path=args.patch)
        print(json.dumps({
            "status": "PASS",
            "target_id": validated.target_id,
            "receptor_resource_id": validated.receptor.resource_id,
            "receptor_path": str(validated.receptor.path),
            "receptor_sha256": validated.receptor.sha256,
            "chain_id": validated.patch.chain_id,
            "residue_count": len(validated.patch.residues),
            "residues": [value.label() for value in validated.patch.residues],
            "native_contact_pattern_required": validated.patch.native_contact_pattern_required,
            "patch_fingerprint": validated.patch.patch_fingerprint,
            "registry_fingerprint": validated.registry_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
