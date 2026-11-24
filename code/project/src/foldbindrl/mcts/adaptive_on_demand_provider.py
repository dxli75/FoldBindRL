"""Non-interfering shadow wrapper for adaptive on-demand packing queries."""
from __future__ import annotations

import hashlib
import json
import threading
from dataclasses import asdict, dataclass
from typing import Any, Protocol, runtime_checkable

from .adaptive_on_demand_query import (
    AdaptiveDecisionCacheIdentity,
    AdaptiveEscalationPolicy,
    AdaptiveProviderIdentity,
    AdaptiveQueryContractError,
    DEFAULT_ESCALATION_POLICY,
    DEFAULT_FIRST_TIER,
    DEFAULT_SECOND_TIER,
    InitialQueryTraceSummary,
    QueryTierConfig,
    assert_no_terminal_information,
)


SHADOW_OBSERVATION_CONTRACT = "adaptive-on-demand-shadow-observation-v1"
SHADOW_PROVIDER_CONTRACT = "adaptive-on-demand-shadow-provider-v1"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def _fingerprint(value: object) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()


@runtime_checkable
class PackingDecisionProvider(Protocol):
    @property
    def provider_id(self) -> str: ...

    def evaluate(self, request: Any, geometry: Any) -> Any: ...


@runtime_checkable
class InitialQueryTraceSource(Protocol):
    def summarize(
        self, *, request: Any, geometry: Any, initial_decision: Any,
    ) -> InitialQueryTraceSummary: ...


@dataclass(frozen=True, slots=True)
class AdaptiveShadowObservation:
    contract: str
    request_fingerprint: str
    geometry_fingerprint: str
    adaptive_provider_id: str
    escalation_class: str
    escalation_requested: bool
    second_tier_called: bool
    initial_decision_fingerprint: str
    second_tier_decision_fingerprint: str | None
    effective_decision_fingerprint: str
    rescued_feasible_in_shadow: bool
    cache_key: str | None
    trace_fingerprint: str
    observation_fingerprint: str

    @classmethod
    def create(
        cls, *, request_fingerprint: str, geometry_fingerprint: str,
        adaptive_provider_id: str, escalation_class: str,
        escalation_requested: bool, second_tier_called: bool,
        initial_decision_fingerprint: str,
        second_tier_decision_fingerprint: str | None,
        effective_decision_fingerprint: str,
        rescued_feasible_in_shadow: bool, cache_key: str | None,
        trace_fingerprint: str,
    ) -> "AdaptiveShadowObservation":
        if bool(escalation_requested) != bool(second_tier_called):
            raise AdaptiveQueryContractError(
                "shadow escalation request/call state differs"
            )
        if second_tier_called != (second_tier_decision_fingerprint is not None):
            raise AdaptiveQueryContractError("second-tier decision presence differs")
        if second_tier_called != (cache_key is not None):
            raise AdaptiveQueryContractError("adaptive cache identity presence differs")
        if effective_decision_fingerprint != initial_decision_fingerprint:
            raise AdaptiveQueryContractError(
                "shadow effective decision must remain the initial decision"
            )
        if rescued_feasible_in_shadow and not second_tier_called:
            raise AdaptiveQueryContractError("shadow rescue requires second-tier call")
        body = {
            "contract": SHADOW_OBSERVATION_CONTRACT,
            "request_fingerprint": str(request_fingerprint),
            "geometry_fingerprint": str(geometry_fingerprint),
            "adaptive_provider_id": str(adaptive_provider_id),
            "escalation_class": str(escalation_class),
            "escalation_requested": bool(escalation_requested),
            "second_tier_called": bool(second_tier_called),
            "initial_decision_fingerprint": str(initial_decision_fingerprint),
            "second_tier_decision_fingerprint": second_tier_decision_fingerprint,
            "effective_decision_fingerprint": str(effective_decision_fingerprint),
            "rescued_feasible_in_shadow": bool(rescued_feasible_in_shadow),
            "cache_key": cache_key,
            "trace_fingerprint": str(trace_fingerprint),
        }
        return cls(**body, observation_fingerprint=_fingerprint(body))

    def to_document(self) -> dict[str, Any]:
        return asdict(self)


