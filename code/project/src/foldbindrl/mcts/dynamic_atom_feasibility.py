"""State-conditioned atom-level feasibility evidence for MCTS actions.

This module defines contracts only.  It does not call a packing provider, alter
the production action mask, or change model inputs until a later wiring stage.
"""
from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from enum import Enum
from typing import Any, Iterable, Mapping


CONTRACT = "dynamic-atom-level-feasibility-evidence-v1"
VIEW_CONTRACT = "sparse-dynamic-atom-feasibility-lx20-view-v1"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
FEATURE_NAMES = (
    "evidence_present",
    "feasible_support",
    "authoritative_negative",
    "candidate_coverage",
    "clash_free_fraction",
    "anchor_reachable_fraction",
    "directional_pass_fraction",
    "simultaneous_support_fraction",
    "best_anchor_margin_score",
    "minimum_clearance_margin_score",
)


class DynamicFeasibilityError(ValueError):
    pass


class EvidenceState(str, Enum):
    NOT_EVALUATED = "NOT_EVALUATED"
    FEASIBLE = "FEASIBLE"
    INFEASIBLE_BOUNDED = "INFEASIBLE_BOUNDED"
    INFEASIBLE_AUTHORITATIVE = "INFEASIBLE_AUTHORITATIVE"


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")


def fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()


def _unit(value: float, name: str) -> float:
    converted = float(value)
    if not math.isfinite(converted) or not 0.0 <= converted <= 1.0:
        raise DynamicFeasibilityError(f"{name} must be finite in [0,1]")
    return converted


def _sha(value: str, name: str) -> str:
    converted = str(value)
    if len(converted) != 64 or any(item not in "0123456789abcdef" for item in converted):
        raise DynamicFeasibilityError(f"{name} must be lowercase SHA256")
    return converted


@dataclass(frozen=True, slots=True)
class DynamicAtomFeasibilityEvidence:
    contract: str
    context_id: str
    current_sequence_sha256: str
    position: int
    target_amino_acid: str
    geometry_fingerprint: str
    provider_id: str
    provider_config_fingerprint: str
    request_fingerprint: str
    state: EvidenceState
    reason: str
    evaluated_candidate_count: int
    available_candidate_count: int | None
    clash_free_fraction: float
    anchor_reachable_fraction: float
    directional_pass_fraction: float
    simultaneous_support_fraction: float
    best_anchor_margin_score: float
    minimum_clearance_margin_score: float
    authoritative_exhaustion: bool
    evidence_fingerprint: str

    @classmethod
    def create(
        cls,
        *,
        context_id: str,
        current_sequence: str,
        position: int,
        target_amino_acid: str,
        geometry_fingerprint: str,
        provider_id: str,
        provider_config_fingerprint: str,
        state: EvidenceState | str,
        reason: str,
        evaluated_candidate_count: int,
        available_candidate_count: int | None,
        clash_free_fraction: float,
        anchor_reachable_fraction: float,
        directional_pass_fraction: float,
        simultaneous_support_fraction: float,
        best_anchor_margin_score: float,
        minimum_clearance_margin_score: float,
        authoritative_exhaustion: bool = False,
    ) -> "DynamicAtomFeasibilityEvidence":
        sequence = str(current_sequence)
        if not sequence or any(item not in AMINO_ACID_ORDER for item in sequence):
            raise DynamicFeasibilityError("current sequence is invalid")
        if not 0 <= int(position) < len(sequence):
            raise DynamicFeasibilityError("position is outside current sequence")
        amino_acid = str(target_amino_acid)
        if amino_acid not in AMINO_ACID_ORDER:
            raise DynamicFeasibilityError("target amino acid is invalid")
        state_value = EvidenceState(state)
        evaluated = int(evaluated_candidate_count)
        available = None if available_candidate_count is None else int(available_candidate_count)
        if evaluated < 0 or (available is not None and (available < 0 or evaluated > available)):
            raise DynamicFeasibilityError("candidate counts are invalid")
        exhaustive = bool(authoritative_exhaustion)
        if state_value is EvidenceState.INFEASIBLE_AUTHORITATIVE and not exhaustive:
            raise DynamicFeasibilityError("authoritative negative requires authoritative exhaustion")
        if exhaustive and available is None:
            raise DynamicFeasibilityError("authoritative exhaustion requires available candidate count")
        if state_value is EvidenceState.INFEASIBLE_BOUNDED and exhaustive:
            raise DynamicFeasibilityError("bounded negative cannot claim authoritative exhaustion")
        sequence_sha = hashlib.sha256(sequence.encode("ascii")).hexdigest()
        identity = {
            "contract": CONTRACT,
            "context_id": str(context_id),
            "current_sequence_sha256": sequence_sha,
            "position": int(position),
            "target_amino_acid": amino_acid,
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "provider_id": str(provider_id),
            "provider_config_fingerprint": _sha(
                provider_config_fingerprint, "provider_config_fingerprint"
            ),
        }
        request_fingerprint = fingerprint(identity)
        body = {
            **identity,
            "request_fingerprint": request_fingerprint,
            "state": state_value.value,
            "reason": str(reason),
            "evaluated_candidate_count": evaluated,
            "available_candidate_count": available,
            "clash_free_fraction": _unit(clash_free_fraction, "clash_free_fraction"),
            "anchor_reachable_fraction": _unit(anchor_reachable_fraction, "anchor_reachable_fraction"),
            "directional_pass_fraction": _unit(directional_pass_fraction, "directional_pass_fraction"),
            "simultaneous_support_fraction": _unit(
                simultaneous_support_fraction, "simultaneous_support_fraction"
            ),
            "best_anchor_margin_score": _unit(best_anchor_margin_score, "best_anchor_margin_score"),
            "minimum_clearance_margin_score": _unit(
                minimum_clearance_margin_score, "minimum_clearance_margin_score"
            ),
            "authoritative_exhaustion": exhaustive,
        }
        constructor = dict(body)
        constructor["state"] = state_value
        return cls(**constructor, evidence_fingerprint=fingerprint(body))

    @property
    def hard_mask_eligible(self) -> bool:
        """Only an authoritative exhausted negative may become a physical hard mask."""
        return (
            self.state is EvidenceState.INFEASIBLE_AUTHORITATIVE
            and self.authoritative_exhaustion
        )

    @property
    def candidate_coverage(self) -> float:
        if self.available_candidate_count in (None, 0):
            return 0.0
        return min(1.0, self.evaluated_candidate_count / self.available_candidate_count)

    def feature_vector(self) -> tuple[float, ...]:
        return (
            1.0,
            1.0 if self.state is EvidenceState.FEASIBLE else 0.0,
            1.0 if self.hard_mask_eligible else 0.0,
            self.candidate_coverage,
            self.clash_free_fraction,
            self.anchor_reachable_fraction,
            self.directional_pass_fraction,
            self.simultaneous_support_fraction,
            self.best_anchor_margin_score,
            self.minimum_clearance_margin_score,
        )

    def to_document(self) -> dict[str, Any]:
        value = asdict(self)
        value["state"] = self.state.value
        value["feature_names"] = list(FEATURE_NAMES)
        value["feature_vector"] = list(self.feature_vector())
        value["hard_mask_eligible"] = self.hard_mask_eligible
        return value


