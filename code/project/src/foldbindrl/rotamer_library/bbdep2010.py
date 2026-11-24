"""Strict parser for the licensed BBDep2010 Simple-18 traditional rotamer table."""

from __future__ import annotations

import hashlib
import json
import math
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import BinaryIO, Iterable, TextIO

from .contract import CHI_COUNTS


class BBDep2010Error(ValueError):
    pass


THREE_TO_ONE = {
    "ARG": "R", "ASN": "N", "ASP": "D", "CYS": "C", "GLN": "Q", "GLU": "E",
    "HIS": "H", "ILE": "I", "LEU": "L", "LYS": "K", "MET": "M", "PHE": "F",
    "PRO": "P", "SER": "S", "THR": "T", "TRP": "W", "TYR": "Y", "VAL": "V",
}
EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)
# SimpleOpt2-5 self-declares three PRO chi degrees; official headers remain authoritative.
BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 3}


@dataclass(frozen=True, slots=True)
class BBDep2010ImportAudit:
    source_table_sha256: str
    normalized_sha256: str
    record_count: int
    probability_group_count: int
    backbone_bin_count: int
    maximum_probability_sum_error: float
    residue_record_counts: dict[str, int]
    residue_chi_counts: dict[str, int]


def _canonical_line(document: dict) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8") + b"\n"


def _float(value: str, *, name: str, line_number: int) -> float:
    try:
        result = float(value)
    except ValueError as error:
        raise BBDep2010Error(f"invalid {name} at source line {line_number}") from error
    if not math.isfinite(result):
        raise BBDep2010Error(f"non-finite {name} at source line {line_number}")
    return result


