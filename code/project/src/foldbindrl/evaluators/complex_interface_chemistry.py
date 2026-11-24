"""Observed heavy-atom chemistry across a predicted protein-protein interface."""

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterable

import numpy as np
from Bio.PDB.Polypeptide import is_aa

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.input.structure_loader import StructureLoader


CHEMISTRY_CONTRACT = "boltz2-observed-interface-chemistry-v1"


class InterfaceChemistryError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class InterfaceChemistryConfig:
    contact_cutoff_angstrom: float = 5.0
    hydrogen_bond_distance_maximum: float = 3.5
    hydrogen_bond_base_angle_minimum_degrees: float = 90.0
    salt_bridge_distance_maximum: float = 4.0
    hydrophobic_distance_maximum: float = 4.5
    aromatic_centroid_distance_maximum: float = 6.0
    aromatic_parallel_angle_maximum_degrees: float = 30.0
    aromatic_t_angle_minimum_degrees: float = 60.0
    receptor_chain_id: str = "A"
    binder_chain_id: str = "B"

    def validate(self) -> None:
        distances = (
            self.hydrogen_bond_distance_maximum, self.salt_bridge_distance_maximum,
            self.hydrophobic_distance_maximum, self.contact_cutoff_angstrom,
            self.aromatic_centroid_distance_maximum,
        )
        if any(value <= 0.0 for value in distances):
            raise InterfaceChemistryError("chemistry distances must be positive")
        if not 0.0 <= self.hydrogen_bond_base_angle_minimum_degrees <= 180.0 \
                or not 0.0 <= self.aromatic_parallel_angle_maximum_degrees <= 90.0 \
                or not 0.0 <= self.aromatic_t_angle_minimum_degrees <= 90.0:
            raise InterfaceChemistryError("chemistry angles are invalid")
        if self.receptor_chain_id == self.binder_chain_id:
            raise InterfaceChemistryError("receptor and binder chain identities must differ")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "observed-interface-chemistry-config-v1", **asdict(self),
        })).hexdigest()


_DONOR_BASES = {
    "ARG": {"NE": "CD", "NH1": "CZ", "NH2": "CZ"},
    "ASN": {"ND2": "CG"}, "GLN": {"NE2": "CD"},
    "HIS": {"ND1": "CG", "NE2": "CD2"}, "LYS": {"NZ": "CE"},
    "SER": {"OG": "CB"}, "THR": {"OG1": "CB"}, "TRP": {"NE1": "CD1"},
    "TYR": {"OH": "CZ"}, "CYS": {"SG": "CB"},
}
_ACCEPTORS = {
    "ASP": {"OD1", "OD2"}, "GLU": {"OE1", "OE2"},
    "ASN": {"OD1"}, "GLN": {"OE1"}, "HIS": {"ND1", "NE2"},
    "SER": {"OG"}, "THR": {"OG1"}, "TYR": {"OH"}, "CYS": {"SG"},
}
_POSITIVE = {"ARG": {"NE", "NH1", "NH2"}, "LYS": {"NZ"}}
_NEGATIVE = {"ASP": {"OD1", "OD2"}, "GLU": {"OE1", "OE2"}}
_HYDROPHOBIC = {"ALA", "VAL", "LEU", "ILE", "MET", "PHE", "TRP", "TYR", "CYS"}
_AROMATIC_RINGS = {
    "PHE": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TYR": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TRP": ("CD2", "CE2", "CE3", "CZ2", "CZ3", "CH2"),
    "HIS": ("CG", "ND1", "CD2", "CE1", "NE2"),
}
_BACKBONE = {"N", "CA", "C", "O", "OXT"}


def _label(residue: Any) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _residues(chain: Any) -> tuple[Any, ...]:
    return tuple(
        value for value in chain
        if str(value.id[0]).strip() in {"", " "} and is_aa(value, standard=False)
    )


def _coord(atom: Any) -> np.ndarray:
    return np.asarray(atom.coord, dtype=np.float64)


def _distance(left: Any, right: Any) -> float:
    return float(np.linalg.norm(_coord(left) - _coord(right)))


