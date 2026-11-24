#!/usr/bin/env bash
# FoldBindRL_next Stage 10J: profile explicit BBDep rotamers across every active position in one placed context.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/60_initialize_context_wide_rotamer_profile.log"
    local payload="${log_root}/payload.60.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=601\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 601
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=602\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 602
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/geometric_screen.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/coordinate_expander.py" ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=603\nREASON=STAGE_10I_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 603
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, numpy, pytest; from foldbindrl.rotamer_library.geometric_screen import ExplicitRotamerGeometricScreen' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=604\nIMPORT_RC=%s\nREASON=ROTAMER_PROFILE_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 604
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=605\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 605
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 605

    cat >"$payload/src/foldbindrl/rotamer_library/geometric_profile.py" <<'PY'
"""Deterministic summaries for context-wide explicit-rotamer geometric screens."""

from __future__ import annotations

import hashlib
import statistics
from collections import Counter
from dataclasses import dataclass
from typing import Iterable

from .geometric_screen import PASS_STATUS, RotamerGeometricDecision
from .geometry_source import canonical_bytes


PROFILE_CONTRACT = "context-wide-rotamer-geometric-profile-v1"


class RotamerGeometricProfileError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class RotamerScreenObservation:
    context_id: str
    residue_index_zero_based: int
    residue_label: str
    amino_acid: str
    opportunity: float
    candidate_probability: float
    decision: RotamerGeometricDecision

    def __post_init__(self) -> None:
        if self.amino_acid != self.decision.amino_acid:
            raise RotamerGeometricProfileError("observation amino acid differs from decision")
        if not 0.0 <= self.candidate_probability <= 1.0 or self.opportunity < 0.0:
            raise RotamerGeometricProfileError("observation probability/opportunity is invalid")


def summarize_observations(observations: Iterable[RotamerScreenObservation]) -> dict:
    values = tuple(observations)
    if not values:
        raise RotamerGeometricProfileError("rotamer profile requires at least one observation")
    context_ids = {value.context_id for value in values}
    if len(context_ids) != 1:
        raise RotamerGeometricProfileError("one profile cannot mix multiple contexts")
    status_counts = Counter(value.decision.status for value in values)
    positions = sorted({value.residue_index_zero_based for value in values})
    pass_values = [value for value in values if value.decision.status == PASS_STATUS]
    pass_positions = sorted({value.residue_index_zero_based for value in pass_values})
    distance_values = sorted(
        float(value.decision.best_anchor_distance_angstrom)
        for value in values if value.decision.best_anchor_distance_angstrom is not None
    )
    anchor_failures = [
        value for value in values if value.decision.status == "FAIL_ANCHOR_DISTANCE"
        and value.decision.best_anchor_distance_angstrom is not None
    ]
    best_near_miss = min(
        anchor_failures,
        key=lambda value: (
            float(value.decision.best_anchor_distance_angstrom),
            -value.opportunity, value.decision.candidate_id,
        ),
        default=None,
    )
    best_pass = max(
        pass_values,
        key=lambda value: (
            value.opportunity * value.candidate_probability
            * max(value.decision.weighted_anchor_score, 0.0),
            -value.residue_index_zero_based, value.decision.candidate_id,
        ),
        default=None,
    )
    position_documents = []
    for position in positions:
        subset = [value for value in values if value.residue_index_zero_based == position]
        subset_status = Counter(value.decision.status for value in subset)
        subset_distances = [
            float(value.decision.best_anchor_distance_angstrom)
            for value in subset if value.decision.best_anchor_distance_angstrom is not None
        ]
        position_documents.append({
            "residue_index_zero_based": position,
            "residue_label": subset[0].residue_label,
            "candidate_count": len(subset),
            "amino_acids": sorted({value.amino_acid for value in subset}),
            "status_counts": dict(sorted(subset_status.items())),
            "coarse_geometry_pass_count": subset_status.get(PASS_STATUS, 0),
            "minimum_best_anchor_distance_angstrom": min(subset_distances) if subset_distances else None,
            "maximum_opportunity": max(value.opportunity for value in subset),
        })
    core = {
        "contract": PROFILE_CONTRACT,
        "context_id": next(iter(context_ids)),
        "sampled_position_count": len(positions),
        "sampled_candidate_count": len(values),
        "status_counts": dict(sorted(status_counts.items())),
        "coarse_geometry_pass_count": len(pass_values),
        "position_with_coarse_pass_count": len(pass_positions),
        "minimum_best_anchor_distance_angstrom": min(distance_values) if distance_values else None,
        "median_best_anchor_distance_angstrom": statistics.median(distance_values) if distance_values else None,
        "best_near_miss": ({
            "residue_index_zero_based": best_near_miss.residue_index_zero_based,
            "residue_label": best_near_miss.residue_label,
            "amino_acid": best_near_miss.amino_acid,
            "candidate_id": best_near_miss.decision.candidate_id,
            "best_anchor_distance_angstrom": best_near_miss.decision.best_anchor_distance_angstrom,
            "opportunity": best_near_miss.opportunity,
        } if best_near_miss else None),
        "best_pass": ({
            "residue_index_zero_based": best_pass.residue_index_zero_based,
            "residue_label": best_pass.residue_label,
            "amino_acid": best_pass.amino_acid,
            "candidate_id": best_pass.decision.candidate_id,
            "weighted_anchor_score": best_pass.decision.weighted_anchor_score,
            "opportunity": best_pass.opportunity,
            "candidate_probability": best_pass.candidate_probability,
        } if best_pass else None),
        "positions": position_documents,
    }
    return {**core, "profile_fingerprint": hashlib.sha256(canonical_bytes(core)).hexdigest()}
