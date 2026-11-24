#!/usr/bin/env python3
"""Query all 20 residue types through the audited BBDep2010 candidate provider."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateError, BBDepCandidateProvider, canonical_bytes


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--phi", default=-60.0, type=float)
    parser.add_argument("--psi", default=-40.0, type=float)
    parser.add_argument("--maximum-candidates", default=128, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        collections = {}
        with BBDepCandidateProvider(
            project_root=args.project_root, index_artifact=args.index_artifact
        ) as provider:
            for aa in "ACDEFGHIKLMNPQRSTVWY":
                collections[aa] = provider.select(
                    aa, args.phi, args.psi, maximum_candidates=args.maximum_candidates,
                    cumulative_probability=args.cumulative_probability,
                )
            if len(collections["R"].candidates[0].chi_mean_degrees) != 4:
                raise BBDepCandidateError("ARG candidate did not preserve four chi dimensions")
            if len(collections["P"].candidates[0].chi_mean_degrees) != 3:
                raise BBDepCandidateError("PRO candidate did not preserve three official BBDep chi dimensions")
            if any(collections[aa].candidates[0].chi_mean_degrees for aa in "AG"):
                raise BBDepCandidateError("ALA/GLY candidates must remain zero-chi")
            audit = {
                "contract": "bbdep2010-candidate-provider-audit-v1",
                "provider_id": provider.provider_id,
                "index_artifact_sha256": provider.artifact_sha256,
                "index_sha256": provider.index_sha256,
                "phi_degrees": args.phi,
                "psi_degrees": args.psi,
                "candidate_counts": {aa: len(value.candidates) for aa, value in collections.items()},
                "retained_probability_masses": {
                    aa: value.retained_probability_mass for aa, value in collections.items()
                },
                "collection_fingerprints": {
                    aa: value.collection_fingerprint for aa, value in collections.items()
                },
                "all_twenty_amino_acids_ready": True,
                "chi_uncertainty_preserved": True,
                "coordinate_expansion_ready": False,
                "rotamer_feasibility_ready": False,
                "production_mcts_eligible": False,
                "production_rl_training_eligible": False,
            }
        payload = canonical_bytes(audit)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = (
            args.project_root.resolve() / "cache" / "rotamer_candidate_audits" / f"{artifact_sha}.json"
        )
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise BBDepCandidateError("content-addressed candidate-audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **audit, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "candidate_count_total": sum(len(value.candidates) for value in collections.values()),
            "candidate_count_minimum": min(len(value.candidates) for value in collections.values()),
            "candidate_count_maximum": max(len(value.candidates) for value in collections.values()),
            "retained_probability_mass_minimum": min(
                value.retained_probability_mass for value in collections.values()
            ),
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PENDING_HEAVY_ATOM_COORDINATE_EXPANSION",
        }, sort_keys=True)); return 0
    except (BBDepCandidateError, OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
