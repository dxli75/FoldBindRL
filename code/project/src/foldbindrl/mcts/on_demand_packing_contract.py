"""Mutation-scoped contract for physical rotamer/packing feasibility.

Packing validates a bounded proposal emitted by policy/PUCT.  It never defines the
legal action universe and never creates terminal truth or native-backup evidence.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass
from typing import Protocol, Sequence, runtime_checkable

from foldbindrl.runtime.static_geometry import StaticGeometryContext


ON_DEMAND_PACKING_REQUEST_CONTRACT = "on-demand-packing-request-v1"
ON_DEMAND_PACKING_DECISION_CONTRACT = "on-demand-packing-decision-v1"
PACKING_ROLE = "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


class OnDemandPackingError(ValueError):
    pass


def _sha(value: object) -> str:
    payload = (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()
    return hashlib.sha256(payload).hexdigest()


@dataclass(frozen=True, slots=True)
class OnDemandPackingRequest:
    contract: str
    context_id: str
    scaffold_id: str
    pose_id: str
    current_sequence: str
    position: int
    target_amino_acid: str
    remaining_budget: int
    mutation_history: tuple[tuple[int, str, str], ...]
    request_fingerprint: str

    @classmethod
    def create(
        cls, *, context_id: str, scaffold_id: str, pose_id: str,
        current_sequence: str, position: int, target_amino_acid: str,
        remaining_budget: int,
        mutation_history: Sequence[Sequence[object]] = (),
    ) -> "OnDemandPackingRequest":
        sequence = str(current_sequence).upper()
        amino_acid = str(target_amino_acid).upper()
        if not all(str(value).strip() for value in (context_id, scaffold_id, pose_id)):
            raise OnDemandPackingError("context, scaffold and pose identities must not be empty")
        if not sequence or any(value not in AMINO_ACID_ORDER for value in sequence):
            raise OnDemandPackingError("current sequence contains a non-canonical amino acid")
        if isinstance(position, bool) or not 0 <= position < len(sequence):
            raise OnDemandPackingError("mutation position is outside the current sequence")
        if amino_acid not in AMINO_ACID_ORDER or amino_acid == sequence[position]:
            raise OnDemandPackingError("target amino acid must be a canonical substitution")
        if isinstance(remaining_budget, bool) or remaining_budget < 1:
            raise OnDemandPackingError("remaining mutation budget must be positive")
        history = tuple((int(value[0]), str(value[1]), str(value[2])) for value in mutation_history)
        identity = {
            "contract": ON_DEMAND_PACKING_REQUEST_CONTRACT,
            "context_id": context_id, "scaffold_id": scaffold_id, "pose_id": pose_id,
            "current_sequence": sequence, "position": position,
            "target_amino_acid": amino_acid, "remaining_budget": remaining_budget,
            "mutation_history": [list(value) for value in history],
        }
        return cls(
            ON_DEMAND_PACKING_REQUEST_CONTRACT, context_id, scaffold_id, pose_id,
            sequence, position, amino_acid, remaining_budget, history, _sha(identity),
        )

    def __post_init__(self) -> None:
        if self.contract != ON_DEMAND_PACKING_REQUEST_CONTRACT \
                or len(self.request_fingerprint) != 64:
            raise OnDemandPackingError("on-demand packing request contract differs")


@dataclass(frozen=True, slots=True)
class OnDemandPackingDecision:
    contract: str
    request_fingerprint: str
    provider_id: str
    feasible: bool
    reason: str
    packing_fingerprints: tuple[str, ...]
    evaluated_candidate_count: int
    decision_fingerprint: str

    @classmethod
    def create(
        cls, *, request: OnDemandPackingRequest, provider_id: str,
        feasible: bool, reason: str, packing_fingerprints: Sequence[str] = (),
        evaluated_candidate_count: int,
    ) -> "OnDemandPackingDecision":
        packings = tuple(sorted(set(str(value) for value in packing_fingerprints)))
        if not str(provider_id).strip() or not str(reason).strip():
            raise OnDemandPackingError("provider identity and decision reason must not be empty")
        if isinstance(evaluated_candidate_count, bool) or evaluated_candidate_count < 0:
            raise OnDemandPackingError("evaluated candidate count must be non-negative")
        if any(len(value) != 64 for value in packings):
            raise OnDemandPackingError("packing fingerprints must be SHA256 identities")
        if feasible and not packings:
            raise OnDemandPackingError("feasible decision requires a real packing fingerprint")
        if not feasible and packings:
            raise OnDemandPackingError("rejected proposal cannot create a fake packing fingerprint")
        identity = {
            "contract": ON_DEMAND_PACKING_DECISION_CONTRACT,
            "request_fingerprint": request.request_fingerprint,
            "provider_id": provider_id, "feasible": bool(feasible), "reason": reason,
            "packing_fingerprints": list(packings),
            "evaluated_candidate_count": evaluated_candidate_count,
        }
        return cls(
            ON_DEMAND_PACKING_DECISION_CONTRACT, request.request_fingerprint,
            provider_id, bool(feasible), reason, packings,
            evaluated_candidate_count, _sha(identity),
        )


@runtime_checkable
class OnDemandPackingProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision: ...


class OnDemandPackingDecisionCache:
    """Run-local cache keyed by full sequence-state mutation identity."""

    def __init__(self) -> None:
        self._values: dict[str, OnDemandPackingDecision] = {}

    def get(self, request: OnDemandPackingRequest) -> OnDemandPackingDecision | None:
        return self._values.get(request.request_fingerprint)

    def put(
        self, request: OnDemandPackingRequest, decision: OnDemandPackingDecision,
    ) -> OnDemandPackingDecision:
        if decision.request_fingerprint != request.request_fingerprint:
            raise OnDemandPackingError("packing decision/request identity differs")
        incumbent = self._values.get(request.request_fingerprint)
        if incumbent is not None and incumbent.decision_fingerprint != decision.decision_fingerprint:
            raise OnDemandPackingError("non-deterministic packing decision for one request")
        self._values.setdefault(request.request_fingerprint, decision)
        return self._values[request.request_fingerprint]

    def __len__(self) -> int:
        return len(self._values)


__all__ = [
    "ON_DEMAND_PACKING_REQUEST_CONTRACT", "ON_DEMAND_PACKING_DECISION_CONTRACT",
    "PACKING_ROLE", "OnDemandPackingRequest", "OnDemandPackingDecision",
    "OnDemandPackingProvider", "OnDemandPackingDecisionCache", "OnDemandPackingError",
]
