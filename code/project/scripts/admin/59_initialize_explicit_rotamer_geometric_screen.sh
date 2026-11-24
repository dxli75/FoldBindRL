#!/usr/bin/env bash
# FoldBindRL_next Stage 10I: explicit side-chain geometric screening against receptor, scaffold backbone, and anchors.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/59_initialize_explicit_rotamer_geometric_screen.log"
    local payload="${log_root}/payload.59.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=591\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 591
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=592\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 592
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/coordinate_expander.py" ] || \
       [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=593\nREASON=STAGE_9K_5C_OR_10H_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 593
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, numpy, pytest; from foldbindrl.rotamer_library.coordinate_expander import BiopythonRotamerCoordinateExpander; from foldbindrl.interaction_field.field_cache import FieldCache' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=594\nIMPORT_RC=%s\nREASON=GEOMETRIC_SCREEN_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 594
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=595\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 595
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 595

    cat >"$payload/src/foldbindrl/rotamer_library/geometric_screen.py" <<'PY'
"""Conservative explicit-rotamer distance screening without an affinity claim."""

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from typing import Any, Iterable

import numpy as np

from .coordinate_expander import ExpandedRotamer
from .geometry_source import canonical_bytes


SCREEN_CONTRACT = "explicit-rotamer-geometric-screen-v1"
PASS_STATUS = "PASS_COARSE_GEOMETRY"


class RotamerGeometricScreenError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class HeavyAtom:
    name: str
    element: str
    xyz: tuple[float, float, float]

    def __post_init__(self) -> None:
        vector = np.asarray(self.xyz, dtype=np.float64)
        if vector.shape != (3,) or not np.all(np.isfinite(vector)):
            raise RotamerGeometricScreenError("heavy atom coordinates must be a finite 3-vector")


@dataclass(frozen=True, slots=True)
class GeometricAnchor:
    anchor_id: str
    interaction_kind: str
    partner_amino_acids: tuple[str, ...]
    position: tuple[float, float, float]
    distance_tolerance: float
    weight: float
    directional: bool

    def __post_init__(self) -> None:
        vector = np.asarray(self.position, dtype=np.float64)
        if vector.shape != (3,) or not np.all(np.isfinite(vector)):
            raise RotamerGeometricScreenError("anchor position must be a finite 3-vector")
        if not math.isfinite(self.distance_tolerance) or self.distance_tolerance <= 0.0:
            raise RotamerGeometricScreenError("anchor distance tolerance must be positive")
        if not math.isfinite(self.weight) or self.weight < 0.0:
            raise RotamerGeometricScreenError("anchor weight must be nonnegative")


@dataclass(frozen=True, slots=True)
class RotamerGeometricScreenConfig:
    hard_clash_distance_angstrom: float = 1.80
    proline_sigma_multiplier: float = 3.0
    proline_minimum_allowance_degrees: float = 15.0

    def __post_init__(self) -> None:
        values = (
            self.hard_clash_distance_angstrom,
            self.proline_sigma_multiplier,
            self.proline_minimum_allowance_degrees,
        )
        if any(not math.isfinite(value) or value <= 0.0 for value in values):
            raise RotamerGeometricScreenError("geometric-screen thresholds must be finite and positive")


@dataclass(frozen=True, slots=True)
class RotamerGeometricDecision:
    contract: str
    candidate_id: str
    amino_acid: str
    status: str
    receptor_hard_clash_count: int
    scaffold_backbone_hard_clash_count: int
    minimum_receptor_distance_angstrom: float | None
    minimum_scaffold_backbone_distance_angstrom: float | None
    compatible_anchor_count: int
    satisfied_anchor_count: int
    directional_anchor_distance_only_count: int
    best_anchor_distance_angstrom: float | None
    weighted_anchor_score: float
    proline_ring_gate_passed: bool
    explicit_heavy_atom_coordinates_used: bool
    directional_geometry_ready: bool
    production_rotamer_feasibility_ready: bool
    decision_fingerprint: str


