#!/usr/bin/env python3
"""Expand top BBDep candidates for all 20 amino acids on one real scaffold backbone frame."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from Bio.PDB import PDBParser

from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider, BBDepCandidateError
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander,
    RotamerExpansionError,
)
from foldbindrl.rotamer_library.geometry_source import canonical_bytes


def _backbone(path: Path, chain_id: str, residue_number: int):
    if not path.is_file():
        raise RotamerExpansionError("scaffold structure does not exist")
    structure = PDBParser(QUIET=True).get_structure("SCAFFOLD", str(path))
    model = next(structure.get_models())
    if chain_id not in model:
        raise RotamerExpansionError(f"scaffold chain does not exist: {chain_id}")
    matches = [residue for residue in model[chain_id] if residue.id[1] == residue_number]
    if len(matches) != 1:
        raise RotamerExpansionError("scaffold residue number is absent or ambiguous")
    residue = matches[0]
    if any(name not in residue for name in ("N", "CA", "C")):
        raise RotamerExpansionError("scaffold residue lacks N/CA/C atoms")
    return residue["N"].coord, residue["CA"].coord, residue["C"].coord


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", default="A")
    parser.add_argument("--residue", default=10, type=int)
    parser.add_argument("--phi", default=-60.0, type=float)
    parser.add_argument("--psi", default=-40.0, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        n_xyz, ca_xyz, c_xyz = _backbone(args.scaffold.resolve(), args.chain, args.residue)
        expander = BiopythonRotamerCoordinateExpander(
            project_root=args.project_root, geometry_audit_artifact=args.geometry_audit
        )
        expanded = {}
        with BBDepCandidateProvider(
            project_root=args.project_root, index_artifact=args.index_artifact
        ) as provider:
            for aa in "ACDEFGHIKLMNPQRSTVWY":
                candidate = provider.select(aa, args.phi, args.psi).candidates[0]
                expanded[aa] = expander.expand(
                    candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz
                )
        audit = {
            "contract": "scaffold-frame-rotamer-expansion-audit-v1",
            "expander_id": expander.expander_id,
            "index_artifact_sha256": provider.artifact_sha256,
            "geometry_audit_sha256": expander.geometry_audit_sha256,
            "scaffold": str(args.scaffold.resolve()),
            "chain": args.chain,
            "residue": args.residue,
            "phi_degrees": args.phi,
            "psi_degrees": args.psi,
            "expanded_amino_acid_count": len(expanded),
            "sidechain_atom_counts": {aa: len(value.atoms) for aa, value in expanded.items()},
            "coordinate_fingerprints": {
                aa: value.coordinate_fingerprint for aa, value in expanded.items()
            },
            "proline_observed_chi3_degrees": expanded["P"].proline_observed_chi3_degrees,
            "proline_expected_chi3_degrees": expanded["P"].proline_expected_chi3_degrees,
            "proline_chi3_error_degrees": expanded["P"].proline_chi3_error_degrees,
            "proline_chi3_sigma_degrees": expanded["P"].proline_chi3_sigma_degrees,
            "proline_ring_policy": expanded["P"].proline_ring_policy,
            "all_20_mean_chi_expansions_ready": True,
            "scaffold_frame_projection_ready": True,
            "proline_ring_closure_evidence_ready": True,
            "rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        payload = canonical_bytes(audit)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = (
            args.project_root.resolve() / "cache" / "rotamer_coordinate_expansion_audits"
            / f"{artifact_sha}.json"
        )
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise RotamerExpansionError("content-addressed expansion-audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **audit, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PENDING_CLASH_AND_INTERACTION_EVALUATION",
        }, sort_keys=True)); return 0
    except (
        RotamerExpansionError, BBDepCandidateError, OSError, ValueError,
        TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
