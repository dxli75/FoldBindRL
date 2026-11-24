#!/usr/bin/env python3
"""Validate TargetDesignSpec and prepare deterministic registry-compatible receptor resources."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.receptor_preparation import ReceptorPreparer
from foldbindrl.input.target_design_spec import TargetDesignSpecLoader


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        result = ReceptorPreparer().prepare(spec, project_root=args.project_root, write=args.write)
        print(json.dumps({
            "status": "PASS", "target_id": result.target_id,
            "binding_site_mode": spec.binding_site.mode.value,
            "receptor_chain": result.receptor_chain,
            "source_sha256": result.source_sha256,
            "normalized_sha256": result.normalized_sha256,
            "normalized_residue_count": result.normalized_residue_count,
            "patch_residue_count": len(result.normalized_patch_residues),
            "source_patch_residues": list(result.source_patch_residues),
            "normalized_patch_residues": list(result.normalized_patch_residues),
            "spec_fingerprint": result.spec_fingerprint,
            "manifest_path": str(result.manifest_path), "patch_path": str(result.patch_path),
            "normalized_path": str(result.normalized_path), "written": result.written,
            "surface_scan_status": "DEFERRED_SEPARATE_STAGE",
            "target_rotamer_status": "REQUIRED_NOT_YET_IMPLEMENTED" if spec.target_rotamers_required else "NOT_REQUIRED",
            "hhh_index_status": "DEFERRED_NEXT_STAGE",
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
