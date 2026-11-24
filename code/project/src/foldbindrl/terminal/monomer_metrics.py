"""Reference-aligned monomer geometry metrics for cached ESMFold structures."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Sequence

import numpy as np


class MonomerMetricError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class AlignedBackboneMetrics:
    ca_rmsd: float
    aligned_tm_like: float
    maximum_ca_deviation: float
    rotation: tuple[tuple[float, float, float], ...]
    translation: tuple[float, float, float]


def align_candidate_to_reference(reference: Sequence[Sequence[float]], candidate: Sequence[Sequence[float]]):
    reference_array = np.asarray(reference, dtype=np.float64)
    candidate_array = np.asarray(candidate, dtype=np.float64)
    if reference_array.shape != candidate_array.shape or reference_array.ndim != 2 \
            or reference_array.shape[1] != 3 or reference_array.shape[0] < 3:
        raise MonomerMetricError("reference/candidate CA coordinates must be equal Nx3 arrays")
    if not np.isfinite(reference_array).all() or not np.isfinite(candidate_array).all():
        raise MonomerMetricError("CA coordinates contain non-finite values")
    reference_center = reference_array.mean(axis=0)
    candidate_center = candidate_array.mean(axis=0)
    reference_centered = reference_array - reference_center
    candidate_centered = candidate_array - candidate_center
    covariance = candidate_centered.T @ reference_centered
    left, _, right_t = np.linalg.svd(covariance)
    rotation = left @ right_t
    if np.linalg.det(rotation) < 0:
        left[:, -1] *= -1.0
        rotation = left @ right_t
    translation = reference_center - candidate_center @ rotation
    aligned = candidate_array @ rotation + translation
    deviations = np.linalg.norm(aligned - reference_array, axis=1)
    rmsd = float(np.sqrt(np.mean(deviations ** 2)))
    length = reference_array.shape[0]
    d0 = max(0.5, 1.24 * max(1.0, length - 15.0) ** (1.0 / 3.0) - 1.8)
    tm_like = float(np.mean(1.0 / (1.0 + (deviations / d0) ** 2)))
    return AlignedBackboneMetrics(
        rmsd, tm_like, float(deviations.max()),
        tuple(tuple(float(value) for value in row) for row in rotation),
        tuple(float(value) for value in translation),
    ), aligned


def core_contact_retention(
    reference: Sequence[Sequence[float]], candidate_aligned: Sequence[Sequence[float]],
    residue_roles: Sequence[str], *, cutoff: float = 8.0,
) -> tuple[float, int, int]:
    reference_array = np.asarray(reference, dtype=np.float64)
    candidate_array = np.asarray(candidate_aligned, dtype=np.float64)
    if reference_array.shape != candidate_array.shape or len(residue_roles) != len(reference_array):
        raise MonomerMetricError("core contact inputs are not residue-aligned")
    core = [index for index, role in enumerate(residue_roles) if str(role) == "CORE"]
    contacts = []
    for left_index, left in enumerate(core):
        for right in core[left_index + 1:]:
            if abs(left - right) <= 2:
                continue
            if np.linalg.norm(reference_array[left] - reference_array[right]) <= cutoff:
                contacts.append((left, right))
    retained = sum(
        np.linalg.norm(candidate_array[left] - candidate_array[right]) <= cutoff
        for left, right in contacts
    )
    fraction = retained / len(contacts) if contacts else 1.0
    return float(fraction), len(contacts), int(retained)


def helix_continuity(reference_helices, candidate_secondary_structure: str) -> float:
    codes = set("HGI")
    fractions = []
    for helix in reference_helices:
        segment = candidate_secondary_structure[helix.start:helix.end]
        if not segment:
            fractions.append(0.0)
        else:
            fractions.append(sum(value in codes for value in segment) / len(segment))
    return float(sum(fractions) / len(fractions)) if fractions else 0.0


def eligible_helix_count(secondary_structure: str, *, minimum_length: int = 6) -> int:
    count, run = 0, 0
    for value in secondary_structure + "-":
        if value in set("HGI"):
            run += 1
        else:
            if run >= minimum_length:
                count += 1
            run = 0
    return count


def exposed_hydrophobic_fraction(dssp_records, *, rsa_threshold: float = 0.25) -> tuple[float, int, int]:
    hydrophobic = set("AVILMFWY")
    total = exposed = 0
    for record in dssp_records:
        if record.amino_acid not in hydrophobic:
            continue
        total += 1
        if record.relative_accessibility is not None and record.relative_accessibility >= rsa_threshold:
            exposed += 1
    return (exposed / total if total else 0.0), total, exposed


def severe_heavy_atom_clash_count(residues, *, cutoff: float = 1.5) -> int:
    atoms = []
    for residue_index, residue in enumerate(residues):
        for atom in residue:
            element = str(getattr(atom, "element", "")).strip().upper()
            if element == "H" or str(atom.name).upper().startswith("H"):
                continue
            atoms.append((residue_index, np.asarray(atom.coord, dtype=np.float64)))
    clashes = 0
    cutoff_squared = cutoff * cutoff
    for index, (left_residue, left) in enumerate(atoms):
        for right_residue, right in atoms[index + 1:]:
            if abs(left_residue - right_residue) <= 1:
                continue
            difference = left - right
            if float(difference @ difference) < cutoff_squared:
                clashes += 1
    return clashes