UNKNOWN_FEATURE_VECTOR = (0.0,) * len(FEATURE_NAMES)


class SparseDynamicAtomFeasibilityView:
    """Sparse Lx20 state-action view; unevaluated actions remain explicitly unknown."""

    def __init__(self, *, length: int, evidence: Iterable[DynamicAtomFeasibilityEvidence]) -> None:
        self.length = int(length)
        if self.length < 1:
            raise DynamicFeasibilityError("view length must be positive")
        mapped: dict[tuple[int, str], DynamicAtomFeasibilityEvidence] = {}
        sequence_sha = None
        context_id = None
        geometry_fingerprint = None
        for item in evidence:
            if not 0 <= item.position < self.length:
                raise DynamicFeasibilityError("evidence position is outside view")
            key = (item.position, item.target_amino_acid)
            if key in mapped:
                raise DynamicFeasibilityError("duplicate action evidence")
            mapped[key] = item
            for current, incoming, label in (
                (sequence_sha, item.current_sequence_sha256, "sequence"),
                (context_id, item.context_id, "context"),
                (geometry_fingerprint, item.geometry_fingerprint, "geometry"),
            ):
                if current is not None and current != incoming:
                    raise DynamicFeasibilityError(f"mixed {label} authority in one view")
            sequence_sha = item.current_sequence_sha256
            context_id = item.context_id
            geometry_fingerprint = item.geometry_fingerprint
        self._mapped = mapped
        self.current_sequence_sha256 = sequence_sha
        self.context_id = context_id
        self.geometry_fingerprint = geometry_fingerprint

    def feature(self, position: int, amino_acid: str) -> tuple[float, ...]:
        item = self._mapped.get((int(position), str(amino_acid)))
        return UNKNOWN_FEATURE_VECTOR if item is None else item.feature_vector()

    def hard_mask(self, topology_legal_mask: Iterable[Iterable[bool]]) -> tuple[tuple[bool, ...], ...]:
        rows = tuple(tuple(bool(value) for value in row) for row in topology_legal_mask)
        if len(rows) != self.length or any(len(row) != len(AMINO_ACID_ORDER) for row in rows):
            raise DynamicFeasibilityError("topology mask is not Lx20")
        output = []
        for position, row in enumerate(rows):
            converted = []
            for column, legal in enumerate(row):
                item = self._mapped.get((position, AMINO_ACID_ORDER[column]))
                converted.append(legal and not (item is not None and item.hard_mask_eligible))
            output.append(tuple(converted))
        return tuple(output)

    def to_document(self) -> dict[str, Any]:
        identity = {
            "contract": VIEW_CONTRACT,
            "length": self.length,
            "amino_acid_order": AMINO_ACID_ORDER,
            "feature_names": list(FEATURE_NAMES),
            "unknown_feature_vector": list(UNKNOWN_FEATURE_VECTOR),
            "evidence_fingerprints": sorted(
                item.evidence_fingerprint for item in self._mapped.values()
            ),
        }
        return {**identity, "view_fingerprint": fingerprint(identity)}
