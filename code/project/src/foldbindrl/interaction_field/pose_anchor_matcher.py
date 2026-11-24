"""Sparse C-alpha reach-envelope matching between placed scaffold residues and target anchors."""

from __future__ import annotations

import math
from collections import Counter
from dataclasses import dataclass

from foldbindrl.interaction_field.candidates import AnchorCandidate
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry


_SIDECHAIN_REACH = {
    "A": 1.5, "C": 2.8, "D": 3.5, "E": 4.5, "F": 5.0,
    "G": 0.5, "H": 4.5, "I": 3.8, "K": 6.0, "L": 3.8,
    "M": 4.5, "N": 3.5, "P": 2.5, "Q": 4.5, "R": 6.5,
    "S": 2.5, "T": 3.0, "V": 3.0, "W": 6.0, "Y": 5.5,
}


@dataclass(frozen=True, slots=True)
class AnchorHostabilityConfig:
    ca_geometry_slack: float = 1.5
    maximum_residues_per_anchor: int = 4

    def __post_init__(self) -> None:
        if self.ca_geometry_slack < 0.0:
            raise ValueError("ca_geometry_slack must be non-negative")
        if self.maximum_residues_per_anchor < 1:
            raise ValueError("maximum_residues_per_anchor must be positive")


@dataclass(frozen=True, slots=True)
class ScaffoldCA:
    residue_index: int
    residue_label: str
    position: Vector3


@dataclass(frozen=True, slots=True)
class ResidueAnchorMatch:
    pose_id: str
    residue_index: int
    residue_label: str
    anchor_id: str
    interaction_kind: str
    compatible_amino_acids: tuple[str, ...]
    ca_anchor_distance: float
    best_reach_score: float
    directional_refinement_required: bool


@dataclass(frozen=True, slots=True)
class PoseAnchorMatchSummary:
    pose_id: str
    matches: tuple[ResidueAnchorMatch, ...]
    matched_anchor_count: int
    matched_residue_count: int
    anchor_coverage_fraction: float
    total_best_reach_score: float
    interaction_kind_counts: tuple[tuple[str, int], ...]


class PoseAnchorMatcher:
    """Coarse hostability only; directional/rotamer feasibility is deliberately deferred."""

    def __init__(self, config: AnchorHostabilityConfig | None = None) -> None:
        self.config = config or AnchorHostabilityConfig()

    def _compatible(self, anchor: AnchorCandidate, distance: float) -> tuple[tuple[str, ...], float]:
        accepted: list[tuple[str, float]] = []
        envelope = anchor.distance_tolerance + self.config.ca_geometry_slack
        for amino_acid in anchor.partner_amino_acids:
            error = abs(distance - _SIDECHAIN_REACH[amino_acid])
            if error <= envelope:
                score = anchor.weight * math.exp(-0.5 * (error / envelope) ** 2)
                accepted.append((amino_acid, score))
        return tuple(value[0] for value in accepted), max((value[1] for value in accepted), default=0.0)

    def match(
        self,
        pose: PoseCatalogEntry,
        scaffold_ca: tuple[ScaffoldCA, ...],
        anchors: tuple[AnchorCandidate, ...],
    ) -> PoseAnchorMatchSummary:
        placed = tuple(
            ScaffoldCA(item.residue_index, item.residue_label, pose.transform.apply_position(item.position))
            for item in scaffold_ca
        )
        retained: list[ResidueAnchorMatch] = []
        for anchor in anchors:
            candidates: list[ResidueAnchorMatch] = []
            for residue in placed:
                distance = residue.position.distance_to(anchor.position)
                amino_acids, score = self._compatible(anchor, distance)
                if amino_acids:
                    candidates.append(ResidueAnchorMatch(
                        pose_id=pose.pose_id,
                        residue_index=residue.residue_index,
                        residue_label=residue.residue_label,
                        anchor_id=anchor.candidate_id,
                        interaction_kind=anchor.interaction_kind.value,
                        compatible_amino_acids=amino_acids,
                        ca_anchor_distance=distance,
                        best_reach_score=score,
                        directional_refinement_required=anchor.direction is not None,
                    ))
            candidates.sort(key=lambda value: (
                -value.best_reach_score, value.residue_index, value.anchor_id
            ))
            retained.extend(candidates[: self.config.maximum_residues_per_anchor])
        retained.sort(key=lambda value: (value.anchor_id, value.residue_index))
        matches = tuple(retained)
        anchor_ids = {value.anchor_id for value in matches}
        residue_indices = {value.residue_index for value in matches}
        kinds = Counter(value.interaction_kind for value in matches)
        return PoseAnchorMatchSummary(
            pose_id=pose.pose_id,
            matches=matches,
            matched_anchor_count=len(anchor_ids),
            matched_residue_count=len(residue_indices),
            anchor_coverage_fraction=len(anchor_ids) / len(anchors) if anchors else 0.0,
            total_best_reach_score=sum(value.best_reach_score for value in matches),
            interaction_kind_counts=tuple(sorted(kinds.items())),
        )
