#!/usr/bin/env python3
"""Run one real scaffold through mkdssp and the variable-length HHH adapter."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig, TopologyParseError
from foldbindrl.topology.dssp import DsspAnnotationError, DsspRunner


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--min-helix-length", type=int, default=5)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        annotation = DsspRunner(args.mkdssp).annotate(args.structure)
        sequence = annotation.sequence_for_chain(args.chain)
        secondary = annotation.secondary_structure_for_chain(args.chain)
        parsed = HHHAdapter(
            HHHAdapterConfig(min_helix_length=args.min_helix_length)
        ).parse(sequence, secondary)
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "structure": str(annotation.structure_path),
                    "chain": args.chain,
                    "sequence_length": len(sequence),
                    "helix_intervals": [
                        [segment.start, segment.end] for segment in parsed.helix_segments
                    ],
                    "linker_intervals": [
                        [segment.start, segment.end] for segment in parsed.linker_segments
                    ],
                    "topology_fingerprint": parsed.fingerprint,
                    "dssp_annotation_sha256": annotation.annotation_sha256,
                    "mkdssp_version": annotation.executable_version,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DsspAnnotationError, TopologyParseError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