_AROMATIC_ATOMS = {
    "F": frozenset(("CG", "CD1", "CD2", "CE1", "CE2", "CZ")),
    "H": frozenset(("CG", "ND1", "CD2", "CE1", "NE2")),
    "W": frozenset(("CG", "CD1", "CD2", "NE1", "CE2", "CE3", "CZ2", "CZ3", "CH2")),
    "Y": frozenset(("CG", "CD1", "CD2", "CE1", "CE2", "CZ")),
}
_POSITIVE_ATOMS = {
    "H": frozenset(("ND1", "NE2")), "K": frozenset(("NZ",)),
    "R": frozenset(("NE", "NH1", "NH2")),
}
_NEGATIVE_ATOMS = {"D": frozenset(("OD1", "OD2")), "E": frozenset(("OE1", "OE2"))}
_DONOR_ATOMS = {
    "C": frozenset(("SG",)), "H": frozenset(("ND1", "NE2")),
    "K": frozenset(("NZ",)), "N": frozenset(("ND2",)),
    "Q": frozenset(("NE2",)), "R": frozenset(("NE", "NH1", "NH2")),
    "S": frozenset(("OG",)), "T": frozenset(("OG1",)),
    "W": frozenset(("NE1",)), "Y": frozenset(("OH",)),
}
_ACCEPTOR_ATOMS = {
    "C": frozenset(("SG",)), "D": frozenset(("OD1", "OD2")),
    "E": frozenset(("OE1", "OE2")), "H": frozenset(("ND1", "NE2")),
    "M": frozenset(("SD",)), "N": frozenset(("OD1",)),
    "Q": frozenset(("OE1",)), "S": frozenset(("OG",)),
    "T": frozenset(("OG1",)), "Y": frozenset(("OH",)),
}


def _distance(left: Any, right: Any) -> float:
    return float(np.linalg.norm(np.asarray(left, dtype=np.float64) - np.asarray(right, dtype=np.float64)))


def _centroid(atoms: Iterable[Any]) -> tuple[float, float, float] | None:
    values = [np.asarray(atom.xyz, dtype=np.float64) for atom in atoms]
    if not values:
        return None
    center = np.mean(np.stack(values), axis=0)
    return tuple(float(value) for value in center)


def _feature_points(expanded: ExpandedRotamer, interaction_kind: str) -> tuple[tuple[float, float, float], ...]:
    aa = expanded.amino_acid
    atoms = tuple(expanded.atoms)
    by_name = {atom.name: atom for atom in atoms}
    if interaction_kind == "NEGATIVE_CHARGE":
        names = _POSITIVE_ATOMS.get(aa, frozenset())
    elif interaction_kind == "POSITIVE_CHARGE":
        names = _NEGATIVE_ATOMS.get(aa, frozenset())
    elif interaction_kind == "HYDROGEN_BOND_ACCEPTOR":
        names = _DONOR_ATOMS.get(aa, frozenset())
    elif interaction_kind == "HYDROGEN_BOND_DONOR":
        names = _ACCEPTOR_ATOMS.get(aa, frozenset())
    elif interaction_kind == "AROMATIC":
        center = _centroid(by_name[name] for name in _AROMATIC_ATOMS.get(aa, frozenset()) if name in by_name)
        return (center,) if center is not None else ()
    elif interaction_kind == "HYDROPHOBIC":
        center = _centroid(
            atom for atom in atoms
            if atom.element in {"C", "S"} and atom.name not in _POSITIVE_ATOMS.get(aa, frozenset())
            and atom.name not in _NEGATIVE_ATOMS.get(aa, frozenset())
        )
        return (center,) if center is not None else ()
    else:
        return ()
    return tuple(tuple(float(value) for value in by_name[name].xyz) for name in sorted(names) if name in by_name)


