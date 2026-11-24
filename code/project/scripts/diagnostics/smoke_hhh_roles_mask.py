#!/usr/bin/env python3
"""Run one scaffold through DSSP, HHH parsing, residue roles, and the L×20 hard mask."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig, TopologyParseError
from foldbindrl.topology.dssp import DsspAnnotationError, DsspRunner
from foldbindrl.topology.hhh_roles import HHHRoleError, assign_hhh_roles
from foldbindrl.topology.legal_mask import LegalMaskError, build_hhh_legal_action_mask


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
        topology = HHHAdapter(
            HHHAdapterConfig(min_helix_length=args.min_helix_length)
        ).parse(sequence, secondary)
        roles = assign_hhh_roles(annotation, chain_id=args.chain, topology=topology)
        mask = build_hhh_legal_action_mask(roles)
        legal_counts = [sum(row) for row in mask.rows]
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "structure": str(annotation.structure_path),
                    "chain": args.chain,
                    "sequence_length": len(sequence),
                    "role_counts": roles.role_counts,
                    "mask_shape": list(mask.shape),
                    "legal_actions_min": min(legal_counts),
                    "legal_actions_max": max(legal_counts),
                    "amino_acid_order": mask.amino_acid_order,
                    "topology_fingerprint": topology.fingerprint,
                    "role_fingerprint": roles.role_fingerprint,
                    "mask_fingerprint": mask.mask_fingerprint,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DsspAnnotationError, TopologyParseError, HHHRoleError, LegalMaskError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
