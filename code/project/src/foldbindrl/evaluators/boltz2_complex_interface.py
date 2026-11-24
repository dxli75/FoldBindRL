"""Observe-only geometric evidence from a hash-verified Boltz2 complex."""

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


INTERFACE_GEOMETRY_CONTRACT = "boltz2-complex-interface-geometry-v1"


class ComplexInterfaceError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class InterfaceGeometryConfig:
    contact_cutoff_angstrom: float = 5.0
    near_contact_cutoff_angstrom: float = 8.0
    severe_clash_cutoff_angstrom: float = 1.8
    receptor_chain_id: str = "A"
    binder_chain_id: str = "B"

    def validate(self) -> None:
        if not 0.0 < self.severe_clash_cutoff_angstrom \
                < self.contact_cutoff_angstrom < self.near_contact_cutoff_angstrom:
            raise ComplexInterfaceError("interface distance cutoffs are not strictly ordered")
        if len(self.receptor_chain_id) != 1 or len(self.binder_chain_id) != 1 \
                or self.receptor_chain_id == self.binder_chain_id:
            raise ComplexInterfaceError("receptor/binder chain identities are invalid")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "boltz2-interface-geometry-config-v1", **asdict(self),
        })).hexdigest()


def _residue_label(residue: Any) -> str:
    number = int(residue.id[1])
    insertion = str(residue.id[2]).strip()
    return f"{number}{insertion}"


def _polymer_residues(chain: Any) -> tuple[Any, ...]:
    return tuple(
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "} and is_aa(residue, standard=False)
    )


def _heavy_coordinates(residue: Any) -> np.ndarray:
    coordinates = []
    for atom in residue.get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if element == "H" or name.startswith("H"):
            continue
        coordinates.append(np.asarray(atom.coord, dtype=np.float64))
    if not coordinates:
        return np.empty((0, 3), dtype=np.float64)
    return np.stack(coordinates, axis=0)


def evaluate_interface_geometry(
    structure_path: str | Path,
    *,
    target_patch_residue_labels: Iterable[str],
    config: InterfaceGeometryConfig | None = None,
) -> dict[str, Any]:
    cfg = config or InterfaceGeometryConfig()
    cfg.validate()
    loaded = StructureLoader().load(structure_path)
    model = loaded.first_model
    if cfg.receptor_chain_id not in model or cfg.binder_chain_id not in model:
        raise ComplexInterfaceError("Boltz complex lacks receptor chain A or binder chain B")
    receptor = _polymer_residues(model[cfg.receptor_chain_id])
    binder = _polymer_residues(model[cfg.binder_chain_id])
    if not receptor or not binder:
        raise ComplexInterfaceError("Boltz complex receptor or binder chain is empty")
    receptor_rows = [(_residue_label(value), _heavy_coordinates(value)) for value in receptor]
    binder_rows = [(_residue_label(value), _heavy_coordinates(value)) for value in binder]
    if any(value.size == 0 for _, value in receptor_rows + binder_rows):
        raise ComplexInterfaceError("polymer residue without heavy-atom coordinates")

    contact_cutoff2 = cfg.contact_cutoff_angstrom ** 2
    near_cutoff2 = cfg.near_contact_cutoff_angstrom ** 2
    clash_cutoff2 = cfg.severe_clash_cutoff_angstrom ** 2
    minimum2 = math.inf
    contact_pairs: list[tuple[str, str]] = []
    near_pairs: list[tuple[str, str]] = []
    severe_atom_pair_count = 0
    total_atom_pair_count = 0
    for receptor_label, receptor_atoms in receptor_rows:
        for binder_label, binder_atoms in binder_rows:
            squared = np.sum(
                (receptor_atoms[:, None, :] - binder_atoms[None, :, :]) ** 2,
                axis=2,
            )
            local_minimum = float(np.min(squared))
            minimum2 = min(minimum2, local_minimum)
            total_atom_pair_count += int(squared.size)
            severe_atom_pair_count += int(np.count_nonzero(squared < clash_cutoff2))
            if local_minimum <= near_cutoff2:
                near_pairs.append((receptor_label, binder_label))
            if local_minimum <= contact_cutoff2:
                contact_pairs.append((receptor_label, binder_label))

    receptor_interface = sorted({left for left, _ in contact_pairs}, key=lambda x: (int(''.join(filter(str.isdigit, x)) or 0), x))
    binder_interface = sorted({right for _, right in contact_pairs}, key=lambda x: (int(''.join(filter(str.isdigit, x)) or 0), x))
    patch = tuple(sorted({str(value) for value in target_patch_residue_labels}))
    if not patch:
        raise ComplexInterfaceError("target patch is empty")
    receptor_labels = {label for label, _ in receptor_rows}
    missing_patch = sorted(set(patch) - receptor_labels)
    if missing_patch:
        raise ComplexInterfaceError(f"target patch residues absent from predicted receptor: {missing_patch}")
    contacted_patch = sorted(set(patch) & set(receptor_interface))
    off_patch = sorted(set(receptor_interface) - set(patch))
    pair_inventory = [f"A:{left}|B:{right}" for left, right in sorted(contact_pairs)]
    core = {
        "contract": INTERFACE_GEOMETRY_CONTRACT,
        "config_fingerprint": cfg.fingerprint,
        "receptor_chain_id": cfg.receptor_chain_id,
        "binder_chain_id": cfg.binder_chain_id,
        "receptor_residue_count": len(receptor_rows),
        "binder_residue_count": len(binder_rows),
        "target_patch_residue_count": len(patch),
        "contact_residue_pair_count": len(contact_pairs),
        "near_contact_residue_pair_count": len(near_pairs),
        "receptor_interface_residue_count": len(receptor_interface),
        "binder_interface_residue_count": len(binder_interface),
        "contacted_target_patch_residue_count": len(contacted_patch),
        "off_patch_receptor_interface_residue_count": len(off_patch),
        "target_patch_coverage": len(contacted_patch) / len(patch),
        "patch_specificity": (
            len(contacted_patch) / len(receptor_interface) if receptor_interface else 0.0
        ),
        "binder_interface_fraction": len(binder_interface) / len(binder_rows),
        "minimum_inter_chain_heavy_atom_distance_angstrom": math.sqrt(minimum2),
        "severe_inter_chain_clash_atom_pair_count": severe_atom_pair_count,
        "total_inter_chain_heavy_atom_pair_count": total_atom_pair_count,
        "target_patch_residue_labels": list(patch),
        "contacted_target_patch_residue_labels": contacted_patch,
        "off_patch_receptor_interface_residue_labels": off_patch,
        "receptor_interface_residue_labels": receptor_interface,
        "binder_interface_residue_labels": binder_interface,
        "contact_pair_inventory_sha256": hashlib.sha256(canonical(pair_inventory)).hexdigest(),
    }
    return {**core, "geometry_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