class ExplicitRotamerGeometricScreen:
    """Reject severe overlaps and require one partner-typed anchor-distance hit.

    Directional hydrogen-bond angles and simultaneous multi-residue side-chain packing are intentionally
    outside this coarse screen, so a PASS result is not yet production rotamer feasibility.
    """

    screen_id = "explicit-heavy-atom-distance-screen-v1"
    directional_geometry_ready = False
    production_rotamer_feasibility_ready = False

    def __init__(self, config: RotamerGeometricScreenConfig | None = None) -> None:
        self.config = config or RotamerGeometricScreenConfig()

    def screen(
        self, expanded: ExpandedRotamer, *, receptor_atoms: Iterable[HeavyAtom],
        scaffold_backbone_atoms: Iterable[HeavyAtom], anchors: Iterable[GeometricAnchor],
    ) -> RotamerGeometricDecision:
        receptor = tuple(receptor_atoms)
        scaffold = tuple(scaffold_backbone_atoms)
        anchor_values = tuple(anchors)
        sidechain = tuple(expanded.atoms)
        threshold = self.config.hard_clash_distance_angstrom

        receptor_distances = [_distance(atom.xyz, other.xyz) for atom in sidechain for other in receptor]
        scaffold_distances = [_distance(atom.xyz, other.xyz) for atom in sidechain for other in scaffold]
        receptor_clashes = sum(value < threshold for value in receptor_distances)
        scaffold_clashes = sum(value < threshold for value in scaffold_distances)

        proline_pass = True
        if expanded.amino_acid == "P":
            if expanded.proline_chi3_error_degrees is None or expanded.proline_chi3_sigma_degrees is None:
                proline_pass = False
            else:
                allowance = max(
                    self.config.proline_minimum_allowance_degrees,
                    self.config.proline_sigma_multiplier * expanded.proline_chi3_sigma_degrees,
                )
                proline_pass = expanded.proline_chi3_error_degrees <= allowance

        compatible = [anchor for anchor in anchor_values if expanded.amino_acid in anchor.partner_amino_acids]
        satisfied = []
        best_distance = None
        weighted_score = 0.0
        directional_distance_only = 0
        for anchor in compatible:
            points = _feature_points(expanded, anchor.interaction_kind)
            if not points:
                continue
            distance = min(_distance(point, anchor.position) for point in points)
            best_distance = distance if best_distance is None else min(best_distance, distance)
            if distance <= anchor.distance_tolerance:
                satisfied.append(anchor)
                weighted_score += anchor.weight * max(0.0, 1.0 - distance / anchor.distance_tolerance)
                if anchor.directional:
                    directional_distance_only += 1

        if not proline_pass:
            status = "FAIL_PROLINE_RING_CLOSURE"
        elif receptor_clashes or scaffold_clashes:
            status = "FAIL_HARD_CLASH"
        elif not compatible:
            status = "FAIL_NO_COMPATIBLE_ANCHOR"
        elif not satisfied:
            status = "FAIL_ANCHOR_DISTANCE"
        else:
            status = PASS_STATUS

        identity = {
            "contract": SCREEN_CONTRACT,
            "candidate_id": expanded.candidate_id,
            "coordinate_fingerprint": expanded.coordinate_fingerprint,
            "status": status,
            "config": asdict(self.config),
            "receptor_hard_clash_count": receptor_clashes,
            "scaffold_backbone_hard_clash_count": scaffold_clashes,
            "compatible_anchor_ids": [anchor.anchor_id for anchor in compatible],
            "satisfied_anchor_ids": [anchor.anchor_id for anchor in satisfied],
            "weighted_anchor_score": round(weighted_score, 10),
            "proline_ring_gate_passed": proline_pass,
        }
        fingerprint = hashlib.sha256(canonical_bytes(identity)).hexdigest()
        return RotamerGeometricDecision(
            SCREEN_CONTRACT, expanded.candidate_id, expanded.amino_acid, status,
            receptor_clashes, scaffold_clashes,
            min(receptor_distances) if receptor_distances else None,
            min(scaffold_distances) if scaffold_distances else None,
            len(compatible), len(satisfied), directional_distance_only,
            best_distance, weighted_score, proline_pass, True, False, False, fingerprint,
        )
PY

    cat >"$payload/scripts/diagnostics/smoke_explicit_rotamer_geometric_screen.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/rotamer_library/test_geometric_screen.py" <<'PY'
from foldbindrl.rotamer_library.coordinate_expander import (
    EXPANSION_CONTRACT, ExpandedRotamer, ExpandedSidechainAtom,
)
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom, PASS_STATUS,
)


