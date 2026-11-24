#!/usr/bin/env python3
"""Build an observed-conformer interaction field for one receptor target patch."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoadError, StructureLoader
from foldbindrl.interaction_field.observed_conformer import ObservedConformerError
from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder, ObservedFieldError


def _residue(value: str) -> ResidueKey:
    text = value.strip()
    if not text:
        raise argparse.ArgumentTypeError("empty residue selector")
    split = len(text)
    while split > 0 and text[split - 1].isalpha():
        split -= 1
    try:
        return ResidueKey(int(text[:split]), text[split:])
    except ValueError as error:
        raise argparse.ArgumentTypeError(f"invalid residue selector: {value!r}") from error


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--residue", required=True, action="append", type=_residue)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        structure = StructureLoader().load(args.structure)
        field = ObservedFieldBuilder().build(
            structure,
            chain_id=args.chain,
            target_residues=tuple(args.residue),
        )
        print(json.dumps({
            "status": "PASS",
            "structure": str(structure.source_path),
            "chain": field.chain_id,
            "target_residues": [residue.label() for residue in field.target_residues],
            "raw_candidate_count": field.raw_candidate_count,
            "clash_removed_count": field.clash_removed_count,
            "clustered_anchor_count": len(field.anchors),
            "anchor_counts": field.anchor_counts,
            "field_fingerprint": field.field_fingerprint,
        }, sort_keys=True))
        return 0
    except (StructureLoadError, ObservedConformerError, ObservedFieldError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
