#!/usr/bin/env python3
"""Screen sampled BBDep candidates on one selected generalized scaffold-pose context."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import statistics
import sys
from collections import Counter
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
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom,
    PASS_STATUS, RotamerGeometricScreenError,
)
from foldbindrl.rotamer_library.geometry_source import canonical_bytes


CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"


def _label(residue) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _standard_residues(chain):
    return [
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "}
        and all(name in residue for name in ("N", "CA", "C"))
    ]


def _transform_xyz(transform: RigidTransform, xyz):
    value = transform.apply_position(Vector3(*(float(item) for item in xyz)))
    return value.as_tuple()


def _torsions(residues, index: int) -> tuple[float, float]:
    if index <= 0 or index >= len(residues) - 1:
        raise RotamerGeometricScreenError("selected residue is terminal and lacks complete phi/psi")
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


def _load_structure(path: Path, structure_id: str):
    if not path.is_file():
        raise RotamerGeometricScreenError(f"structure does not exist: {path}")
    return PDBParser(QUIET=True).get_structure(structure_id, str(path))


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
    parser.add_argument("--amino-acid-limit", default=10, type=int)
    parser.add_argument("--candidate-limit-per-amino-acid", default=8, type=int)
    parser.add_argument("--cumulative-probability", default=0.95, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        context_path, collection = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        contexts = [
            item for item in collection["contexts"]
            if int(item["global_refine_rank"]) == args.global_refine_rank
        ]
        if len(contexts) != 1:
            raise RotamerGeometricScreenError("global refine rank is absent or ambiguous")
        context = contexts[0]
        static_by_id = {str(item["scaffold_static_id"]): item for item in collection["scaffolds"]}
        static = static_by_id[str(context["scaffold_static_id"])]
        scaffold_root = args.scaffold_root.resolve()
        scaffold = (scaffold_root / str(static["relative_path"])).resolve()
        if not scaffold.is_relative_to(scaffold_root) or sha256_file(scaffold) != static["structure_sha256"]:
            raise RotamerGeometricScreenError("selected scaffold path or SHA256 is invalid")

        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.parent != field_root:
            raise RotamerGeometricScreenError("field artifact must be inside cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor = args.receptor.resolve()
        if sha256_file(receptor) != field.receptor_sha256 \
                or collection["receptor_sha256"] != field.receptor_sha256:
            raise RotamerGeometricScreenError("receptor SHA256 differs from field/context provenance")

        scaffold_structure = _load_structure(scaffold, "SCAFFOLD")
        scaffold_model = next(scaffold_structure.get_models())
        chain_id = str(static["chain_id"])
        if chain_id not in scaffold_model:
            raise RotamerGeometricScreenError("selected scaffold chain is absent")
        residues = _standard_residues(scaffold_model[chain_id])
        labels = [_label(residue) for residue in residues]
        if labels != [str(value) for value in context["residue_labels"]]:
            raise RotamerGeometricScreenError("context residue labels differ from scaffold structure")

        order = str(static["amino_acid_order"])
        legal_mask = static["legal_action_mask"]
        opportunities = context["interaction_opportunity"]
        choices = []
        for residue_index, row in enumerate(opportunities):
            if residue_index == 0 or residue_index == len(residues) - 1:
                continue
            for aa_index, value in enumerate(row):
                if bool(legal_mask[residue_index][aa_index]) and float(value) > 0.0:
                    choices.append((float(value), residue_index, order[aa_index]))
        if not choices:
            raise RotamerGeometricScreenError("selected context has no nonterminal legal positive opportunity")
        choices.sort(key=lambda item: (-item[0], item[1], item[2]))
        selected_position = choices[0][1]
        amino_acids = []
        for value, position, aa in choices:
            if position == selected_position and aa not in amino_acids:
                amino_acids.append(aa)
        amino_acids = amino_acids[:args.amino_acid_limit]
        if not amino_acids:
            raise RotamerGeometricScreenError("amino-acid sampling limit removed every candidate")

        transform_document = context["rigid_body_transform"]
        transform = RigidTransform(
            Matrix3(tuple(tuple(float(value) for value in row) for row in transform_document["rotation"])),
            Vector3(*(float(value) for value in transform_document["translation"])),
        )
        selected_residue = residues[selected_position]
        n_xyz = _transform_xyz(transform, selected_residue["N"].coord)
        ca_xyz = _transform_xyz(transform, selected_residue["CA"].coord)
        c_xyz = _transform_xyz(transform, selected_residue["C"].coord)
        phi, psi = _torsions(residues, selected_position)

        scaffold_backbone = []
        for residue_index, residue in enumerate(residues):
            for atom_name in ("N", "CA", "C", "O"):
                if atom_name not in residue:
                    continue
                if residue_index == selected_position and atom_name in {"N", "CA", "C"}:
                    continue
                atom = residue[atom_name]
                scaffold_backbone.append(HeavyAtom(
                    f"{_label(residue)}:{atom_name}", str(atom.element).upper(),
                    _transform_xyz(transform, atom.coord),
                ))

        receptor_structure = _load_structure(receptor, "RECEPTOR")
        receptor_atoms = []
        for atom in receptor_structure.get_atoms():
            element = str(getattr(atom, "element", "") or atom.get_name()[0]).upper()
            if element in {"H", "D"}:
                continue
            parent = atom.get_parent()
            receptor_atoms.append(HeavyAtom(
                f"{parent.get_parent().id}:{_label(parent)}:{atom.get_name()}", element,
                tuple(float(value) for value in atom.coord),
            ))
        anchors = tuple(GeometricAnchor(
            anchor.candidate_id, anchor.interaction_kind.value,
            tuple(anchor.partner_amino_acids), anchor.position.as_tuple(),
            float(anchor.distance_tolerance), float(anchor.weight), anchor.direction is not None,
        ) for anchor in field.anchors)

        expander = BiopythonRotamerCoordinateExpander(
            project_root=project, geometry_audit_artifact=args.geometry_audit
        )
        screen = ExplicitRotamerGeometricScreen()
        decisions = []
        retained_mass = {}
        with BBDepCandidateProvider(project_root=project, index_artifact=args.index_artifact) as provider:
            for aa in amino_acids:
                candidates = provider.select(
                    aa, phi, psi,
                    maximum_candidates=args.candidate_limit_per_amino_acid,
                    cumulative_probability=args.cumulative_probability,
                )
                retained_mass[aa] = candidates.retained_probability_mass
                for candidate in candidates.candidates:
                    expanded = expander.expand(candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz)
                    decisions.append(screen.screen(
                        expanded, receptor_atoms=receptor_atoms,
                        scaffold_backbone_atoms=scaffold_backbone, anchors=anchors,
                    ))
        if not decisions:
            raise RotamerGeometricScreenError("no rotamer candidates were screened")
        status_counts = Counter(value.status for value in decisions)
        pass_decisions = [value for value in decisions if value.status == PASS_STATUS]
        best = sorted(
            pass_decisions,
            key=lambda value: (-value.weighted_anchor_score, value.candidate_id),
        )[0] if pass_decisions else None
        audit = {
            "contract": "explicit-rotamer-geometric-screen-audit-v1",
            "screen_id": screen.screen_id,
            "target_id": collection["target_id"],
            "context_artifact_sha256": context_path.stem,
            "context_id": context["context_id"],
            "global_refine_rank": args.global_refine_rank,
            "scaffold_id": static["scaffold_id"],
            "scaffold_sha256": static["structure_sha256"],
            "pose_id": context["pose_id"],
            "residue_index_zero_based": selected_position,
            "residue_label": labels[selected_position],
            "phi_degrees": phi,
            "psi_degrees": psi,
            "sampled_amino_acids": amino_acids,
            "sampled_candidate_count": len(decisions),
            "status_counts": dict(sorted(status_counts.items())),
            "coarse_geometry_pass_count": len(pass_decisions),
            "best_pass_candidate_id": best.candidate_id if best else None,
            "best_pass_amino_acid": best.amino_acid if best else None,
            "best_pass_weighted_anchor_score": best.weighted_anchor_score if best else None,
            "retained_probability_mass": retained_mass,
            "receptor_heavy_atom_count": len(receptor_atoms),
            "scaffold_backbone_screen_atom_count": len(scaffold_backbone),
            "anchor_count": len(anchors),
            "hard_clash_distance_angstrom": screen.config.hard_clash_distance_angstrom,
            "explicit_heavy_atom_distance_screen_ready": True,
            "directional_interaction_geometry_ready": False,
            "simultaneous_sidechain_packing_ready": False,
            "all_contexts_evaluated": False,
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "decision_fingerprints": [value.decision_fingerprint for value in decisions],
        }
        payload = canonical_bytes(audit)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = project / "cache" / "rotamer_geometric_screen_audits" / f"{artifact_sha}.json"
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise RotamerGeometricScreenError("content-addressed geometric-screen collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **audit, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PARTIAL_DISTANCE_SCREEN_ONLY",
        }, sort_keys=True)); return 0
    except (
        RotamerGeometricScreenError, RotamerExpansionError, BBDepCandidateError,
        OSError, ValueError, TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
