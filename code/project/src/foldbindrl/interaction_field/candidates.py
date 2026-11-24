"""Internal anchor-candidate contract before conversion to the public InteractionAnchor schema."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from enum import Enum

from .geometry import Vector3


class InteractionKind(str, Enum):
    """Chemistry of the target site, expressed from the target's perspective."""

    HYDROGEN_BOND_DONOR = "HYDROGEN_BOND_DONOR"
    HYDROGEN_BOND_ACCEPTOR = "HYDROGEN_BOND_ACCEPTOR"
    POSITIVE_CHARGE = "POSITIVE_CHARGE"
    NEGATIVE_CHARGE = "NEGATIVE_CHARGE"
    HYDROPHOBIC = "HYDROPHOBIC"
    AROMATIC = "AROMATIC"


_CANONICAL_AA = frozenset("ACDEFGHIKLMNPQRSTVWY")


@dataclass(frozen=True, slots=True)
class AnchorCandidate:
    """A possible binder-partner location generated from one target conformer or observation."""

    interaction_kind: InteractionKind
    receptor_residue_id: str
    partner_amino_acids: tuple[str, ...]
    position: Vector3
    direction: Vector3 | None
    weight: float
    distance_tolerance: float
    angular_tolerance_degrees: float | None
    source: str
    candidate_id: str = ""

    def __post_init__(self) -> None:
        amino_acids = tuple(sorted(set(value.upper() for value in self.partner_amino_acids)))
        if not amino_acids or not set(amino_acids).issubset(_CANONICAL_AA):
            raise ValueError("partner_amino_acids must be a non-empty canonical-AA subset")
        object.__setattr__(self, "partner_amino_acids", amino_acids)
        if not self.receptor_residue_id or not self.source:
            raise ValueError("receptor_residue_id and source must not be empty")
        if not math.isfinite(self.weight) or self.weight <= 0.0:
            raise ValueError("weight must be finite and positive")
        if not math.isfinite(self.distance_tolerance) or self.distance_tolerance <= 0.0:
            raise ValueError("distance_tolerance must be finite and positive")
        direction = self.direction.normalized() if self.direction is not None else None
        object.__setattr__(self, "direction", direction)
        if direction is None and self.angular_tolerance_degrees is not None:
            raise ValueError("angular tolerance requires a direction")
        if self.angular_tolerance_degrees is not None and not (
            0.0 < self.angular_tolerance_degrees <= 180.0
        ):
            raise ValueError("angular tolerance must be in (0, 180]")
        if not self.candidate_id:
            object.__setattr__(self, "candidate_id", self._stable_id())

    def _stable_id(self) -> str:
        document = {
            "contract": "interaction-anchor-candidate-v1",
            "interaction_kind": self.interaction_kind.value,
            "receptor_residue_id": self.receptor_residue_id,
            "partner_amino_acids": self.partner_amino_acids,
            "position": self.position.as_tuple(),
            "direction": self.direction.as_tuple() if self.direction else None,
            "weight": self.weight,
            "distance_tolerance": self.distance_tolerance,
            "angular_tolerance_degrees": self.angular_tolerance_degrees,
            "source": self.source,
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
