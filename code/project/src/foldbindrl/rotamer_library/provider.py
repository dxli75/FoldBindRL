"""Pluggable rotamer-feasibility boundary; deferred is never equivalent to feasible."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from enum import Enum
from typing import Protocol, runtime_checkable


class RotamerProviderError(ValueError):
    pass


class ProviderReadiness(str, Enum):
    READY = "READY"
    DEFERRED = "DEFERRED"


class RotamerGateMode(str, Enum):
    REQUIRE_READY = "REQUIRE_READY"
    ALLOW_DEFERRED_FOR_PIPELINE_BUILD = "ALLOW_DEFERRED_FOR_PIPELINE_BUILD"


@dataclass(frozen=True, slots=True)
class RotamerFeasibilityRequest:
    target_id: str
    scaffold_id: str
    pose_id: str
    residue_index: int
    residue_label: str
    amino_acid: str
    phi_degrees: float | None
    psi_degrees: float | None
    opportunity_value: float

    def __post_init__(self) -> None:
        if not all((self.target_id, self.scaffold_id, self.pose_id, self.residue_label)):
            raise RotamerProviderError("rotamer request identity fields must be non-empty")
        if self.residue_index < 0 or self.amino_acid not in "ACDEFGHIKLMNPQRSTVWY":
            raise RotamerProviderError("invalid residue index or amino-acid code")
        angles = (self.phi_degrees, self.psi_degrees)
        if any(value is not None and not math.isfinite(value) for value in angles):
            raise RotamerProviderError("backbone angles must be finite or absent")
        if not math.isfinite(self.opportunity_value) or self.opportunity_value < 0.0:
            raise RotamerProviderError("opportunity value must be finite and non-negative")

    @property
    def request_fingerprint(self) -> str:
        document = {name: getattr(self, name) for name in self.__dataclass_fields__}
        return hashlib.sha256(json.dumps(
            document, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()


@dataclass(frozen=True, slots=True)
class RotamerFeasibilityDecision:
    request_fingerprint: str
    provider_id: str
    provider_readiness: ProviderReadiness
    feasible: bool | None
    retained_rotamer_ids: tuple[str, ...]
    reason: str
    decision_fingerprint: str

    @classmethod
    def create(
        cls, *, request: RotamerFeasibilityRequest, provider_id: str,
        provider_readiness: ProviderReadiness, feasible: bool | None,
        retained_rotamer_ids: tuple[str, ...], reason: str,
    ) -> "RotamerFeasibilityDecision":
        if provider_readiness is ProviderReadiness.DEFERRED:
            if feasible is not None or retained_rotamer_ids:
                raise RotamerProviderError("deferred decision cannot claim feasibility or rotamers")
        elif (
            feasible is None
            or (feasible and not retained_rotamer_ids)
            or (feasible is False and retained_rotamer_ids)
        ):
            raise RotamerProviderError("ready decision must contain a definitive, evidenced result")
        core = {
            "contract": "rotamer-feasibility-decision-v1",
            "request_fingerprint": request.request_fingerprint,
            "provider_id": provider_id, "provider_readiness": provider_readiness.value,
            "feasible": feasible, "retained_rotamer_ids": retained_rotamer_ids,
            "reason": reason,
        }
        fingerprint = hashlib.sha256(json.dumps(
            core, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return cls(
            request.request_fingerprint, provider_id, provider_readiness,
            feasible, retained_rotamer_ids, reason, fingerprint,
        )


@runtime_checkable
class RotamerFeasibilityProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    @property
    def readiness(self) -> ProviderReadiness: ...

    def evaluate(self, request: RotamerFeasibilityRequest) -> RotamerFeasibilityDecision: ...


class DeferredRotamerFeasibilityProvider:
    """Explicitly records missing empirical data without inventing pass/fail evidence."""

    provider_id = "deferred-rotamer-provider-v1"
    readiness = ProviderReadiness.DEFERRED

    def __init__(self, reason: str = "REAL_ROTAMER_LIBRARY_AWAITING_LICENSE_APPROVAL") -> None:
        if not reason:
            raise RotamerProviderError("deferred reason must be non-empty")
        self.reason = reason

    def evaluate(self, request: RotamerFeasibilityRequest) -> RotamerFeasibilityDecision:
        return RotamerFeasibilityDecision.create(
            request=request, provider_id=self.provider_id,
            provider_readiness=self.readiness, feasible=None,
            retained_rotamer_ids=(), reason=self.reason,
        )


@dataclass(frozen=True, slots=True)
class RotamerGateOutcome:
    pipeline_build_continuable: bool
    rotamer_verified: bool
    production_mcts_eligible: bool
    status: str
    decision_fingerprint: str


class RotamerFeasibilityGate:
    def apply(
        self, decision: RotamerFeasibilityDecision, *, mode: RotamerGateMode,
    ) -> RotamerGateOutcome:
        if decision.provider_readiness is ProviderReadiness.DEFERRED:
            if mode is RotamerGateMode.REQUIRE_READY:
                raise RotamerProviderError(
                    "production rotamer gate requires READY provider; current status is DEFERRED"
                )
            return RotamerGateOutcome(True, False, False, "DEFERRED_NOT_EVALUATED", decision.decision_fingerprint)
        if decision.feasible:
            return RotamerGateOutcome(True, True, True, "PASS", decision.decision_fingerprint)
        return RotamerGateOutcome(False, True, False, "FAIL_NO_FEASIBLE_ROTAMER", decision.decision_fingerprint)
