"""Contracts for selective escalation of on-demand rotamer queries."""
from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from enum import Enum
from typing import Any, Iterable


CONTRACT = "adaptive-two-tier-on-demand-query-v1"
TRACE_CONTRACT = "initial-on-demand-query-trace-summary-v1"
CACHE_IDENTITY_CONTRACT = "adaptive-query-decision-cache-identity-v1"
PROVIDER_IDENTITY_CONTRACT = "adaptive-on-demand-provider-identity-v1"
TERMINAL_INFORMATION_FIELDS = frozenset({
    "terminal_reward", "boltz_confidence", "esmfold_plddt", "af3_result",
    "mcts_backup_value", "future_terminal_status",
})


class AdaptiveQueryContractError(ValueError):
    pass


class EscalationClass(str, Enum):
    TIER_A_SIMULTANEOUS = "TIER_A_SIMULTANEOUS"
    TIER_A_NEAR_ANCHOR = "TIER_A_NEAR_ANCHOR"
    TIER_A_ALL_TOP_CANDIDATES_CLASH = "TIER_A_ALL_TOP_CANDIDATES_CLASH"
    TIER_B_MODERATE_ANCHOR = "TIER_B_MODERATE_ANCHOR"
    TIER_C_FAR_ANCHOR_CONTROL = "TIER_C_FAR_ANCHOR_CONTROL"
    NOT_ELIGIBLE_INCOMPLETE_TRACE = "NOT_ELIGIBLE_INCOMPLETE_TRACE"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def _fingerprint(value: object) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()


def _sha(value: str, name: str) -> str:
    converted = str(value)
    if len(converted) != 64 or any(item not in "0123456789abcdef" for item in converted):
        raise AdaptiveQueryContractError(f"{name} must be lowercase SHA256")
    return converted


@dataclass(frozen=True, slots=True)
class QueryTierConfig:
    maximum_candidates_per_amino_acid: int
    cumulative_probability: float
    maximum_active_positions: int

    def __post_init__(self) -> None:
        if isinstance(self.maximum_candidates_per_amino_acid, bool) \
                or self.maximum_candidates_per_amino_acid < 1:
            raise AdaptiveQueryContractError("candidate limit must be positive")
        if not math.isfinite(self.cumulative_probability) \
                or not 0.0 < self.cumulative_probability <= 1.0:
            raise AdaptiveQueryContractError("cumulative probability is invalid")
        if isinstance(self.maximum_active_positions, bool) \
                or self.maximum_active_positions < 1:
            raise AdaptiveQueryContractError("active-position limit must be positive")

    @property
    def config_fingerprint(self) -> str:
        return _fingerprint(asdict(self))


DEFAULT_FIRST_TIER = QueryTierConfig(8, 0.95, 16)
DEFAULT_SECOND_TIER = QueryTierConfig(32, 0.995, 16)


