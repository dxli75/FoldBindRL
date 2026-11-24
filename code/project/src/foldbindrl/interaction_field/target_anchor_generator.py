"""Generate chemistry-aware anchor candidates from observed target side chains."""

from __future__ import annotations

from dataclasses import dataclass

from .candidates import AnchorCandidate, InteractionKind
from .geometry import GeometryError, Vector3
from .observed_conformer import AtomPoint, ObservedResidueConformer


@dataclass(frozen=True, slots=True)
class ObservedAnchorConfig:
    hydrogen_bond_offset: float = 2.8
    charge_offset: float = 3.0
    hydrophobic_offset: float = 3.8
    aromatic_offset: float = 3.8
    hydrogen_bond_distance_tolerance: float = 1.0
    charge_distance_tolerance: float = 1.5
    hydrophobic_distance_tolerance: float = 1.8
    aromatic_distance_tolerance: float = 1.5
    hydrogen_bond_angular_tolerance_degrees: float = 45.0

    def __post_init__(self) -> None:
        values = (
            self.hydrogen_bond_offset,
            self.charge_offset,
            self.hydrophobic_offset,
            self.aromatic_offset,
            self.hydrogen_bond_distance_tolerance,
            self.charge_distance_tolerance,
            self.hydrophobic_distance_tolerance,
            self.aromatic_distance_tolerance,
        )
        if any(value <= 0.0 for value in values):
            raise ValueError("anchor offsets and tolerances must be positive")
        if not 0.0 < self.hydrogen_bond_angular_tolerance_degrees <= 180.0:
            raise ValueError("hydrogen-bond angular tolerance must be in (0, 180]")


_NEGATIVE_ATOMS = {"ASP": ("OD1", "OD2"), "GLU": ("OE1", "OE2")}
_POSITIVE_ATOMS = {"LYS": ("NZ",), "ARG": ("NE", "NH1", "NH2")}
_ACCEPTOR_ATOMS = {
    "ASP": ("OD1", "OD2"), "GLU": ("OE1", "OE2"), "ASN": ("OD1",),
    "GLN": ("OE1",), "SER": ("OG",), "THR": ("OG1",), "TYR": ("OH",),
    "HIS": ("ND1", "NE2"),
}
_DONOR_ATOMS = {
    "LYS": ("NZ",), "ARG": ("NE", "NH1", "NH2"), "ASN": ("ND2",),
    "GLN": ("NE2",), "SER": ("OG",), "THR": ("OG1",), "TYR": ("OH",),
    "HIS": ("ND1", "NE2"), "TRP": ("NE1",),
}
_HYDROPHOBIC_RESIDUES = frozenset({"ALA", "VAL", "LEU", "ILE", "MET", "PHE", "TRP", "TYR"})
_AROMATIC_ATOMS = {
    "PHE": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TYR": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TRP": ("CG", "CD1", "CD2", "NE1", "CE2", "CE3", "CZ2", "CZ3", "CH2"),
    "HIS": ("CG", "ND1", "CD2", "CE1", "NE2"),
}


def _direction(ca: Vector3, point: Vector3) -> Vector3 | None:
    try:
        return (point - ca).normalized()
    except GeometryError:
        return None


def _centroid(atoms: tuple[AtomPoint, ...], names: tuple[str, ...] | None = None) -> Vector3 | None:
    selected = tuple(atom for atom in atoms if names is None or atom.name in names)
    if not selected:
        return None
    total = Vector3(0.0, 0.0, 0.0)
    for atom in selected:
        total = total + atom.position
    return total.scale(1.0 / len(selected))


