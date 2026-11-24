#!/usr/bin/env python3
"""Execute one CPU shard from a deterministic cross-context rotamer sentinel workplan."""

from __future__ import annotations

import argparse
import json
import math
import sys
from collections import Counter, defaultdict
from dataclasses import asdict
from pathlib import Path

from Bio.PDB import PDBParser, calc_dihedral

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.rotamer_library.bbdep_candidate import (
    BBDepCandidateError, BBDepCandidateProvider, candidate_to_document,
)
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander, RotamerExpansionError,
    expanded_rotamer_to_document,
)
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom, PASS_STATUS,
    RotamerGeometricScreenError,
)
from foldbindrl.rotamer_library.screen_shard import (
    SHARD_CONTRACT, RotamerScreenShardError, RotamerScreenShardStore, select_shard_tasks,
)
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanError, RotamerScreenWorkplanReader,
)


def _label(residue) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _standard_residues(chain):
    return [residue for residue in chain if str(residue.id[0]).strip() in {"", " "}
            and all(name in residue for name in ("N", "CA", "C"))]


def _transform_xyz(transform: RigidTransform, xyz):
    return transform.apply_position(Vector3(*(float(value) for value in xyz))).as_tuple()


def _torsions(residues, index: int) -> tuple[float, float]:
    if index <= 0 or index >= len(residues) - 1:
        raise RotamerScreenShardError("sentinel task selected a terminal residue")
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
        raise RotamerScreenShardError(f"structure does not exist: {path}")
    return PDBParser(QUIET=True).get_structure(identity, str(path))


