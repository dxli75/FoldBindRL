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
