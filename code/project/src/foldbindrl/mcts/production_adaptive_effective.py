"""Construction of the effective adaptive provider from audited trace runtime."""
from pathlib import Path
from typing import Any
from .adaptive_on_demand_query import DEFAULT_FIRST_TIER,DEFAULT_SECOND_TIER,DEFAULT_ESCALATION_POLICY
from .effective_adaptive_on_demand_provider import EffectiveAdaptiveOnDemandProvider
from .production_adaptive_shadow import load_trace_runtime,instrument_first_tier

def build_production_effective_provider(*,first_tier_provider:Any,second_tier_provider:Any,
        exact_trace_runtime:Path,first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,escalation_policy=DEFAULT_ESCALATION_POLICY):
    runtime=load_trace_runtime(exact_trace_runtime)
    try: first,trace=instrument_first_tier(first_tier_provider,runtime,first_tier_config)
    except TypeError: first,trace=instrument_first_tier(first_tier_provider,runtime)
    return EffectiveAdaptiveOnDemandProvider(first_tier_provider=first,
        second_tier_provider=second_tier_provider,trace_source=trace,
        first_tier_config=first_tier_config,second_tier_config=second_tier_config,
        escalation_policy=escalation_policy)
