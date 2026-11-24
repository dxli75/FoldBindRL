#!/usr/bin/env python3
"""Profile sampled BBDep candidates across active residues in one selected scaffold-pose context."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import sys
from pathlib import Path

from Bio.PDB import PDBParser, calc_dihedral

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider, BBDepCandidateError
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander, RotamerExpansionError,
)
from foldbindrl.rotamer_library.geometric_profile import (
    RotamerGeometricProfileError, RotamerScreenObservation, summarize_observations,
)
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom,
    RotamerGeometricScreenError,
)
from foldbindrl.rotamer_library.geometry_source import canonical_bytes


CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"


def _label(residue) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _standard_residues(chain):
    return [residue for residue in chain if str(residue.id[0]).strip() in {"", " "}
            and all(name in residue for name in ("N", "CA", "C"))]


def _transform_xyz(transform: RigidTransform, xyz):
    return transform.apply_position(Vector3(*(float(value) for value in xyz))).as_tuple()


def _torsions(residues, index: int) -> tuple[float, float]:
    previous, current, following = residues[index - 1], residues[index], residues[index + 1]
    phi = math.degrees(float(calc_dihedral(
        previous["C"].get_vector(), current["N"].get_vector(),
        current["CA"].get_vector(), current["C"].get_vector(),
    )))
    psi = math.degrees(float(calc_dihedral(
        current["N"].get_vector(), current["CA"].get_vector(),
        current["C"].get_vector(), following["N"].get_vector(),
    )))
    return phi, psi


def _structure(path: Path, identity: str):
    if not path.is_file():
        raise RotamerGeometricProfileError(f"structure does not exist: {path}")
    return PDBParser(QUIET=True).get_structure(identity, str(path))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--global-refine-rank", default=1, type=int)
    parser.add_argument("--position-limit", default=0, type=int)
    parser.add_argument("--amino-acid-limit-per-position", default=10, type=int)
    parser.add_argument("--candidate-limit-per-amino-acid", default=8, type=int)
    parser.add_argument("--cumulative-probability", default=0.95, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.position_limit < 0 or args.amino_acid_limit_per_position < 1 \
                or args.candidate_limit_per_amino_acid < 1:
            raise RotamerGeometricProfileError("profile sampling limits are invalid")
        project = args.project_root.resolve()
        context_path, collection = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        contexts = [item for item in collection["contexts"]
                    if int(item["global_refine_rank"]) == args.global_refine_rank]
        if len(contexts) != 1:
            raise RotamerGeometricProfileError("global refine rank is absent or ambiguous")
        context = contexts[0]
        static_by_id = {str(item["scaffold_static_id"]): item for item in collection["scaffolds"]}
        static = static_by_id[str(context["scaffold_static_id"])]

        scaffold_root = args.scaffold_root.resolve()
        scaffold = (scaffold_root / str(static["relative_path"])).resolve()
        if not scaffold.is_relative_to(scaffold_root) or sha256_file(scaffold) != static["structure_sha256"]:
            raise RotamerGeometricProfileError("selected scaffold path or SHA256 is invalid")
        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.parent != field_root:
            raise RotamerGeometricProfileError("field artifact must be inside cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor_path = args.receptor.resolve()
        if sha256_file(receptor_path) != field.receptor_sha256 \
                or collection["receptor_sha256"] != field.receptor_sha256:
            raise RotamerGeometricProfileError("receptor SHA256 differs from field/context provenance")

        scaffold_model = next(_structure(scaffold, "SCAFFOLD").get_models())
        chain_id = str(static["chain_id"])
        if chain_id not in scaffold_model:
            raise RotamerGeometricProfileError("selected scaffold chain is absent")
        residues = _standard_residues(scaffold_model[chain_id])
        labels = [_label(residue) for residue in residues]
        if labels != [str(value) for value in context["residue_labels"]]:
            raise RotamerGeometricProfileError("context residue labels differ from scaffold structure")

        transform_document = context["rigid_body_transform"]
        transform = RigidTransform(
            Matrix3(tuple(tuple(float(value) for value in row)
                          for row in transform_document["rotation"])),
            Vector3(*(float(value) for value in transform_document["translation"])),
        )
        receptor_atoms = []
        for atom in _structure(receptor_path, "RECEPTOR").get_atoms():
            element = str(getattr(atom, "element", "") or atom.get_name()[0]).upper()
            if element in {"H", "D"}:
                continue
            residue = atom.get_parent()
            receptor_atoms.append(HeavyAtom(
                f"{residue.get_parent().id}:{_label(residue)}:{atom.get_name()}", element,
                tuple(float(value) for value in atom.coord),
            ))
        anchors = tuple(GeometricAnchor(
            anchor.candidate_id, anchor.interaction_kind.value,
            tuple(anchor.partner_amino_acids), anchor.position.as_tuple(),
            float(anchor.distance_tolerance), float(anchor.weight), anchor.direction is not None,
        ) for anchor in field.anchors)

        order = str(static["amino_acid_order"])
        legal_mask = static["legal_action_mask"]
        opportunities = context["interaction_opportunity"]
        position_candidates = []
        for position, row in enumerate(opportunities):
            if position == 0 or position == len(residues) - 1:
                continue
            amino_acids = [
                (float(value), order[aa_index]) for aa_index, value in enumerate(row)
                if bool(legal_mask[position][aa_index]) and float(value) > 0.0
            ]
            if amino_acids:
                amino_acids.sort(key=lambda value: (-value[0], value[1]))
                position_candidates.append((amino_acids[0][0], position, amino_acids))
        position_candidates.sort(key=lambda value: (-value[0], value[1]))
        total_active_position_count = len(position_candidates)
        if args.position_limit > 0:
            position_candidates = position_candidates[:args.position_limit]
        if not position_candidates:
            raise RotamerGeometricProfileError("context has no sampled active nonterminal positions")

        expander = BiopythonRotamerCoordinateExpander(
            project_root=project, geometry_audit_artifact=args.geometry_audit
        )
        screen = ExplicitRotamerGeometricScreen()
        observations = []
        with BBDepCandidateProvider(project_root=project, index_artifact=args.index_artifact) as provider:
            index_artifact_sha256 = provider.artifact_sha256
            for _, position, amino_acids in position_candidates:
                residue = residues[position]
                n_xyz = _transform_xyz(transform, residue["N"].coord)
                ca_xyz = _transform_xyz(transform, residue["CA"].coord)
                c_xyz = _transform_xyz(transform, residue["C"].coord)
                phi, psi = _torsions(residues, position)
                scaffold_backbone = []
                for other_index, other in enumerate(residues):
                    for atom_name in ("N", "CA", "C", "O"):
                        if atom_name not in other:
                            continue
                        if other_index == position and atom_name in {"N", "CA", "C"}:
                            continue
                        atom = other[atom_name]
                        scaffold_backbone.append(HeavyAtom(
                            f"{_label(other)}:{atom_name}", str(atom.element).upper(),
                            _transform_xyz(transform, atom.coord),
                        ))
                for opportunity, aa in amino_acids[:args.amino_acid_limit_per_position]:
                    candidates = provider.select(
                        aa, phi, psi,
                        maximum_candidates=args.candidate_limit_per_amino_acid,
                        cumulative_probability=args.cumulative_probability,
                    )
                    for candidate in candidates.candidates:
                        expanded = expander.expand(
                            candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz
                        )
                        decision = screen.screen(
                            expanded, receptor_atoms=receptor_atoms,
                            scaffold_backbone_atoms=scaffold_backbone, anchors=anchors,
                        )
                        observations.append(RotamerScreenObservation(
                            str(context["context_id"]), position, labels[position], aa,
                            opportunity, candidate.probability, decision,
                        ))
        profile = summarize_observations(observations)
        artifact = {
            "contract": "context-wide-rotamer-geometric-profile-artifact-v1",
            "target_id": collection["target_id"],
            "context_artifact_sha256": context_path.stem,
            "field_artifact_sha256": field.artifact_sha256,
            "index_artifact_sha256": index_artifact_sha256,
            "geometry_audit_sha256": expander.geometry_audit_sha256,
            "global_refine_rank": args.global_refine_rank,
            "scaffold_id": static["scaffold_id"],
            "scaffold_sha256": static["structure_sha256"],
            "pose_id": context["pose_id"],
            "total_active_nonterminal_position_count": total_active_position_count,
            "sampled_all_active_positions": len(position_candidates) == total_active_position_count,
            "sampling": {
                "position_limit": args.position_limit,
                "amino_acid_limit_per_position": args.amino_acid_limit_per_position,
                "candidate_limit_per_amino_acid": args.candidate_limit_per_amino_acid,
                "cumulative_probability": args.cumulative_probability,
            },
            "profile": profile,
            "score_semantics": "GEOMETRIC_DIAGNOSTIC_NOT_AFFINITY",
            "directional_interaction_geometry_ready": False,
            "simultaneous_sidechain_packing_ready": False,
            "all_512_contexts_evaluated": False,
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        payload = canonical_bytes(artifact)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = project / "cache" / "rotamer_geometric_profiles" / f"{artifact_sha}.json"
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise RotamerGeometricProfileError("content-addressed profile collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "target_id": artifact["target_id"], "global_refine_rank": args.global_refine_rank,
            "scaffold_id": artifact["scaffold_id"],
            "total_active_nonterminal_position_count": total_active_position_count,
            "sampled_all_active_positions": artifact["sampled_all_active_positions"],
            **{key: profile[key] for key in (
                "sampled_position_count", "sampled_candidate_count", "status_counts",
                "coarse_geometry_pass_count", "position_with_coarse_pass_count",
                "minimum_best_anchor_distance_angstrom", "median_best_anchor_distance_angstrom",
                "best_near_miss", "best_pass", "profile_fingerprint",
            )},
            "score_semantics": artifact["score_semantics"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": True, "written": args.write,
        }, sort_keys=True)); return 0
    except (
        RotamerGeometricProfileError, RotamerGeometricScreenError,
        RotamerExpansionError, BBDepCandidateError, OSError, ValueError,
        TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
