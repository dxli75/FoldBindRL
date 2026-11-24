"""Read-only retry classification for bounded on-demand packing negatives."""
from __future__ import annotations

import math
import statistics
from dataclasses import dataclass
from enum import Enum
from typing import Any, Iterable, Mapping


RETRY_CONTRACT = "bounded-dynamic-feasibility-retry-portfolio-v1"


class RetryTier(str, Enum):
    TIER_A_SIMULTANEOUS = "TIER_A_SIMULTANEOUS"
    TIER_A_NEAR_ANCHOR = "TIER_A_NEAR_ANCHOR"
    TIER_A_ALL_TOP_CANDIDATES_CLASH = "TIER_A_ALL_TOP_CANDIDATES_CLASH"
    TIER_B_MODERATE_ANCHOR = "TIER_B_MODERATE_ANCHOR"
    TIER_C_FAR_ANCHOR_CONTROL = "TIER_C_FAR_ANCHOR_CONTROL"


@dataclass(frozen=True, slots=True)
class RetryClassification:
    tier: RetryTier
    best_nonclashing_anchor_excess_angstrom: float | None
    directional_pass_count: int
    candidate_count: int
    hard_clash_candidate_count: int

    @property
    def first_canary_eligible(self) -> bool:
        return self.tier in {
            RetryTier.TIER_A_SIMULTANEOUS,
            RetryTier.TIER_A_NEAR_ANCHOR,
            RetryTier.TIER_A_ALL_TOP_CANDIDATES_CLASH,
        }


def classify_retry(trace: Mapping[str, Any]) -> RetryClassification:
    candidates_value = trace.get("candidate_metrics")
    if not isinstance(candidates_value, list) or not candidates_value:
        raise ValueError("candidate metrics are required")
    candidates = [value for value in candidates_value if isinstance(value, Mapping)]
    if len(candidates) != len(candidates_value):
        raise ValueError("candidate metrics contain a non-object")
    margins = []
    hard_clashes = 0
    for candidate in candidates:
        if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
            hard_clashes += 1
            continue
        closest = candidate.get("closest_to_satisfied_anchor")
        if isinstance(closest, Mapping):
            value = closest.get("distance_excess_angstrom")
            if isinstance(value, (int, float)) and math.isfinite(float(value)):
                margins.append(float(value))
    directional = int(trace.get("directional_pass_count", 0))
    best = min(margins) if margins else None
    if directional > 0:
        tier = RetryTier.TIER_A_SIMULTANEOUS
    elif best is None:
        tier = RetryTier.TIER_A_ALL_TOP_CANDIDATES_CLASH
    elif best <= 1.0:
        tier = RetryTier.TIER_A_NEAR_ANCHOR
    elif best <= 3.0:
        tier = RetryTier.TIER_B_MODERATE_ANCHOR
    else:
        tier = RetryTier.TIER_C_FAR_ANCHOR_CONTROL
    return RetryClassification(tier, best, directional, len(candidates), hard_clashes)


def feature_information(
    feature_names: Iterable[str], vectors: Iterable[Iterable[float]],
) -> dict[str, Any]:
    names = tuple(str(value) for value in feature_names)
    rows = tuple(tuple(float(value) for value in row) for row in vectors)
    if not rows or any(len(row) != len(names) for row in rows):
        raise ValueError("feature vectors do not match feature names")
    columns = tuple(zip(*rows))
    summaries = {}
    informative = 0
    for name, column in zip(names, columns):
        unique = len(set(column))
        variance = statistics.pvariance(column)
        nonzero = sum(value != 0.0 for value in column)
        if variance > 1.0e-12:
            informative += 1
        summaries[name] = {
            "unique_value_count": unique,
            "variance": variance,
            "nonzero_count": nonzero,
            "nonzero_fraction": nonzero / len(column),
            "minimum": min(column),
            "median": statistics.median(column),
            "maximum": max(column),
            "informative_in_observed_shadow_batch": variance > 1.0e-12,
        }
    return {
        "record_count": len(rows),
        "feature_count": len(names),
        "informative_feature_count": informative,
        "constant_feature_count": len(names) - informative,
        "features": summaries,
    }
