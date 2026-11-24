#!/usr/bin/env python3
"""Audit an explicitly supplied, provenance-complete rotamer library."""
import argparse
import json
import sys
from pathlib import Path

from foldbindrl.rotamer_library.contract import RotamerLibraryAuditStore, RotamerLibraryAuditor


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        root = args.project_root.resolve() / "resources" / "rotamer_library"
        audit = RotamerLibraryAuditor().audit(library_root=root, manifest_path=args.manifest)
        stored = RotamerLibraryAuditStore(args.project_root).write(audit) if args.write else None
        print(json.dumps({
            "status": "PASS", "library_id": audit.library_id,
            "source_name": audit.source_name, "source_version": audit.source_version,
            "backbone_conditioning": audit.backbone_conditioning,
            "rotamer_sha256": audit.rotamer_sha256, "record_count": audit.record_count,
            "amino_acid_counts": dict(audit.amino_acid_counts),
            "backbone_bin_count": audit.backbone_bin_count,
            "probability_group_count": audit.probability_group_count,
            "audit_fingerprint": audit.audit_fingerprint,
            "explicit_rotamer_data_ready": True,
            "artifact_sha256": stored[0] if stored else None,
            "cache_path": str(stored[1]) if stored else None,
        }, sort_keys=True)); return 0
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