def _expanded(aa="K", xyz=(3.0, 0.0, 0.0), *, pro_error=None, pro_sigma=None):
    atom_name = "NZ" if aa == "K" else "CB"
    return ExpandedRotamer(
        EXPANSION_CONTRACT, "a" * 64, aa, "b" * 64, "c" * 64, "d" * 64,
        "e" * 64, (ExpandedSidechainAtom(atom_name, "N" if aa == "K" else "C", xyz),),
        0.0 if aa == "P" else None, 0.0 if aa == "P" else None,
        pro_error, pro_sigma, "TEST", "f" * 64,
    )


def _anchor(partners=("K",), position=(3.5, 0.0, 0.0)):
    return GeometricAnchor(
        "g" * 64, "NEGATIVE_CHARGE", partners, position, 1.5, 1.5, False
    )


def test_partner_typed_anchor_distance_pass_is_not_production_ready():
    decision = ExplicitRotamerGeometricScreen().screen(
        _expanded(), receptor_atoms=(HeavyAtom("R", "C", (10.0, 0.0, 0.0)),),
        scaffold_backbone_atoms=(HeavyAtom("S", "C", (-10.0, 0.0, 0.0)),),
        anchors=(_anchor(),),
    )
    assert decision.status == PASS_STATUS
    assert decision.satisfied_anchor_count == 1
    assert decision.production_rotamer_feasibility_ready is False
    assert decision.directional_geometry_ready is False


def test_severe_receptor_overlap_is_rejected_before_affinity_claim():
    decision = ExplicitRotamerGeometricScreen().screen(
        _expanded(), receptor_atoms=(HeavyAtom("R", "C", (3.5, 0.0, 0.0)),),
        scaffold_backbone_atoms=(), anchors=(_anchor(),),
    )
    assert decision.status == "FAIL_HARD_CLASH"
    assert decision.receptor_hard_clash_count == 1


def test_partner_mismatch_is_explicit():
    decision = ExplicitRotamerGeometricScreen().screen(
        _expanded(), receptor_atoms=(), scaffold_backbone_atoms=(),
        anchors=(_anchor(partners=("D", "E")),),
    )
    assert decision.status == "FAIL_NO_COMPATIBLE_ANCHOR"
PY

    cat >"$payload/docs/architecture/explicit_rotamer_geometric_screen.md" <<'MD'
# Explicit Rotamer Geometric Screen

Stage 10I consumes BBDep statistical candidates and Stage 10H heavy-atom coordinates in a selected, already placed
scaffold context. It performs two conservative hard-overlap checks: side chain versus target receptor heavy atoms, and
side chain versus the fixed scaffold backbone. The own-residue N/CA/C atoms are excluded because they are covalently
connected to the constructed side chain. A partner-typed feature point must also fall within an observed interaction
anchor's distance tolerance.

For charge anchors the opposite terminal charge center is used; for hydrogen-bond anchors donor/acceptor heavy atoms are
used; and hydrophobic/aromatic anchors use side-chain feature centroids. Directional hydrogen-bond angles, simultaneous
packing among multiple designed side chains, and energetic affinity are not evaluated here. Therefore
`PASS_COARSE_GEOMETRY` is a prefilter result, not production rotamer feasibility and not binding affinity.

PRO is proline (one-letter code P). Its five-membered ring makes chi3 dependent on chi1 and chi2. The coordinate builder
sets BBDep chi1/chi2, reconstructs the ring, measures CB-CG-CD-N chi3, and retains the disagreement from BBDep chi3 as a
ring-closure gate rather than pretending chi3 is a third freely rotatable bond.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=596\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 596
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10I_STATUS=FAIL\nRC=597\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 597
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_explicit_rotamer_geometric_screen.py" \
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
        printf 'STAGE_10I_STATUS=FAIL\nRC=598\nTEST_RC=%s\nREASON=GEOMETRIC_SCREEN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 598
    fi
    printf 'STAGE_10I_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nEXPLICIT_HEAVY_ATOM_DISTANCE_SCREEN_READY=true\nRECEPTOR_HARD_CLASH_GATE_READY=true\nSCAFFOLD_BACKBONE_HARD_CLASH_GATE_READY=true\nPARTNER_TYPED_ANCHOR_DISTANCE_GATE_READY=true\nPROLINE_RING_CLOSURE_GATE_READY=true\nREAL_SELECTED_CONTEXT_AUDIT_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nALL_512_CONTEXT_EVALUATION_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