class ShadowAdaptiveOnDemandProvider:
    """Evaluate a second tier when eligible while returning tier one unchanged."""

    contract = SHADOW_PROVIDER_CONTRACT
    shadow_mode = True

    def __init__(
        self, *, first_tier_provider: PackingDecisionProvider,
        second_tier_provider: PackingDecisionProvider,
        trace_source: InitialQueryTraceSource,
        first_tier_config: QueryTierConfig = DEFAULT_FIRST_TIER,
        second_tier_config: QueryTierConfig = DEFAULT_SECOND_TIER,
        escalation_policy: AdaptiveEscalationPolicy = DEFAULT_ESCALATION_POLICY,
        observation_sink: Any | None = None,
    ) -> None:
        if not isinstance(first_tier_provider, PackingDecisionProvider):
            raise TypeError("first-tier provider contract differs")
        if not isinstance(second_tier_provider, PackingDecisionProvider):
            raise TypeError("second-tier provider contract differs")
        if not isinstance(trace_source, InitialQueryTraceSource):
            raise TypeError("initial trace source contract differs")
        if second_tier_config.maximum_candidates_per_amino_acid \
                <= first_tier_config.maximum_candidates_per_amino_acid:
            raise AdaptiveQueryContractError("second tier does not expand inventory")
        self.first_tier_provider = first_tier_provider
        self.second_tier_provider = second_tier_provider
        self.trace_source = trace_source
        self.first_tier_config = first_tier_config
        self.second_tier_config = second_tier_config
        self.escalation_policy = escalation_policy
        if observation_sink is not None and not callable(getattr(observation_sink, 'put', None)):
            raise TypeError('observation sink must provide put(observation)')
        self.observation_sink = observation_sink
        self.identity = AdaptiveProviderIdentity.create(
            first_tier_provider_id=first_tier_provider.provider_id,
            second_tier_provider_id=second_tier_provider.provider_id,
            escalation_policy=escalation_policy,
        )
        self._observations: dict[str, AdaptiveShadowObservation] = {}
        self._lock = threading.RLock()

    @property
    def provider_id(self) -> str:
        return self.identity.provider_id

    @property
    def effective_provider_id(self) -> str:
        """Provider identity of the deliberately preserved first-tier decision."""
        return str(self.first_tier_provider.provider_id)

    @property
    def observations(self) -> tuple[AdaptiveShadowObservation, ...]:
        with self._lock:
            return tuple(
                self._observations[key] for key in sorted(self._observations)
            )

    def evaluate(self, request: Any, geometry: Any) -> Any:
        effective, _ = self.evaluate_with_observation(request, geometry)
        return effective

    def evaluate_with_observation(
        self, request: Any, geometry: Any,
    ) -> tuple[Any, AdaptiveShadowObservation]:
        request_fingerprint = str(request.request_fingerprint)
        geometry_fingerprint = str(geometry.geometry_fingerprint)
        initial = self.first_tier_provider.evaluate(request, geometry)
        self._validate_decision(initial, request_fingerprint, "initial")
        trace = self.trace_source.summarize(
            request=request, geometry=geometry, initial_decision=initial,
        )
        if not isinstance(trace, InitialQueryTraceSummary):
            raise AdaptiveQueryContractError("trace source returned wrong contract")
        assert_no_terminal_information(trace.to_document().keys())
        if trace.request_fingerprint != request_fingerprint \
                or trace.geometry_fingerprint != geometry_fingerprint:
            raise AdaptiveQueryContractError("trace request/geometry identity differs")
        if trace.provider_id != self.first_tier_provider.provider_id \
                or trace.provider_config_fingerprint \
                != self.first_tier_config.config_fingerprint:
            raise AdaptiveQueryContractError("trace first-tier provider binding differs")

        escalation_class = self.escalation_policy.classify(trace)
        should_escalate = (
            not bool(initial.feasible)
            and self.escalation_policy.should_escalate(trace)
        )
        second = None
        cache_identity = None
        rescued = False
        if should_escalate:
            cache_identity = AdaptiveDecisionCacheIdentity.create(
                request_fingerprint=request_fingerprint,
                geometry_fingerprint=geometry_fingerprint,
                initial_decision_fingerprint=str(initial.decision_fingerprint),
                initial_trace_fingerprint=trace.trace_fingerprint,
                first_tier_config=self.first_tier_config,
                second_tier_config=self.second_tier_config,
                escalation_policy=self.escalation_policy,
                adaptive_provider=self.identity,
            )
            second = self.second_tier_provider.evaluate(request, geometry)
            self._validate_decision(second, request_fingerprint, "second-tier")
            rescued = bool(second.feasible) and not bool(initial.feasible)

        observation = AdaptiveShadowObservation.create(
            request_fingerprint=request_fingerprint,
            geometry_fingerprint=geometry_fingerprint,
            adaptive_provider_id=self.provider_id,
            escalation_class=escalation_class.value,
            escalation_requested=should_escalate,
            second_tier_called=second is not None,
            initial_decision_fingerprint=str(initial.decision_fingerprint),
            second_tier_decision_fingerprint=(
                None if second is None else str(second.decision_fingerprint)
            ),
            effective_decision_fingerprint=str(initial.decision_fingerprint),
            rescued_feasible_in_shadow=rescued,
            cache_key=None if cache_identity is None else cache_identity.cache_key,
            trace_fingerprint=trace.trace_fingerprint,
        )
        with self._lock:
            incumbent = self._observations.get(observation.observation_fingerprint)
            if incumbent is not None and incumbent != observation:
                raise AdaptiveQueryContractError("conflicting shadow observation")
            self._observations[observation.observation_fingerprint] = observation
        if self.observation_sink is not None:
            enriched_put = getattr(self.observation_sink, "put_enriched", None)
            if callable(enriched_put):
                enriched_put(
                    observation=observation, request=request, geometry=geometry,
                    initial_decision=initial, initial_trace=trace,
                    second_tier_decision=second,
                )
            else:
                self.observation_sink.put(observation)
        # Critical shadow boundary: never substitute the second-tier decision.
        return initial, observation

    def record_persistent_cache_hit(self, *, request, geometry, decision, query_key):
        from dataclasses import asdict
        import hashlib, json, os, tempfile
        from pathlib import Path
        from foldbindrl.mcts.search_provenance_transport import current_search_action_provenance
        provenance=current_search_action_provenance()
        if provenance is None or self.observation_sink is None: return None
        root=Path(self.observation_sink.root).parent / "adaptive_cache_hit_provenance"
        body={"contract":"adaptive-cache-hit-provenance-rebinding-v1","query_key":str(query_key),
              "request_fingerprint":str(request.request_fingerprint),"geometry_fingerprint":str(geometry.geometry_fingerprint),
              "decision_fingerprint":str(decision.decision_fingerprint),"adaptive_provider_id":self.provider_id,
              "provenance":asdict(provenance),"physical_decision_recomputed":False}
        payload=json.dumps(body,sort_keys=True,separators=(",",":")).encode()+b"\n"
        fp=hashlib.sha256(payload).hexdigest(); destination=root/fp[:2]/(fp+".json"); destination.parent.mkdir(parents=True,exist_ok=True)
        if not destination.exists():
            with tempfile.NamedTemporaryFile(mode="wb",dir=destination.parent,delete=False) as h:
                name=h.name; h.write(payload); h.flush(); os.fsync(h.fileno())
            os.replace(name,destination)
        return str(destination)

    @staticmethod
    def _validate_decision(decision: Any, request_fingerprint: str, name: str) -> None:
        required = (
            "request_fingerprint", "provider_id", "feasible",
            "decision_fingerprint",
        )
        if any(not hasattr(decision, field) for field in required):
            raise AdaptiveQueryContractError(f"{name} decision contract differs")
        if str(decision.request_fingerprint) != request_fingerprint:
            raise AdaptiveQueryContractError(f"{name} decision request differs")

    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:
        source = self.first_tier_provider
        method = getattr(source, "terminal_packing_evidence", None)
        if not callable(method):
            raise AdaptiveQueryContractError("first-tier terminal packing evidence is unavailable")
        return method(fingerprint, sequence)

    def close(self) -> None:
        seen: set[int] = set()
        for provider in (self.first_tier_provider, self.second_tier_provider):
            if id(provider) in seen:
                continue
            seen.add(id(provider))
            close = getattr(provider, "close", None)
            if callable(close):
                close()