@dataclass(frozen=True, slots=True)
class InitialQueryTraceSummary:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    provider_id: str
    provider_config_fingerprint: str
    retained_candidate_count: int
    hard_clash_candidate_count: int
    coarse_pass_count: int
    directional_pass_count: int
    best_nonclashing_anchor_excess_angstrom: float | None
    all_top_candidates_clash: bool
    trace_fingerprint: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        provider_id: str, provider_config_fingerprint: str,
        retained_candidate_count: int, hard_clash_candidate_count: int,
        coarse_pass_count: int, directional_pass_count: int,
        best_nonclashing_anchor_excess_angstrom: float | None,
        all_top_candidates_clash: bool,
    ) -> "InitialQueryTraceSummary":
        retained = int(retained_candidate_count)
        clash = int(hard_clash_candidate_count)
        coarse = int(coarse_pass_count)
        directional = int(directional_pass_count)
        if retained < 0 or not 0 <= clash <= retained \
                or not 0 <= coarse <= retained or not 0 <= directional <= coarse:
            raise AdaptiveQueryContractError("initial trace counts are inconsistent")
        all_clash = bool(all_top_candidates_clash)
        if all_clash != (retained > 0 and clash == retained):
            raise AdaptiveQueryContractError("all-clash flag differs from candidate counts")
        excess = best_nonclashing_anchor_excess_angstrom
        if excess is not None:
            excess = float(excess)
            if not math.isfinite(excess):
                raise AdaptiveQueryContractError("anchor excess must be finite")
        if all_clash and excess is not None:
            raise AdaptiveQueryContractError("all-clash trace cannot have nonclashing excess")
        body = {
            "contract": TRACE_CONTRACT,
            "request_fingerprint": _sha(request_fingerprint, "request_fingerprint"),
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "provider_id": str(provider_id),
            "provider_config_fingerprint": _sha(
                provider_config_fingerprint, "provider_config_fingerprint"
            ),
            "retained_candidate_count": retained,
            "hard_clash_candidate_count": clash,
            "coarse_pass_count": coarse,
            "directional_pass_count": directional,
            "best_nonclashing_anchor_excess_angstrom": excess,
            "all_top_candidates_clash": all_clash,
        }
        if not body["provider_id"]:
            raise AdaptiveQueryContractError("provider identity is empty")
        return cls(**body, trace_fingerprint=_fingerprint(body))

    def to_document(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class AdaptiveEscalationPolicy:
    near_anchor_maximum_excess_angstrom: float = 1.0
    moderate_anchor_maximum_excess_angstrom: float = 3.0
    escalate_classes: tuple[EscalationClass, ...] = (
        EscalationClass.TIER_A_SIMULTANEOUS,
        EscalationClass.TIER_A_NEAR_ANCHOR,
        EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH,
        EscalationClass.TIER_B_MODERATE_ANCHOR,
    )

    def __post_init__(self) -> None:
        near = float(self.near_anchor_maximum_excess_angstrom)
        moderate = float(self.moderate_anchor_maximum_excess_angstrom)
        if not math.isfinite(near) or not math.isfinite(moderate) \
                or near < 0.0 or moderate <= near:
            raise AdaptiveQueryContractError("anchor escalation boundaries are invalid")
        if len(set(self.escalate_classes)) != len(self.escalate_classes):
            raise AdaptiveQueryContractError("escalation classes contain duplicates")
        forbidden = {
            EscalationClass.TIER_C_FAR_ANCHOR_CONTROL,
            EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE,
        }
        if any(item in forbidden for item in self.escalate_classes):
            raise AdaptiveQueryContractError("control/incomplete class cannot escalate")

    @property
    def policy_fingerprint(self) -> str:
        return _fingerprint({
            "contract": CONTRACT,
            "near_anchor_maximum_excess_angstrom": self.near_anchor_maximum_excess_angstrom,
            "moderate_anchor_maximum_excess_angstrom": self.moderate_anchor_maximum_excess_angstrom,
            "escalate_classes": [item.value for item in self.escalate_classes],
        })

    def classify(self, trace: InitialQueryTraceSummary) -> EscalationClass:
        if trace.directional_pass_count > 0:
            return EscalationClass.TIER_A_SIMULTANEOUS
        if trace.all_top_candidates_clash:
            return EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH
        excess = trace.best_nonclashing_anchor_excess_angstrom
        if excess is None:
            return EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE
        if excess <= self.near_anchor_maximum_excess_angstrom:
            return EscalationClass.TIER_A_NEAR_ANCHOR
        if excess <= self.moderate_anchor_maximum_excess_angstrom:
            return EscalationClass.TIER_B_MODERATE_ANCHOR
        return EscalationClass.TIER_C_FAR_ANCHOR_CONTROL

    def should_escalate(self, trace: InitialQueryTraceSummary) -> bool:
        return self.classify(trace) in self.escalate_classes


DEFAULT_ESCALATION_POLICY = AdaptiveEscalationPolicy()


@dataclass(frozen=True, slots=True)
class AdaptiveProviderIdentity:
    contract: str
    first_tier_provider_id: str
    second_tier_provider_id: str
    escalation_policy_fingerprint: str
    provider_id: str

    @classmethod
    def create(
        cls, *, first_tier_provider_id: str, second_tier_provider_id: str,
        escalation_policy: AdaptiveEscalationPolicy,
    ) -> "AdaptiveProviderIdentity":
        body = {
            "contract": PROVIDER_IDENTITY_CONTRACT,
            "first_tier_provider_id": str(first_tier_provider_id),
            "second_tier_provider_id": str(second_tier_provider_id),
            "escalation_policy_fingerprint": escalation_policy.policy_fingerprint,
        }
        if not body["first_tier_provider_id"] or not body["second_tier_provider_id"]:
            raise AdaptiveQueryContractError("tier provider identity is empty")
        return cls(**body, provider_id=f"adaptive-on-demand-v1:{_fingerprint(body)}")


@dataclass(frozen=True, slots=True)
class AdaptiveDecisionCacheIdentity:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    initial_decision_fingerprint: str
    initial_trace_fingerprint: str
    first_tier_config_fingerprint: str
    second_tier_config_fingerprint: str
    escalation_policy_fingerprint: str
    adaptive_provider_id: str
    cache_key: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        initial_decision_fingerprint: str, initial_trace_fingerprint: str,
        first_tier_config: QueryTierConfig, second_tier_config: QueryTierConfig,
        escalation_policy: AdaptiveEscalationPolicy,
        adaptive_provider: AdaptiveProviderIdentity,
    ) -> "AdaptiveDecisionCacheIdentity":
        if second_tier_config.maximum_candidates_per_amino_acid \
                <= first_tier_config.maximum_candidates_per_amino_acid:
            raise AdaptiveQueryContractError("second tier must expand candidate inventory")
        body = {
            "contract": CACHE_IDENTITY_CONTRACT,
            "request_fingerprint": _sha(request_fingerprint, "request_fingerprint"),
            "geometry_fingerprint": _sha(geometry_fingerprint, "geometry_fingerprint"),
            "initial_decision_fingerprint": _sha(
                initial_decision_fingerprint, "initial_decision_fingerprint"
            ),
            "initial_trace_fingerprint": _sha(
                initial_trace_fingerprint, "initial_trace_fingerprint"
            ),
            "first_tier_config_fingerprint": first_tier_config.config_fingerprint,
            "second_tier_config_fingerprint": second_tier_config.config_fingerprint,
            "escalation_policy_fingerprint": escalation_policy.policy_fingerprint,
            "adaptive_provider_id": adaptive_provider.provider_id,
        }
        return cls(**body, cache_key=_fingerprint(body))


def assert_no_terminal_information(fields: Iterable[str]) -> None:
    overlap = TERMINAL_INFORMATION_FIELDS.intersection(str(item) for item in fields)
    if overlap:
        raise AdaptiveQueryContractError(
            "adaptive query input contains forbidden terminal information: "
            + ",".join(sorted(overlap))
        )
