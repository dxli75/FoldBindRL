#!/usr/bin/env python3
"""Build the offline HHH index from the audited and verified Cao release."""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.scaffold_library.cao_release import validate_cao_release
from foldbindrl.scaffold_library.hhh_index import HHHIndexConfig, HHHIndexStore, HHHOfflineIndexBuilder


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        release = validate_cao_release(args.scaffold_root)
        if release.status != "PASS":
            raise ValueError(f"Cao release validation failed: {release.errors}")
        audit = json.loads(args.manifest.read_text(encoding="utf-8"))
        config = HHHIndexConfig()
        entries = HHHOfflineIndexBuilder(config).build(
            scaffold_root=args.scaffold_root, audit_manifest=args.manifest,
            release_status=release.status, provenance_status=release.provenance_status,
        )
        stored = HHHIndexStore(args.project_root).write(
            entries=entries, audit_inventory_sha256=str(audit["inventory_sha256"]),
            release_fingerprint=release.release_fingerprint, config=config,
        ) if args.write else None
        families = Counter(item.source_family for item in entries)
        print(json.dumps({
            "status": "PASS", "release_structure_count": release.structure_count,
            "hhh_index_entry_count": len(entries), "family_counts": dict(sorted(families.items())),
            "recommended_count": sum(item.upstream_recommended for item in entries),
            "length_minimum": min(item.length for item in entries),
            "length_maximum": max(item.length for item in entries),
            "unique_geometry_cluster_count": len({item.coarse_geometry_cluster_id for item in entries}),
            "audit_inventory_sha256": audit["inventory_sha256"],
            "release_fingerprint": release.release_fingerprint,
            "provenance_status": release.provenance_status,
            "source_category": "GENERIC_MONOMER_CANDIDATE",
            "index_admission": "TARGET_CONDITIONED_QUERY_ELIGIBLE",
            "real_mkdssp_called": False,
            "dssp_validation_status": "PENDING_TARGET_CONDITIONED_QUERY",
            "monomer_prescreen_status": "PENDING",
            "target_conditioned_status": "PENDING", "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "jsonl_path": str(stored.jsonl_path) if stored else None,
            "sqlite_path": str(stored.sqlite_path) if stored else None,
            "index_manifest": str(stored.manifest_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError, sqlite3.Error) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
