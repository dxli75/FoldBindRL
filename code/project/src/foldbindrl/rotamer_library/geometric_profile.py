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