class ObservedAnchorGenerator:
    """Map observed side-chain chemistry to ideal binder-partner opportunity points."""

    def __init__(self, config: ObservedAnchorConfig | None = None) -> None:
        self.config = config or ObservedAnchorConfig()

    def _atom_candidates(
        self,
        conformer: ObservedResidueConformer,
        atom_names: tuple[str, ...],
        *,
        kind: InteractionKind,
        partners: tuple[str, ...],
        offset: float,
        tolerance: float,
        directional: bool,
        weight: float,
    ) -> list[AnchorCandidate]:
        candidates: list[AnchorCandidate] = []
        for atom_name in atom_names:
            atom = conformer.atom(atom_name)
            if atom is None:
                continue
            outward = _direction(conformer.ca_position, atom.position)
            if outward is None:
                continue
            candidates.append(
                AnchorCandidate(
                    interaction_kind=kind,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=partners,
                    position=atom.position + outward.scale(offset),
                    direction=outward.scale(-1.0) if directional else None,
                    weight=weight,
                    distance_tolerance=tolerance,
                    angular_tolerance_degrees=(
                        self.config.hydrogen_bond_angular_tolerance_degrees if directional else None
                    ),
                    source="observed-sidechain-v1",
                )
            )
        return candidates

    def generate(self, conformer: ObservedResidueConformer) -> tuple[AnchorCandidate, ...]:
        residue = conformer.residue_name
        result: list[AnchorCandidate] = []
        if residue in _NEGATIVE_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _NEGATIVE_ATOMS[residue], kind=InteractionKind.NEGATIVE_CHARGE,
                partners=("H", "K", "R"), offset=self.config.charge_offset,
                tolerance=self.config.charge_distance_tolerance, directional=False, weight=1.5,
            ))
        if residue in _POSITIVE_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _POSITIVE_ATOMS[residue], kind=InteractionKind.POSITIVE_CHARGE,
                partners=("D", "E"), offset=self.config.charge_offset,
                tolerance=self.config.charge_distance_tolerance, directional=False, weight=1.5,
            ))
        if residue in _ACCEPTOR_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _ACCEPTOR_ATOMS[residue], kind=InteractionKind.HYDROGEN_BOND_ACCEPTOR,
                partners=("H", "K", "N", "Q", "R", "S", "T", "W", "Y"),
                offset=self.config.hydrogen_bond_offset,
                tolerance=self.config.hydrogen_bond_distance_tolerance, directional=True, weight=1.0,
            ))
        if residue in _DONOR_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _DONOR_ATOMS[residue], kind=InteractionKind.HYDROGEN_BOND_DONOR,
                partners=("D", "E", "H", "N", "Q", "S", "T", "Y"),
                offset=self.config.hydrogen_bond_offset,
                tolerance=self.config.hydrogen_bond_distance_tolerance, directional=True, weight=1.0,
            ))
        if residue in _HYDROPHOBIC_RESIDUES:
            center = _centroid(conformer.sidechain_heavy_atoms)
            outward = _direction(conformer.ca_position, center) if center else None
            if center is not None and outward is not None:
                result.append(AnchorCandidate(
                    interaction_kind=InteractionKind.HYDROPHOBIC,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=("A", "F", "I", "L", "M", "V", "W", "Y"),
                    position=center + outward.scale(self.config.hydrophobic_offset), direction=None,
                    weight=0.8, distance_tolerance=self.config.hydrophobic_distance_tolerance,
                    angular_tolerance_degrees=None, source="observed-sidechain-v1",
                ))
        if residue in _AROMATIC_ATOMS:
            center = _centroid(conformer.sidechain_heavy_atoms, _AROMATIC_ATOMS[residue])
            outward = _direction(conformer.ca_position, center) if center else None
            if center is not None and outward is not None:
                result.append(AnchorCandidate(
                    interaction_kind=InteractionKind.AROMATIC,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=("F", "H", "W", "Y"),
                    position=center + outward.scale(self.config.aromatic_offset), direction=None,
                    weight=1.0, distance_tolerance=self.config.aromatic_distance_tolerance,
                    angular_tolerance_degrees=None, source="observed-sidechain-v1",
                ))
        return tuple(sorted(result, key=lambda candidate: candidate.candidate_id))
