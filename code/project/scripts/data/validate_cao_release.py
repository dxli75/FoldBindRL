#!/usr/bin/env python3
"""验证 Cao 2021 scaffold 发布包；默认只读检查，--write 才生成 catalog。"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library.cao_release import (
    CaoReleaseError,
    validate_cao_release,
    write_cao_release_catalog,
)


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--scaffold-root", type=Path)
    parser.add_argument("--catalog", type=Path)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        scaffold_root = args.scaffold_root or (
            paths.resource_root / "scaffold_library" / "raw" / "cao_2021" / "scaffolds"
        )
        catalog_path = args.catalog or (
            paths.resource_root
            / "scaffold_library"
            / "manifests"
            / "cao_2021_source_catalog.json"
        )
        catalog = validate_cao_release(scaffold_root)
        output = None
        if args.write:
            if catalog.status != "PASS":
                raise CaoReleaseError("refusing to write catalog because release validation failed")
            output = write_cao_release_catalog(catalog, catalog_path, overwrite=args.overwrite)
        print(
            json.dumps(
                {
                    "status": catalog.status,
                    "structure_count": catalog.structure_count,
                    "listed_count": catalog.listed_count,
                    "sequence_count": catalog.sequence_count,
                    "recommended_count": catalog.recommended_count,
                    "topology_counts": catalog.topology_counts,
                    "recommended_topology_counts": catalog.recommended_topology_counts,
                    "provenance_status": catalog.provenance_status,
                    "retrieval_admission": catalog.retrieval_admission,
                    "release_fingerprint": catalog.release_fingerprint,
                    "errors": catalog.errors,
                    "catalog": str(output) if output else None,
                },
                sort_keys=True,
            )
        )
        return 0 if catalog.status == "PASS" else 2
    except CaoReleaseError as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
