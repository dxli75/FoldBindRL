"""Provenance audit for the installed Biopython internal-coordinate geometry source."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

import Bio
import numpy as np
from Bio.PDB import PICIO, ic_data, internal_coords
from Bio.PDB.PICIO import read_PIC_seq
from Bio.Seq import Seq
from Bio.SeqRecord import SeqRecord

from .contract import CHI_COUNTS, SIDECHAIN_HEAVY_ATOMS


GEOMETRY_SOURCE_CONTRACT = "biopython-sidechain-geometry-source-audit-v1"
REFERENCE_SEQUENCE = "GAVLIMFPSTCNQYWDEHKR"
FLEXIBLE_AMINO_ACIDS = frozenset(CHI_COUNTS)


class GeometrySourceError(ValueError):
    pass


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), allow_nan=False
    ).encode("utf-8") + b"\n"


@dataclass(frozen=True, slots=True)
class SidechainGeometrySourceAudit:
    contract: str
    biopython_version: str
    numpy_version: str
    biopython_package_root: str
    source_files: dict[str, str]
    source_file_sha256: dict[str, str]
    ic_sidechain_residue_count: int
    hedra_default_count: int
    dihedra_primary_default_count: int
    reference_sequence: str
    reconstructed_residue_count: int
    reconstructed_atom_counts: dict[str, int]
    independent_chi_counts: dict[str, int]
    coordinate_inventory_sha256: str
    all_20_residue_default_geometry_ready: bool
    independent_chi_injection_ready: bool
    bbdep_proline_chi3_policy: str
    scaffold_frame_projection_ready: bool
    production_coordinate_expansion_ready: bool
    rotamer_feasibility_ready: bool
    audit_fingerprint: str


class BiopythonGeometrySourceAuditor:
    """Audit installed source files and default heavy-atom reconstruction without claiming feasibility."""

    def audit(self) -> SidechainGeometrySourceAudit:
        package_root = Path(Bio.__file__).resolve().parent
        source_modules = {
            "ic_data": Path(ic_data.__file__).resolve(),
            "internal_coords": Path(internal_coords.__file__).resolve(),
            "PICIO": Path(PICIO.__file__).resolve(),
        }
        for name, path in source_modules.items():
            if not path.is_file() or not path.is_relative_to(package_root):
                raise GeometrySourceError(f"Biopython geometry source is absent or outside package: {name}")
        sidechains = getattr(ic_data, "ic_data_sidechains", None)
        hedra_defaults = getattr(ic_data, "hedra_defaults", None)
        dihedra_defaults = getattr(ic_data, "dihedra_primary_defaults", None)
        if not isinstance(sidechains, dict) or not FLEXIBLE_AMINO_ACIDS.issubset(sidechains):
            missing = sorted(FLEXIBLE_AMINO_ACIDS - set(sidechains or {}))
            raise GeometrySourceError(f"Biopython side-chain definitions lack residues: {missing}")
        if not isinstance(hedra_defaults, dict) or not hedra_defaults:
            raise GeometrySourceError("Biopython hedra defaults are absent")
        if not isinstance(dihedra_defaults, dict) or not dihedra_defaults:
            raise GeometrySourceError("Biopython primary dihedral defaults are absent")

        structure = read_PIC_seq(SeqRecord(Seq(REFERENCE_SEQUENCE), id="FOLDBINDRL_GEOMETRY_AUDIT"))
        residues = list(structure.get_residues())
        if len(residues) != len(REFERENCE_SEQUENCE):
            raise GeometrySourceError("default PIC reconstruction residue count mismatch")
        independent_counts = {}
        for amino_acid, residue in zip(REFERENCE_SEQUENCE, residues):
            residue_ic = getattr(residue, "internal_coord", None)
            if residue_ic is None:
                raise GeometrySourceError(f"internal-coordinate residue missing for {amino_acid}")
            chi_count = CHI_COUNTS.get(amino_acid, 0)
            independent_counts[amino_acid] = chi_count
            for chi_index in range(1, chi_count + 1):
                angle_name = f"chi{chi_index}"
                if residue_ic.pick_angle(angle_name) is None:
                    raise GeometrySourceError(f"Biopython lacks {angle_name} for {amino_acid}")
                residue_ic.set_angle(angle_name, 60.0, overlap=True)
        structure.internal_to_atom_coordinates()

        expected_inventory = {
            "A": {"CB"}, "G": set(),
            **{amino_acid: set(atoms) for amino_acid, atoms in SIDECHAIN_HEAVY_ATOMS.items()},
        }
        reconstructed_counts = {}
        coordinate_inventory = []
        for amino_acid, residue in zip(REFERENCE_SEQUENCE, residues):
            observed = {atom.get_name(): atom for atom in residue.get_atoms()}
            for backbone_name in ("N", "CA", "C"):
                if backbone_name not in observed:
                    raise GeometrySourceError(f"reconstructed {amino_acid} lacks backbone atom {backbone_name}")
            expected_atoms = expected_inventory[amino_acid]
            missing = expected_atoms - set(observed)
            if missing:
                raise GeometrySourceError(
                    f"reconstructed {amino_acid} lacks side-chain heavy atoms: {sorted(missing)}"
                )
            reconstructed_counts[amino_acid] = len(expected_atoms)
            for atom_name in sorted({"N", "CA", "C"} | expected_atoms):
                coordinates = tuple(float(value) for value in observed[atom_name].get_coord())
                if len(coordinates) != 3 or any(not math.isfinite(value) for value in coordinates):
                    raise GeometrySourceError(f"non-finite reconstructed coordinate: {amino_acid}/{atom_name}")
                coordinate_inventory.append({
                    "amino_acid": amino_acid,
                    "atom_name": atom_name,
                    "xyz": [round(value, 6) for value in coordinates],
                })
        inventory_sha = hashlib.sha256(canonical_bytes(coordinate_inventory)).hexdigest()
        core = {
            "contract": GEOMETRY_SOURCE_CONTRACT,
            "biopython_version": str(Bio.__version__),
            "numpy_version": str(np.__version__),
            "biopython_package_root": str(package_root),
            "source_files": {name: str(path) for name, path in sorted(source_modules.items())},
            "source_file_sha256": {
                name: sha256_file(path) for name, path in sorted(source_modules.items())
            },
            "ic_sidechain_residue_count": len(sidechains),
            "hedra_default_count": len(hedra_defaults),
            "dihedra_primary_default_count": len(dihedra_defaults),
            "reference_sequence": REFERENCE_SEQUENCE,
            "reconstructed_residue_count": len(residues),
            "reconstructed_atom_counts": dict(sorted(reconstructed_counts.items())),
            "independent_chi_counts": dict(sorted(independent_counts.items())),
            "coordinate_inventory_sha256": inventory_sha,
            "all_20_residue_default_geometry_ready": True,
            "independent_chi_injection_ready": True,
            "bbdep_proline_chi3_policy": "PENDING_RING_CLOSURE_RECONCILIATION",
            "scaffold_frame_projection_ready": False,
            "production_coordinate_expansion_ready": False,
            "rotamer_feasibility_ready": False,
        }
        fingerprint = hashlib.sha256(canonical_bytes(core)).hexdigest()
        return SidechainGeometrySourceAudit(**core, audit_fingerprint=fingerprint)


def audit_to_document(audit: SidechainGeometrySourceAudit) -> dict[str, Any]:
    return asdict(audit)
