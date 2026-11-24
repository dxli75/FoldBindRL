"""Production-safe construction primitives for adaptive BBDep shadow observation.

The effective decision remains the bounded first-tier decision.  The broader
second-tier query is observational only and its record is written by the sink.
"""
from __future__ import annotations

import importlib.util
import math
import sys
from pathlib import Path
from typing import Any

from foldbindrl.mcts.adaptive_on_demand_provider import (
    DEFAULT_FIRST_TIER,
    InitialQueryTraceSummary,
    ShadowAdaptiveOnDemandProvider,
)
from foldbindrl.mcts.adaptive_shadow_observation_store import (
    AdaptiveShadowObservationStore,
)


class ProductionAdaptiveShadowError(RuntimeError):
    pass


def load_trace_runtime(path: Path) -> Any:
    """Load the hash-bound exact metric tracer already audited by R0B."""
    path = path.resolve()
    if not path.is_file():
        raise ProductionAdaptiveShadowError("exact trace runtime is absent")
    spec = importlib.util.spec_from_file_location(
        "foldbindrl_runtime_exact_rejection_trace", path,
    )
    if spec is None or spec.loader is None:
        raise ProductionAdaptiveShadowError("exact trace runtime cannot be loaded")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    required = (
        "TraceSession", "CandidateProviderTrace", "ExpanderTrace", "CoarseTrace",
        "DirectionalTrace", "PackerTrace", "summarize_query",
    )
    if any(not hasattr(module, name) for name in required):
        raise ProductionAdaptiveShadowError("exact trace runtime contract differs")
    return module


class PreparedFirstTierProvider:
    """Prepare one trace session before every real first-tier evaluation."""
    def __init__(self, base: Any, trace: Any) -> None:
        self.base = base
        self.trace = trace

    @property
    def provider_id(self) -> str:
        return str(self.base.provider_id)

    def evaluate(self, request: Any, geometry: Any) -> Any:
        self.trace.prepare(self.base, request)
        return self.base.evaluate(request, geometry)

    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:
        return self.base.terminal_packing_evidence(fingerprint, sequence)

    def close(self) -> None:
        self.base.close()


class ExactInitialTraceSource:
    """Convert atom-level first-tier trace metrics into the adaptive contract."""
    def __init__(self, runtime: Any, trace: Any, first_tier_config: Any) -> None:
        self.runtime = runtime
        self.trace = trace
        self.first_tier_config = first_tier_config

    def summarize(self, *, request: Any, geometry: Any, initial_decision: Any) -> InitialQueryTraceSummary:
        # PREQUERY_EARLY_REJECTION_IS_INCOMPLETE_TRACE: these decisions are
        # returned before any BBDep candidate lookup, so an unconsumed prepared
        # query queue is expected and carries no negative physical label.
        prequery_reasons = {
            "REJECT_TOPOLOGY_LEGAL_MASK",
            "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
            "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",
        }
        if str(getattr(initial_decision, "reason", "")) in prequery_reasons:
            return InitialQueryTraceSummary.create(
                request_fingerprint=str(request.request_fingerprint),
                geometry_fingerprint=str(geometry.geometry_fingerprint),
                provider_id=str(initial_decision.provider_id),
                provider_config_fingerprint=self.first_tier_config.config_fingerprint,
                retained_candidate_count=0, hard_clash_candidate_count=0,
                coarse_pass_count=0, directional_pass_count=0,
                best_nonclashing_anchor_excess_angstrom=None,
                all_top_candidates_clash=False,
            )
        if self.trace.query_index != len(self.trace.query_queue):
            raise ProductionAdaptiveShadowError("first-tier trace inventory is incomplete")
        values = [self.runtime.summarize_query(item) for item in self.trace.queries]
        proposed = [item for item in values if item.get("is_proposed_action")]
        if len(proposed) != 1:
            raise ProductionAdaptiveShadowError("one proposed-action trace is required")
        value = proposed[0]
        candidates = value.get("candidate_metrics")
        # ABSENT_CANDIDATE_METRICS_NORMALIZED_TO_EMPTY: summarize_query omits
        # this optional field when rejection precedes candidate generation.
        if candidates is None:
            candidates = []
        if not isinstance(candidates, list):
            raise ProductionAdaptiveShadowError("proposed candidate metrics contract differs")
        # EARLY_REJECTION_EMPTY_TRACE_IS_INCOMPLETE: topology/opportunity
        # rejection occurs before rotamer expansion.  It is valid incomplete
        # evidence and must never trigger a broader query or abort search.
        if not candidates:
            return InitialQueryTraceSummary.create(
                request_fingerprint=str(request.request_fingerprint),
                geometry_fingerprint=str(geometry.geometry_fingerprint),
                provider_id=str(initial_decision.provider_id),
                provider_config_fingerprint=self.first_tier_config.config_fingerprint,
                retained_candidate_count=0, hard_clash_candidate_count=0,
                coarse_pass_count=0, directional_pass_count=0,
                best_nonclashing_anchor_excess_angstrom=None,
                all_top_candidates_clash=False,
            )
        hard_clash = sum(item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates)
        margins = []
        for item in candidates:
            if item.get("coarse_status") == "FAIL_HARD_CLASH":
                continue
            closest = item.get("closest_to_satisfied_anchor")
            excess = closest.get("distance_excess_angstrom") if isinstance(closest, dict) else None
            if isinstance(excess, (int, float)) and math.isfinite(float(excess)):
                margins.append(float(excess))
        return InitialQueryTraceSummary.create(
            request_fingerprint=str(request.request_fingerprint),
            geometry_fingerprint=str(geometry.geometry_fingerprint),
            provider_id=str(initial_decision.provider_id),
            provider_config_fingerprint=self.first_tier_config.config_fingerprint,
            retained_candidate_count=len(candidates),
            hard_clash_candidate_count=hard_clash,
            coarse_pass_count=int(value.get("coarse_pass_count", 0)),
            directional_pass_count=int(value.get("directional_pass_count", 0)),
            best_nonclashing_anchor_excess_angstrom=min(margins) if margins else None,
            all_top_candidates_clash=hard_clash == len(candidates),
        )


def instrument_first_tier(base: Any, runtime: Any, first_tier_config: Any) -> tuple[PreparedFirstTierProvider, ExactInitialTraceSource]:
    trace = runtime.TraceSession()
    base._candidate_provider = runtime.CandidateProviderTrace(base._candidate_provider, trace)
    base._expander = runtime.ExpanderTrace(base._expander, trace)
    base._coarse = runtime.CoarseTrace(base._coarse, trace)
    base._directional = runtime.DirectionalTrace(base._directional, trace)
    base._packer = runtime.PackerTrace(base._packer, trace)
    return PreparedFirstTierProvider(base, trace), ExactInitialTraceSource(runtime, trace, first_tier_config)


def build_production_shadow_provider(
    *, first_tier_provider: Any, second_tier_provider: Any,
    exact_trace_runtime: Path, observation_store_root: Path,
    first_tier_config: Any, second_tier_config: Any,
) -> ShadowAdaptiveOnDemandProvider:
    runtime = load_trace_runtime(exact_trace_runtime)
    first, trace_source = instrument_first_tier(first_tier_provider, runtime, first_tier_config)
    store = AdaptiveShadowObservationStore(observation_store_root)
    return ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first,
        second_tier_provider=second_tier_provider,
        trace_source=trace_source,
        observation_sink=store,
        first_tier_config=first_tier_config,
        second_tier_config=second_tier_config,
    )