def _heavy_atoms(residue: Any, *, sidechain_only: bool = False) -> tuple[Any, ...]:
    values = []
    for atom in residue.get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if element == "H" or name.startswith("H") or (sidechain_only and name in _BACKBONE):
            continue
        values.append(atom)
    return tuple(values)


def _minimum_residue_distance(left: Any, right: Any) -> float:
    left_atoms, right_atoms = _heavy_atoms(left), _heavy_atoms(right)
    if not left_atoms or not right_atoms:
        return math.inf
    return min(_distance(a, b) for a in left_atoms for b in right_atoms)


def _angle(base: Any, donor: Any, acceptor: Any) -> float:
    first = _coord(base) - _coord(donor)
    second = _coord(acceptor) - _coord(donor)
    denominator = float(np.linalg.norm(first) * np.linalg.norm(second))
    if denominator == 0.0:
        return 0.0
    cosine = float(np.clip(np.dot(first, second) / denominator, -1.0, 1.0))
    return math.degrees(math.acos(cosine))


def _donors(residue: Any):
    name = str(residue.resname).strip().upper()
    mapping = dict(_DONOR_BASES.get(name, {}))
    if name != "PRO" and "N" in residue and "CA" in residue:
        mapping["N"] = "CA"
    for donor_name, base_name in mapping.items():
        if donor_name in residue and base_name in residue:
            yield residue[donor_name], residue[base_name]


def _acceptors(residue: Any):
    name = str(residue.resname).strip().upper()
    names = set(_ACCEPTORS.get(name, set()))
    names.update(value for value in ("O", "OXT") if value in residue)
    for atom_name in sorted(names):
        if atom_name in residue:
            yield residue[atom_name]


def _charge_atoms(residue: Any, table):
    name = str(residue.resname).strip().upper()
    return tuple(residue[value] for value in table.get(name, set()) if value in residue)


def _ring(residue: Any):
    names = _AROMATIC_RINGS.get(str(residue.resname).strip().upper())
    if not names or any(value not in residue for value in names):
        return None
    points = np.stack([_coord(residue[value]) for value in names])
    centroid = np.mean(points, axis=0)
    _, _, vectors = np.linalg.svd(points - centroid, full_matrices=False)
    normal = vectors[-1]
    return centroid, normal


