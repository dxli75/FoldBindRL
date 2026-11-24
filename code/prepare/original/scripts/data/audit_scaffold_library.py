#!/usr/bin/env python3
"""Scaffold raw library 只读审计 CLI；写 manifest 必须显式提供 --write。"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library import (
    ScaffoldAuditError,
    audit_scaffold_library,
    write_audit_manifest,
)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--raw-root", type=Path, help="默认 resources/scaffold_library/raw")
    parser.add_argument("--manifest", type=Path, help="默认 resources/scaffold_library/MANIFEST.json")
    parser.add_argument("--write", action="store_true", help="显式写入 manifest；默认只检查")
    parser.add_argument("--overwrite", action="store_true", help="显式允许替换已有 manifest")
    parser.add_argument("--require-nonempty", action="store_true", help="空 raw library 返回失败")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        raw_root = args.raw_root or paths.resource_root / "scaffold_library" / "raw"
        manifest = args.manifest or paths.resource_root / "scaffold_library" / "MANIFEST.json"
        audit = audit_scaffold_library(raw_root)
        if args.require_nonempty and audit.structure_file_count == 0:
            raise ScaffoldAuditError(f"no PDB/mmCIF files found under {raw_root}")
        output = None
        if args.write:
            output = write_audit_manifest(audit, manifest, overwrite=args.overwrite)
        summary = {
            "status": "PASS" if audit.parse_fail_count == 0 else "REVIEW_REQUIRED",
            "structure_file_count": audit.structure_file_count,
            "parse_pass_count": audit.parse_pass_count,
            "parse_fail_count": audit.parse_fail_count,
            "unknown_source_count": audit.unknown_source_count,
            "leakage_signal_count": audit.leakage_signal_count,
            "inventory_sha256": audit.inventory_sha256,
            "manifest": str(output) if output else None,
        }
        print(json.dumps(summary, sort_keys=True))
        return 0 if audit.parse_fail_count == 0 else 2
    except ScaffoldAuditError as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
