#!/usr/bin/env python3
"""Build one observed target field, bind receptor provenance, and atomically cache it."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.interaction_field.field_artifact import InteractionFieldArtifact
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder
from foldbindrl.runtime import ProjectPaths


def _residue(value: str) -> ResidueKey:
    text = value.strip()
    split = len(text)
    while split > 0 and text[split - 1].isalpha():
        split -= 1
    try:
        return ResidueKey(int(text[:split]), text[split:])
    except ValueError as error:
        raise argparse.ArgumentTypeError(f"invalid residue selector: {value!r}") from error


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--residue", required=True, action="append", type=_residue)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        structure = StructureLoader().load(args.structure)
        field = ObservedFieldBuilder().build(
            structure, chain_id=args.chain, target_residues=tuple(args.residue)
        )
        artifact = InteractionFieldArtifact.create(field, structure.source_path)
        cache = FieldCache(paths.cache_root / "interaction_fields")
        output = cache.store(artifact)
        reloaded = cache.load(artifact.artifact_sha256)
        print(json.dumps({
            "status": "PASS",
            "receptor_sha256": artifact.receptor_sha256,
            "observed_field_fingerprint": artifact.observed_field_fingerprint,
            "artifact_sha256": artifact.artifact_sha256,
            "anchor_count": len(artifact.anchors),
            "cache_path": str(output),
            "roundtrip_verified": reloaded == artifact,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