def evaluate_interface_chemistry(
    structure_path: str | Path,
    *,
    target_patch_residue_labels: Iterable[str],
    config: InterfaceChemistryConfig | None = None,
) -> dict[str, Any]:
    cfg = config or InterfaceChemistryConfig()
    cfg.validate()
    loaded = StructureLoader().load(structure_path)
    model = loaded.first_model
    if cfg.receptor_chain_id not in model or cfg.binder_chain_id not in model:
        raise InterfaceChemistryError("predicted complex lacks receptor A or binder B")
    receptor = _residues(model[cfg.receptor_chain_id])
    binder = _residues(model[cfg.binder_chain_id])
    patch = {str(value) for value in target_patch_residue_labels}
    if not receptor or not binder or not patch:
        raise InterfaceChemistryError("receptor, binder, or target patch is empty")

    contacts = {
        (_label(left), _label(right)) for left in receptor for right in binder
        if _minimum_residue_distance(left, right) <= cfg.contact_cutoff_angstrom
    }
    interactions: list[dict[str, Any]] = []

    def add(kind, left_residue, right_residue, left_atom=None, right_atom=None, **metrics):
        interactions.append({
            "kind": kind,
            "receptor_residue_label": _label(left_residue),
            "receptor_residue_name": str(left_residue.resname).strip().upper(),
            "binder_residue_label": _label(right_residue),
            "binder_residue_name": str(right_residue.resname).strip().upper(),
            "receptor_atom": str(left_atom.name).strip() if left_atom is not None else None,
            "binder_atom": str(right_atom.name).strip() if right_atom is not None else None,
            **metrics,
        })

    for left in receptor:
        for right in binder:
            pair = (_label(left), _label(right))
            if pair not in contacts:
                continue
            for donor, base in _donors(left):
                for acceptor in _acceptors(right):
                    distance = _distance(donor, acceptor)
                    angle = _angle(base, donor, acceptor)
                    if distance <= cfg.hydrogen_bond_distance_maximum \
                            and angle >= cfg.hydrogen_bond_base_angle_minimum_degrees:
                        add("HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE", left, right, donor, acceptor,
                            donor_chain="RECEPTOR", distance_angstrom=distance,
                            donor_base_angle_degrees=angle)
            for donor, base in _donors(right):
                for acceptor in _acceptors(left):
                    distance = _distance(donor, acceptor)
                    angle = _angle(base, donor, acceptor)
                    if distance <= cfg.hydrogen_bond_distance_maximum \
                            and angle >= cfg.hydrogen_bond_base_angle_minimum_degrees:
                        add("HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE", left, right, acceptor, donor,
                            donor_chain="BINDER", distance_angstrom=distance,
                            donor_base_angle_degrees=angle)
            charge_pairs = (
                (_charge_atoms(left, _POSITIVE), _charge_atoms(right, _NEGATIVE)),
                (_charge_atoms(left, _NEGATIVE), _charge_atoms(right, _POSITIVE)),
            )
            if any(_distance(a, b) <= cfg.salt_bridge_distance_maximum
                   for left_atoms, right_atoms in charge_pairs for a in left_atoms for b in right_atoms):
                add("SALT_BRIDGE_CANDIDATE", left, right)
            left_name, right_name = str(left.resname).strip().upper(), str(right.resname).strip().upper()
            if left_name in _HYDROPHOBIC and right_name in _HYDROPHOBIC:
                left_atoms = tuple(a for a in _heavy_atoms(left, sidechain_only=True)
                                   if str(getattr(a, "element", "")).strip().upper() in {"C", "S"})
                right_atoms = tuple(a for a in _heavy_atoms(right, sidechain_only=True)
                                    if str(getattr(a, "element", "")).strip().upper() in {"C", "S"})
                if any(_distance(a, b) <= cfg.hydrophobic_distance_maximum
                       for a in left_atoms for b in right_atoms):
                    add("HYDROPHOBIC_CONTACT", left, right)
            left_ring, right_ring = _ring(left), _ring(right)
            if left_ring is not None and right_ring is not None:
                centroid_distance = float(np.linalg.norm(left_ring[0] - right_ring[0]))
                cosine = float(np.clip(abs(np.dot(left_ring[1], right_ring[1])), 0.0, 1.0))
                plane_angle = math.degrees(math.acos(cosine))
                orientation = None
                if plane_angle <= cfg.aromatic_parallel_angle_maximum_degrees:
                    orientation = "PARALLEL_LIKE"
                elif plane_angle >= cfg.aromatic_t_angle_minimum_degrees:
                    orientation = "T_LIKE"
                if centroid_distance <= cfg.aromatic_centroid_distance_maximum and orientation:
                    add("AROMATIC_CONTACT", left, right,
                        centroid_distance_angstrom=centroid_distance,
                        plane_angle_degrees=plane_angle, orientation=orientation)

    supported_pairs = sorted({
        (value["receptor_residue_label"], value["binder_residue_label"])
        for value in interactions
    })
    patch_supported = sorted({left for left, _ in supported_pairs if left in patch})
    kinds = {value["kind"] for value in interactions}
    kind_counts = {kind: sum(value["kind"] == kind for value in interactions) for kind in sorted(kinds)}
    core = {
        "contract": CHEMISTRY_CONTRACT,
        "config_fingerprint": cfg.fingerprint,
        "contact_residue_pair_count": len(contacts),
        "chemically_supported_residue_pair_count": len(supported_pairs),
        "chemical_support_fraction": len(supported_pairs) / len(contacts) if contacts else 0.0,
        "interaction_kind_count": len(kinds),
        "interaction_kind_counts": kind_counts,
        "interaction_record_count": len(interactions),
        "target_patch_chemically_supported_residue_count": len(patch_supported),
        "target_patch_chemical_coverage": len(patch_supported) / len(patch),
        "target_patch_chemically_supported_residue_labels": patch_supported,
        "interaction_inventory": interactions,
        "interaction_inventory_sha256": hashlib.sha256(canonical(interactions)).hexdigest(),
        "hydrogen_bond_semantics": "HEAVY_ATOM_DONOR_BASE_DIRECTIONAL_CANDIDATE_WITHOUT_EXPLICIT_HYDROGEN",
        "score_is_affinity": False,
    }
    return {**core, "chemistry_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