def _decision_document(decision) -> dict:
    return asdict(decision)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--shard-id", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        tasks = select_shard_tasks(workplan, args.shard_id)
        context_path, collection = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        if context_path.stem != workplan["context_artifact_sha256"]:
            raise RotamerScreenShardError("workplan/context artifact provenance mismatch")
        context_by_id = {str(item["context_id"]): item for item in collection["contexts"]}
        static_by_id = {str(item["scaffold_static_id"]): item for item in collection["scaffolds"]}

        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.parent != field_root:
            raise RotamerScreenShardError("field artifact must be inside cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor_path = args.receptor.resolve()
        if sha256_file(receptor_path) != field.receptor_sha256 \
                or collection["receptor_sha256"] != field.receptor_sha256:
            raise RotamerScreenShardError("receptor SHA256 differs from field/context provenance")
        if collection.get("source_artifacts", {}).get("interaction_field_sha256") \
                != field.artifact_sha256:
            raise RotamerScreenShardError("interaction field differs from generalized context provenance")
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

        scaffold_root = args.scaffold_root.resolve()
        expander = BiopythonRotamerCoordinateExpander(
            project_root=project, geometry_audit_artifact=args.geometry_audit
        )
        screen = ExplicitRotamerGeometricScreen()
        loaded_scaffolds = {}
        task_results = []
        shard_status = Counter()
        passed_contexts = set()
        passed_scaffolds = set()
        total_candidates = 0
        with BBDepCandidateProvider(project_root=project, index_artifact=args.index_artifact) as provider:
            index_artifact_sha256 = provider.artifact_sha256
            for task in tasks:
                context_id = str(task["context_id"])
                if context_id not in context_by_id:
                    raise RotamerScreenShardError("task context is absent from generalized contexts")
                context = context_by_id[context_id]
                static_id = str(task["scaffold_static_id"])
                if static_id not in static_by_id or static_id != str(context["scaffold_static_id"]):
                    raise RotamerScreenShardError("task static-scaffold provenance mismatch")
                static = static_by_id[static_id]
                scaffold_id = str(static["scaffold_id"])
                if scaffold_id not in loaded_scaffolds:
                    scaffold_path = (scaffold_root / str(static["relative_path"])).resolve()
                    if not scaffold_path.is_relative_to(scaffold_root) \
                            or sha256_file(scaffold_path) != static["structure_sha256"]:
                        raise RotamerScreenShardError("task scaffold path or SHA256 is invalid")
                    model = next(_structure(scaffold_path, f"S_{len(loaded_scaffolds)}").get_models())
                    chain_id = str(static["chain_id"])
                    if chain_id not in model:
                        raise RotamerScreenShardError("task scaffold chain is absent")
                    residues = _standard_residues(model[chain_id])
                    labels = [_label(residue) for residue in residues]
                    loaded_scaffolds[scaffold_id] = (residues, labels)
                residues, labels = loaded_scaffolds[scaffold_id]
                if labels != [str(value) for value in context["residue_labels"]]:
                    raise RotamerScreenShardError("task context labels differ from scaffold structure")
                position = int(task["residue_index_zero_based"])
                if position <= 0 or position >= len(residues) - 1:
                    raise RotamerScreenShardError("task residue index is outside the nonterminal range")
                if labels[position] != str(task["residue_label"]):
                    raise RotamerScreenShardError("task residue label/index mismatch")
                transform_document = context["rigid_body_transform"]
                transform = RigidTransform(
                    Matrix3(tuple(tuple(float(value) for value in row)
                                  for row in transform_document["rotation"])),
                    Vector3(*(float(value) for value in transform_document["translation"])),
                )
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
                task_status = Counter()
                pass_candidates = []
                near_misses = []
                retained_probability_mass = {}
                for amino_document in task["amino_acids"]:
                    aa = str(amino_document["amino_acid"])
                    opportunity = float(amino_document["opportunity"])
                    candidates = provider.select(
                        aa, phi, psi,
                        maximum_candidates=int(task["candidate_limit_per_amino_acid"]),
                        cumulative_probability=float(task["cumulative_probability"]),
                    )
                    retained_probability_mass[aa] = candidates.retained_probability_mass
                    for candidate in candidates.candidates:
                        expanded = expander.expand(
                            candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz
                        )
                        decision = screen.screen(
                            expanded, receptor_atoms=receptor_atoms,
                            scaffold_backbone_atoms=scaffold_backbone, anchors=anchors,
                        )
                        task_status[decision.status] += 1
                        shard_status[decision.status] += 1
                        total_candidates += 1
                        record = {
                            "amino_acid": aa, "opportunity": opportunity,
                            "candidate": candidate_to_document(candidate),
                            "expanded_rotamer": expanded_rotamer_to_document(expanded),
                            "decision": _decision_document(decision),
                        }
                        if decision.status == PASS_STATUS:
                            pass_candidates.append(record)
                            passed_contexts.add(context_id); passed_scaffolds.add(scaffold_id)
                        elif decision.status == "FAIL_ANCHOR_DISTANCE" \
                                and decision.best_anchor_distance_angstrom is not None:
                            near_misses.append(record)
                pass_candidates.sort(key=lambda value: (
                    -float(value["decision"]["weighted_anchor_score"]),
                    -float(value["opportunity"]), value["candidate"]["candidate_id"],
                ))
                near_misses.sort(key=lambda value: (
                    float(value["decision"]["best_anchor_distance_angstrom"]),
                    -float(value["opportunity"]), value["candidate"]["candidate_id"],
                ))
                task_results.append({
                    "task_id": task["task_id"],
                    "global_refine_rank": int(task["global_refine_rank"]),
                    "context_id": context_id, "scaffold_id": scaffold_id,
                    "pose_id": task["pose_id"],
                    "residue_index_zero_based": position,
                    "residue_label": labels[position],
                    "phi_degrees": phi, "psi_degrees": psi,
                    "candidate_count": sum(task_status.values()),
                    "status_counts": dict(sorted(task_status.items())),
                    "coarse_geometry_pass_count": len(pass_candidates),
                    "retained_probability_mass": retained_probability_mass,
                    "pass_candidates": pass_candidates,
                    "best_near_miss": near_misses[0] if near_misses else None,
                })
        artifact = {
            "contract": SHARD_CONTRACT,
            "target_id": workplan["target_id"],
            "workplan_sha256": workplan_path.stem,
            "workplan_fingerprint": workplan["workplan_fingerprint"],
            "context_artifact_sha256": context_path.stem,
            "field_artifact_sha256": field.artifact_sha256,
            "index_artifact_sha256": index_artifact_sha256,
            "geometry_audit_sha256": expander.geometry_audit_sha256,
            "shard_id": args.shard_id,
            "shard_count": int(workplan["config"]["shard_count"]),
            "task_count": len(tasks),
            "task_ids": [str(task["task_id"]) for task in tasks],
            "candidate_screen_count": total_candidates,
            "status_counts": dict(sorted(shard_status.items())),
            "coarse_geometry_pass_count": shard_status.get(PASS_STATUS, 0),
            "context_with_coarse_pass_count": len(passed_contexts),
            "scaffold_with_coarse_pass_count": len(passed_scaffolds),
            "task_results": task_results,
            "screen_phase": workplan["screen_phase"],
            "threshold_policy": workplan["threshold_policy"],
            "score_semantics": "GEOMETRIC_SENTINEL_NOT_AFFINITY",
            "directional_interaction_geometry_ready": False,
            "simultaneous_sidechain_packing_ready": False,
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerScreenShardStore(
                project, workplan_path.stem
            ).write(artifact)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": artifact["target_id"], "workplan_sha256": workplan_path.stem,
            "shard_id": args.shard_id, "shard_count": artifact["shard_count"],
            "task_count": len(tasks), "candidate_screen_count": total_candidates,
            "status_counts": artifact["status_counts"],
            "coarse_geometry_pass_count": artifact["coarse_geometry_pass_count"],
            "context_with_coarse_pass_count": len(passed_contexts),
            "scaffold_with_coarse_pass_count": len(passed_scaffolds),
            "score_semantics": artifact["score_semantics"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": bool(args.write), "written": args.write,
        }, sort_keys=True)); return 0
    except (
        RotamerScreenShardError, RotamerScreenWorkplanError,
        RotamerGeometricScreenError, RotamerExpansionError, BBDepCandidateError,
        OSError, ValueError, TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error), "shard_id": args.shard_id}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
