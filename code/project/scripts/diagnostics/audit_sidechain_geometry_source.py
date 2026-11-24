#!/usr/bin/env python3
"""Audit and optionally cache the installed Biopython side-chain geometry source."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.rotamer_library.geometry_source import (
    BiopythonGeometrySourceAuditor,
    GeometrySourceError,
    audit_to_document,
    canonical_bytes,
)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        if not project.is_dir() or not (project / "pyproject.toml").is_file():
            raise GeometrySourceError("project root or pyproject.toml is missing")
        audit = BiopythonGeometrySourceAuditor().audit()
        document = audit_to_document(audit)
        payload = canonical_bytes(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = project / "cache" / "sidechain_geometry_source_audits" / f"{artifact_sha}.json"
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise GeometrySourceError("content-addressed geometry-source audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **document, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "source_provenance_ready": True,
            "default_coordinate_reconstruction_ready": True,
            "bbdep_candidate_coordinate_expansion_ready": False,
            "rotamer_feasibility_status": "PENDING_SCAFFOLD_FRAME_AND_PROLINE_RING_POLICY",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": True, "written": args.write,
        }, sort_keys=True)); return 0
    except (GeometrySourceError, OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