PY

    cat >"$payload/scripts/diagnostics/profile_context_rotamer_geometry.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/rotamer_library/test_geometric_profile.py" <<'PY'
from foldbindrl.rotamer_library.geometric_profile import (
    RotamerScreenObservation, summarize_observations,
)
from foldbindrl.rotamer_library.geometric_screen import (
    PASS_STATUS, SCREEN_CONTRACT, RotamerGeometricDecision,
)


def _decision(candidate, aa, status, distance, score=0.0):
    return RotamerGeometricDecision(
        SCREEN_CONTRACT, candidate, aa, status, 0, 0, 4.0, 3.0,
        1, int(status == PASS_STATUS), 0, distance, score,
        True, True, False, False, candidate,
    )


def test_profile_separates_passes_and_anchor_near_misses():
    observations = (
        RotamerScreenObservation(
            "c" * 64, 3, "4", "K", 2.0, 0.7,
            _decision("a" * 64, "K", "FAIL_ANCHOR_DISTANCE", 2.2),
        ),
        RotamerScreenObservation(
            "c" * 64, 4, "5", "R", 1.5, 0.5,
            _decision("b" * 64, "R", PASS_STATUS, 0.8, 0.6),
        ),
    )
    profile = summarize_observations(observations)
    assert profile["sampled_position_count"] == 2
    assert profile["coarse_geometry_pass_count"] == 1
    assert profile["position_with_coarse_pass_count"] == 1
    assert profile["best_near_miss"]["residue_label"] == "4"
    assert profile["best_pass"]["amino_acid"] == "R"
PY

    cat >"$payload/docs/architecture/context_wide_rotamer_geometric_profile.md" <<'MD'
# Context-wide Rotamer Geometric Profile

Stage 10J does not relax Stage 10I thresholds after one zero-hit residue. It scans every active nonterminal residue in a
selected scaffold-pose context, keeps the highest-opportunity legal amino-acid types, expands BBDep candidates, and applies
the same immutable receptor-clash, scaffold-backbone-clash, proline-ring, and typed-anchor-distance screen.

The profile separates position coverage from candidate coverage and reports the closest anchor-distance near miss. If
other positions pass, the original residue-54 result was locally unfavorable. If all active positions fail and closest
distances remain far outside the 1.0-1.8 A anchor tolerances, downstream work should revisit pose/anchor compatibility rather
than weaken physical gates. The profile is diagnostic geometry, not affinity, and does not enable production MCTS/RL.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=606\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 606
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=607\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 607
    fi
    chmod 750 "$project/scripts/diagnostics/profile_context_rotamer_geometry.py" \
        >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10J_STATUS=FAIL\nRC=608\nTEST_RC=%s\nREASON=ROTAMER_PROFILE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 608
    fi
    printf 'STAGE_10J_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nCONTEXT_WIDE_ROTAMER_PROFILE_READY=true\nACTIVE_POSITION_COVERAGE_READY=true\nANCHOR_NEAR_MISS_DIAGNOSTICS_READY=true\nTHRESHOLDS_UNCHANGED=true\nREAL_CONTEXT_WIDE_PROFILE_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nALL_512_CONTEXT_EVALUATION_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