def parse_bbdep2010_simple18(source: TextIO, normalized: BinaryIO) -> BBDep2010ImportAudit:
    """Stream-parse ALL.bbdep.rotamers.lib and emit compact normalized JSONL statistics."""
    source_digest, normalized_digest = hashlib.sha256(), hashlib.sha256()
    residue_counts: Counter[str] = Counter()
    probability_sums: defaultdict[tuple[str, int, int], float] = defaultdict(float)
    backbone_bins = set()
    seen_rotamers = set()
    observed_header_chi_counts: dict[str, int] = {}
    current_header_residue: str | None = None
    current_header_chi_count: int | None = None
    record_count = 0
    for line_number, raw_line in enumerate(source, start=1):
        source_digest.update(raw_line.encode("utf-8"))
        stripped = raw_line.strip()
        if not stripped:
            continue
        if stripped.startswith("#"):
            residue_prefix = "# Residue type"
            residue_value = stripped[len(residue_prefix):].strip() if stripped.startswith(residue_prefix) else ""
            if residue_value in EXPECTED_RESIDUES:
                current_header_residue = residue_value
                current_header_chi_count = None
            elif stripped.startswith("# Number of chi angles (degrees of freedom)"):
                try:
                    current_header_chi_count = int(stripped.split()[-1])
                except ValueError as error:
                    raise BBDep2010Error(f"invalid chi-count header at source line {line_number}") from error
            continue
        fields = stripped.split()
        if len(fields) != 17:
            raise BBDep2010Error(
                f"expected 17 whitespace-separated columns at source line {line_number}; observed {len(fields)}"
            )
        residue_name = fields[0].upper()
        if residue_name not in THREE_TO_ONE:
            raise BBDep2010Error(
                f"unexpected residue category {residue_name!r}; select Simple Mode, All 18, default 5%-stepdown"
            )
        amino_acid = THREE_TO_ONE[residue_name]
        if current_header_residue != residue_name or current_header_chi_count is None:
            raise BBDep2010Error(f"missing or mismatched residue chi-count header at source line {line_number}")
        chi_count = current_header_chi_count
        expected_chi_count = BBDEP_CHI_COUNTS[amino_acid]
        if chi_count != expected_chi_count:
            raise BBDep2010Error(
                f"official chi-count header mismatch for {residue_name}: expected {expected_chi_count}, observed {chi_count}"
            )
        previous_chi_count = observed_header_chi_counts.setdefault(residue_name, chi_count)
        if previous_chi_count != chi_count:
            raise BBDep2010Error(f"inconsistent chi-count headers for {residue_name}")
        try:
            phi_bin, psi_bin, observation_count = int(fields[1]), int(fields[2]), int(fields[3])
            rotamer_bins = tuple(int(value) for value in fields[4:8])
        except ValueError as error:
            raise BBDep2010Error(f"invalid integer column at source line {line_number}") from error
        if not (-180 <= phi_bin <= 180 and -180 <= psi_bin <= 180):
            raise BBDep2010Error(f"phi/psi bin outside [-180,180] at source line {line_number}")
        if phi_bin % 10 or psi_bin % 10:
            raise BBDep2010Error(f"phi/psi bin is not on the 10-degree grid at source line {line_number}")
        if observation_count < 0 or any(value < 0 or value > 36 for value in rotamer_bins):
            raise BBDep2010Error(f"invalid count or rotamer-bin identifier at source line {line_number}")
        if any(value == 0 for value in rotamer_bins[:chi_count]) \
                or any(value != 0 for value in rotamer_bins[chi_count:]):
            raise BBDep2010Error(f"rotamer-bin dimensionality mismatch at source line {line_number}")
        probability = _float(fields[8], name="probability", line_number=line_number)
        chi_means_all = tuple(_float(value, name="chi mean", line_number=line_number) for value in fields[9:13])
        chi_sigmas_all = tuple(_float(value, name="chi sigma", line_number=line_number) for value in fields[13:17])
        if not 0.0 <= probability <= 1.0:
            raise BBDep2010Error(f"probability outside [0,1] at source line {line_number}")
        if any(abs(value) > 360.0 for value in chi_means_all[:chi_count]) \
                or any(value < 0.0 or value > 180.0 for value in chi_sigmas_all[:chi_count]):
            raise BBDep2010Error(f"chi mean/sigma outside supported range at source line {line_number}")
        if any(value != 0.0 for value in chi_means_all[chi_count:] + chi_sigmas_all[chi_count:]):
            raise BBDep2010Error(f"inactive chi columns must be zero at source line {line_number}")
        identity = (amino_acid, phi_bin, psi_bin, rotamer_bins[:chi_count])
        if identity in seen_rotamers:
            raise BBDep2010Error(f"duplicate residue/backbone/rotamer row at source line {line_number}")
        seen_rotamers.add(identity)
        group = (amino_acid, phi_bin, psi_bin)
        probability_sums[group] += probability
        backbone_bins.add((phi_bin, psi_bin))
        residue_counts[residue_name] += 1
        document = {
            "amino_acid": amino_acid,
            "chi_mean_degrees": list(chi_means_all[:chi_count]),
            "chi_sigma_degrees": list(chi_sigmas_all[:chi_count]),
            "observation_count": observation_count,
            "phi_bin": phi_bin,
            "probability": probability,
            "psi_bin": psi_bin,
            "residue_name": residue_name,
            "rotamer_bins": list(rotamer_bins[:chi_count]),
            "source_line": line_number,
        }
        encoded = _canonical_line(document)
        normalized.write(encoded); normalized_digest.update(encoded)
        record_count += 1
    if set(residue_counts) != EXPECTED_RESIDUES:
        missing, unexpected = EXPECTED_RESIDUES - set(residue_counts), set(residue_counts) - EXPECTED_RESIDUES
        raise BBDep2010Error(
            f"Simple-18 residue coverage mismatch; missing={sorted(missing)}, unexpected={sorted(unexpected)}"
        )
    if not record_count or not probability_sums:
        raise BBDep2010Error("BBDep2010 table contains no data rows")
    maximum_error = max(abs(total - 1.0) for total in probability_sums.values())
    if maximum_error > 0.02:
        raise BBDep2010Error(f"probability normalization error exceeds 0.02; maximum={maximum_error:.8f}")
    return BBDep2010ImportAudit(
        source_table_sha256=source_digest.hexdigest(),
        normalized_sha256=normalized_digest.hexdigest(),
        record_count=record_count,
        probability_group_count=len(probability_sums),
        backbone_bin_count=len(backbone_bins),
        maximum_probability_sum_error=float(maximum_error),
        residue_record_counts=dict(sorted(residue_counts.items())),
        residue_chi_counts=dict(sorted(observed_header_chi_counts.items())),
    )
