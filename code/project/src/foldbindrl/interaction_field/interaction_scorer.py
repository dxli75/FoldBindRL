"""Bounded geometry score for matching a proposed binder partner to an anchor candidate."""

from __future__ import annotations

import math
from dataclasses import dataclass

from .candidates import AnchorCandidate
from .geometry import Vector3


@dataclass(frozen=True, slots=True)
class InteractionGeometryScore:
    distance: float
    angular_error_degrees: float | None
    distance_score: float
    angular_score: float
    weighted_score: float
    within_tolerance: bool

    def __post_init__(self) -> None:
        if not 0.0 <= self.distance_score <= 1.0:
            raise ValueError("distance_score must be in [0, 1]")
        if not 0.0 <= self.angular_score <= 1.0:
            raise ValueError("angular_score must be in [0, 1]")
        if self.weighted_score < 0.0:
            raise ValueError("weighted_score must be non-negative")


class InteractionScorer:
    """Compact-support score: outside a frozen tolerance contributes exactly zero."""

    def score(
        self,
        anchor: AnchorCandidate,
        *,
        partner_position: Vector3,
        partner_direction: Vector3 | None = None,
    ) -> InteractionGeometryScore:
        distance = anchor.position.distance_to(partner_position)
        distance_ratio = distance / anchor.distance_tolerance
        distance_score = max(0.0, 1.0 - distance_ratio * distance_ratio)
        angular_error: float | None = None
        angular_score = 1.0
        angular_within = True
        if anchor.direction is not None:
            if partner_direction is None:
                angular_score, angular_within = 0.0, False
            else:
                angular_error = anchor.direction.angle_degrees(partner_direction)
                tolerance = anchor.angular_tolerance_degrees
                if tolerance is None:
                    raise ValueError("directional anchor is missing angular tolerance")
                angular_ratio = angular_error / tolerance
                angular_score = max(0.0, 1.0 - angular_ratio * angular_ratio)
                angular_within = angular_error <= tolerance
        within = distance <= anchor.distance_tolerance and angular_within
        weighted = anchor.weight * distance_score * angular_score if within else 0.0
        if not math.isfinite(weighted):
            raise ValueError("interaction score became non-finite")
        return InteractionGeometryScore(
            distance=distance,
            angular_error_degrees=angular_error,
            distance_score=distance_score,
            angular_score=angular_score,
            weighted_score=weighted,
            within_tolerance=within,
        )
