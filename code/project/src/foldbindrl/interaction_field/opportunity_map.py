"""Bounded residue-by-amino-acid interaction opportunity maps for fixed scaffold poses."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass

from foldbindrl.interaction_field.candidates import AnchorCandidate
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry

from .pose_anchor_matcher import ScaffoldCA


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
_AA_INDEX = {value: index for index, value in enumerate(AMINO_ACID_ORDER)}
_SIDECHAIN_REACH = {
    "A": 1.5, "C": 2.8, "D": 3.5, "E": 4.5, "F": 5.0,
    "G": 0.5, "H": 4.5, "I": 3.8, "K": 6.0, "L": 3.8,
    "M": 4.5, "N": 3.5, "P": 2.5, "Q": 4.5, "R": 6.5,
    "S": 2.5, "T": 3.0, "V": 3.0, "W": 6.0, "Y": 5.5,
}


@dataclass(frozen=True, slots=True)
class OpportunityMapConfig:
    ca_geometry_slack: float = 1.5
    directional_provisional_scale: float = 0.5
    maximum_anchor_weight: float = 1.5
    serialization_decimals: int = 8

    def __post_init__(self) -> None:
        if self.ca_geometry_slack < 0.0:
            raise ValueError("ca_geometry_slack must be non-negative")
        if not 0.0 < self.directional_provisional_scale <= 1.0:
            raise ValueError("directional_provisional_scale must be in (0, 1]")
        if self.maximum_anchor_weight <= 0.0 or self.serialization_decimals < 1:
            raise ValueError("invalid opportunity-map normalization settings")


@dataclass(frozen=True, slots=True)
class InteractionOpportunityMap:
    pose_id: str
    residue_labels: tuple[str, ...]
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    nonzero_count: int
    active_residue_count: int
    total_opportunity: float
    map_fingerprint: str

    @property
    def shape(self) -> tuple[int, int]:
        return (len(self.values), len(self.amino_acid_order))


class OpportunityMapBuilder:
    """Aggregate independent anchor opportunities with bounded noisy-OR semantics."""

    def __init__(self, config: OpportunityMapConfig | None = None) -> None:
        self.config = config or OpportunityMapConfig()

    def _contribution(self, anchor: AnchorCandidate, amino_acid: str, distance: float) -> float:
        envelope = anchor.distance_tolerance + self.config.ca_geometry_slack
        error = abs(distance - _SIDECHAIN_REACH[amino_acid])
        if error > envelope:
            return 0.0
        geometry = math.exp(-0.5 * (error / envelope) ** 2)
        chemistry = min(1.0, anchor.weight / self.config.maximum_anchor_weight)
        directional = self.config.directional_provisional_scale if anchor.direction is not None else 1.0
        return min(0.95, geometry * chemistry * directional)

    def build(
        self,
        pose: PoseCatalogEntry,
        scaffold_ca: tuple[ScaffoldCA, ...],
        anchors: tuple[AnchorCandidate, ...],
    ) -> InteractionOpportunityMap:
        residual = [[1.0] * len(AMINO_ACID_ORDER) for _ in scaffold_ca]
        for residue_index, residue in enumerate(scaffold_ca):
            placed = pose.transform.apply_position(residue.position)
            for anchor in anchors:
                distance = placed.distance_to(anchor.position)
                for amino_acid in anchor.partner_amino_acids:
                    contribution = self._contribution(anchor, amino_acid, distance)
                    if contribution:
                        column = _AA_INDEX[amino_acid]
                        residual[residue_index][column] *= 1.0 - contribution
        values = tuple(tuple(
            round(1.0 - value, self.config.serialization_decimals) for value in row
        ) for row in residual)
        nonzero = sum(value > 0.0 for row in values for value in row)
        active = sum(any(value > 0.0 for value in row) for row in values)
        total = round(sum(value for row in values for value in row), self.config.serialization_decimals)
        document = {
            "contract": "interaction-opportunity-map-v1",
            "pose_id": pose.pose_id,
            "residue_labels": [value.residue_label for value in scaffold_ca],
            "amino_acid_order": AMINO_ACID_ORDER,
            "values": values,
            "config": {name: getattr(self.config, name) for name in self.config.__dataclass_fields__},
        }
        fingerprint = hashlib.sha256(
            json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        ).hexdigest()
        return InteractionOpportunityMap(
            pose.pose_id, tuple(value.residue_label for value in scaffold_ca),
            AMINO_ACID_ORDER, values, nonzero, active, total, fingerprint,
        )
