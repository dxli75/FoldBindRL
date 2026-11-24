"""Expand BBDep chi candidates and project canonical side chains onto scaffold N-CA-C frames."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

import Bio
import numpy as np
from Bio.PDB.PICIO import read_PIC_seq
from Bio.Seq import Seq
from Bio.SeqRecord import SeqRecord

from .bbdep_candidate import BBDepRotamerCandidate
from .contract import CHI_COUNTS, SIDECHAIN_HEAVY_ATOMS
from .geometry_source import (
    GEOMETRY_SOURCE_CONTRACT,
    BiopythonGeometrySourceAuditor,
    audit_to_document,
    canonical_bytes,
    sha256_file,
)


EXPANSION_CONTRACT = "scaffold-frame-expanded-rotamer-v1"
ALL_AMINO_ACIDS = frozenset("ACDEFGHIKLMNPQRSTVWY")


class RotamerExpansionError(ValueError):
    pass


def _vector3(value: Any, label: str) -> np.ndarray:
    vector = np.asarray(value, dtype=np.float64)
    if vector.shape != (3,) or not np.all(np.isfinite(vector)):
        raise RotamerExpansionError(f"{label} must be a finite 3-vector")
    return vector


def _backbone_frame(n_xyz: Any, ca_xyz: Any, c_xyz: Any) -> tuple[np.ndarray, np.ndarray]:
    n, ca, c = _vector3(n_xyz, "N"), _vector3(ca_xyz, "CA"), _vector3(c_xyz, "C")
    x_axis = c - ca
    x_norm = float(np.linalg.norm(x_axis))
    if x_norm < 1.0e-6:
        raise RotamerExpansionError("CA-C vector is degenerate")
    x_axis /= x_norm
    n_direction = n - ca
    y_axis = n_direction - float(np.dot(n_direction, x_axis)) * x_axis
    y_norm = float(np.linalg.norm(y_axis))
    if y_norm < 1.0e-6:
        raise RotamerExpansionError("N-CA-C atoms are collinear")
    y_axis /= y_norm
    z_axis = np.cross(x_axis, y_axis)
    z_axis /= float(np.linalg.norm(z_axis))
    basis = np.column_stack((x_axis, y_axis, z_axis))
    if abs(float(np.linalg.det(basis)) - 1.0) > 1.0e-10:
        raise RotamerExpansionError("backbone frame is not right-handed orthonormal")
    return ca, basis


def _dihedral_degrees(p0: Any, p1: Any, p2: Any, p3: Any) -> float:
    points = [_vector3(value, f"dihedral point {index}") for index, value in enumerate((p0, p1, p2, p3))]
    b0 = -(points[1] - points[0])
    b1 = points[2] - points[1]
    b2 = points[3] - points[2]
    norm = float(np.linalg.norm(b1))
    if norm < 1.0e-8:
        raise RotamerExpansionError("dihedral central bond is degenerate")
    b1 /= norm
    v = b0 - float(np.dot(b0, b1)) * b1
    w = b2 - float(np.dot(b2, b1)) * b1
    if float(np.linalg.norm(v)) < 1.0e-8 or float(np.linalg.norm(w)) < 1.0e-8:
        raise RotamerExpansionError("dihedral terminal projection is degenerate")
    return math.degrees(math.atan2(float(np.dot(np.cross(b1, v), w)), float(np.dot(v, w))))


def _circular_error_degrees(observed: float, expected: float) -> float:
    return abs(((float(observed) - float(expected) + 180.0) % 360.0) - 180.0)


@dataclass(frozen=True, slots=True)
class ExpandedSidechainAtom:
    name: str
    element: str
    xyz: tuple[float, float, float]


@dataclass(frozen=True, slots=True)
class ExpandedRotamer:
    contract: str
    candidate_id: str
    amino_acid: str
    source_index_sha256: str
    geometry_audit_sha256: str
    geometry_audit_fingerprint: str
    backbone_frame_fingerprint: str
    atoms: tuple[ExpandedSidechainAtom, ...]
    proline_observed_chi3_degrees: float | None
    proline_expected_chi3_degrees: float | None
    proline_chi3_error_degrees: float | None
    proline_chi3_sigma_degrees: float | None
    proline_ring_policy: str
    coordinate_fingerprint: str


class BiopythonRotamerCoordinateExpander:
    """Generate deterministic mean-chi coordinates; receptor feasibility is evaluated elsewhere."""

    expander_id = "biopython-1.86-audited-scaffold-frame-expander-v1"
    rotamer_feasibility_ready = False

    def __init__(self, *, project_root: str | Path, geometry_audit_artifact: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        audit_root = (self.project_root / "cache" / "sidechain_geometry_source_audits").resolve()
        audit_path = Path(geometry_audit_artifact).resolve()
        if not audit_path.is_file() or not audit_path.is_relative_to(audit_root):
            raise RotamerExpansionError(
                "geometry audit must exist inside cache/sidechain_geometry_source_audits"
            )
        audit_sha = sha256_file(audit_path)
        if audit_path.stem != audit_sha:
            raise RotamerExpansionError("geometry audit filename is not its content SHA256")
        try:
            document = json.loads(audit_path.read_bytes())
        except json.JSONDecodeError as error:
            raise RotamerExpansionError("geometry audit is not valid JSON") from error
        if document.get("contract") != GEOMETRY_SOURCE_CONTRACT \
                or document.get("all_20_residue_default_geometry_ready") is not True \
                or document.get("independent_chi_injection_ready") is not True:
            raise RotamerExpansionError("geometry-source audit is incomplete")
        current = BiopythonGeometrySourceAuditor().audit()
        if current.audit_fingerprint != document.get("audit_fingerprint") \
                or audit_to_document(current) != document:
            raise RotamerExpansionError("installed Biopython geometry source differs from audit artifact")
        if str(Bio.__version__) != "1.86":
            raise RotamerExpansionError("Stage 10H is pinned to the audited Biopython 1.86 backend")
        self.geometry_audit_path = audit_path
        self.geometry_audit_sha256 = audit_sha
        self.geometry_audit_fingerprint = current.audit_fingerprint

    @staticmethod
    def _expected_atoms(amino_acid: str) -> set[str]:
        if amino_acid == "A":
            return {"CB"}
        if amino_acid == "G":
            return set()
        return set(SIDECHAIN_HEAVY_ATOMS[amino_acid])

    def expand(
        self, candidate: BBDepRotamerCandidate, *, n_xyz: Any, ca_xyz: Any, c_xyz: Any,
    ) -> ExpandedRotamer:
        aa = candidate.amino_acid
        if aa not in ALL_AMINO_ACIDS:
            raise RotamerExpansionError("candidate amino acid is not standard")
        independent_count = CHI_COUNTS.get(aa, 0)
        expected_candidate_count = 3 if aa == "P" else independent_count
        if len(candidate.chi_mean_degrees) != expected_candidate_count \
                or len(candidate.chi_sigma_degrees) != expected_candidate_count:
            raise RotamerExpansionError("candidate chi dimensionality is incompatible with coordinate contract")
        if any(not math.isfinite(value) for value in candidate.chi_mean_degrees + candidate.chi_sigma_degrees):
            raise RotamerExpansionError("candidate contains non-finite chi statistics")

        structure = read_PIC_seq(SeqRecord(Seq(f"G{aa}G"), id=f"ROTAMER_{candidate.candidate_id[:16]}"))
        residues = list(structure.get_residues())
        if len(residues) != 3:
            raise RotamerExpansionError("canonical tripeptide reconstruction failed")
        residue = residues[1]
        residue_ic = residue.internal_coord
        for index in range(independent_count):
            angle_name = f"chi{index + 1}"
            if residue_ic.pick_angle(angle_name) is None:
                raise RotamerExpansionError(f"geometry backend lacks {angle_name} for {aa}")
            residue_ic.set_angle(angle_name, float(candidate.chi_mean_degrees[index]), overlap=True)
        structure.internal_to_atom_coordinates()
        observed = {atom.get_name(): atom for atom in residue.get_atoms()}
        for atom_name in ("N", "CA", "C"):
            if atom_name not in observed:
                raise RotamerExpansionError(f"canonical reconstruction lacks {atom_name}")
        expected_atoms = self._expected_atoms(aa)
        missing = expected_atoms - set(observed)
        if missing:
            raise RotamerExpansionError(f"canonical side chain lacks atoms: {sorted(missing)}")

        canonical_origin, canonical_basis = _backbone_frame(
            observed["N"].get_coord(), observed["CA"].get_coord(), observed["C"].get_coord()
        )
        target_origin, target_basis = _backbone_frame(n_xyz, ca_xyz, c_xyz)
        expanded_atoms = []
        for atom_name in sorted(expected_atoms):
            canonical_xyz = _vector3(observed[atom_name].get_coord(), f"canonical {atom_name}")
            local_xyz = canonical_basis.T @ (canonical_xyz - canonical_origin)
            global_xyz = target_origin + target_basis @ local_xyz
            element = str(getattr(observed[atom_name], "element", "") or atom_name[0]).upper()
            expanded_atoms.append(ExpandedSidechainAtom(
                atom_name, element, tuple(float(value) for value in global_xyz)
            ))

        pro_observed = pro_expected = pro_error = pro_sigma = None
        pro_policy = "NOT_APPLICABLE"
        if aa == "P":
            pro_observed = _dihedral_degrees(
                observed["CB"].get_coord(), observed["CG"].get_coord(),
                observed["CD"].get_coord(), observed["N"].get_coord(),
            )
            pro_expected = float(candidate.chi_mean_degrees[2])
            pro_sigma = float(candidate.chi_sigma_degrees[2])
            pro_error = _circular_error_degrees(pro_observed, pro_expected)
            pro_policy = "CHI1_CHI2_INDEPENDENT_CHI3_RING_CLOSURE_EVIDENCE"

        frame_document = {
            "N": [round(float(value), 8) for value in _vector3(n_xyz, "N")],
            "CA": [round(float(value), 8) for value in _vector3(ca_xyz, "CA")],
            "C": [round(float(value), 8) for value in _vector3(c_xyz, "C")],
        }
        frame_fingerprint = hashlib.sha256(canonical_bytes(frame_document)).hexdigest()
        atom_document = [asdict(atom) for atom in expanded_atoms]
        identity = {
            "contract": EXPANSION_CONTRACT,
            "candidate_id": candidate.candidate_id,
            "geometry_audit_sha256": self.geometry_audit_sha256,
            "geometry_audit_fingerprint": self.geometry_audit_fingerprint,
            "backbone_frame_fingerprint": frame_fingerprint,
            "atoms": atom_document,
            "proline_observed_chi3_degrees": pro_observed,
            "proline_expected_chi3_degrees": pro_expected,
            "proline_chi3_error_degrees": pro_error,
            "proline_chi3_sigma_degrees": pro_sigma,
            "proline_ring_policy": pro_policy,
        }
        coordinate_fingerprint = hashlib.sha256(canonical_bytes(identity)).hexdigest()
        return ExpandedRotamer(
            EXPANSION_CONTRACT, candidate.candidate_id, aa, candidate.source_index_sha256,
            self.geometry_audit_sha256, self.geometry_audit_fingerprint,
            frame_fingerprint, tuple(expanded_atoms), pro_observed, pro_expected,
            pro_error, pro_sigma, pro_policy, coordinate_fingerprint,
        )


def expanded_rotamer_to_document(value: ExpandedRotamer) -> dict[str, Any]:
    return asdict(value)
