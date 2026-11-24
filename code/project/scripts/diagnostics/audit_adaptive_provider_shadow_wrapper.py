#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
from types import SimpleNamespace

from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
from foldbindrl.mcts.adaptive_on_demand_query import DEFAULT_FIRST_TIER, InitialQueryTraceSummary


class Provider:
    def __init__(self, provider_id, feasible, marker):
        self.provider_id = provider_id
        self.feasible = feasible
        self.marker = marker
        self.calls = 0

    def evaluate(self, request, geometry):
        self.calls += 1
        return SimpleNamespace(
            request_fingerprint=request.request_fingerprint,
            provider_id=self.provider_id,
            feasible=self.feasible,
            decision_fingerprint=self.marker * 64,
        )


class TraceSource:
    def __init__(self, excess):
        self.excess = excess

    def summarize(self, *, request, geometry, initial_decision):
        return InitialQueryTraceSummary.create(
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            provider_id=initial_decision.provider_id,
            provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,
            retained_candidate_count=8, hard_clash_candidate_count=0,
            coarse_pass_count=1, directional_pass_count=0,
            best_nonclashing_anchor_excess_angstrom=self.excess,
            all_top_candidates_clash=False,
        )


def scenario(excess, second_feasible):
    first = Provider("first-tier:audit", False, "e")
    second = Provider("second-tier:audit", second_feasible, "f" if second_feasible else "d")
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first, second_tier_provider=second,
        trace_source=TraceSource(excess),
    )
    request = SimpleNamespace(request_fingerprint="a" * 64)
    geometry = SimpleNamespace(geometry_fingerprint="b" * 64)
    effective, observation = wrapper.evaluate_with_observation(request, geometry)
    return effective, observation, first.calls, second.calls


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0m-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0m_result.resolve().read_bytes()
    r0m = json.loads(raw)
    if r0m.get("status") != "PASS" or r0m.get("adaptive_query_runtime_wired") is not False:
        raise RuntimeError("R0M shadow boundary differs")
    rescued_effective, rescued_observation, first_calls, second_calls = scenario(0.5, True)
    control_effective, control_observation, control_first, control_second = scenario(4.0, True)
    if rescued_effective.feasible or not rescued_observation.rescued_feasible_in_shadow:
        raise RuntimeError("shadow rescue non-interference differs")
    if not rescued_observation.second_tier_called or (first_calls, second_calls) != (1, 1):
        raise RuntimeError("eligible second-tier routing differs")
    if control_observation.second_tier_called or (control_first, control_second) != (1, 0):
        raise RuntimeError("Tier-C no-escalation boundary differs")
    if control_effective.decision_fingerprint != control_observation.effective_decision_fingerprint:
        raise RuntimeError("control effective decision binding differs")
    result = {
        "contract": "stage121r0n-adaptive-provider-shadow-wrapper-audit-v1",
        "status": "PASS",
        "source_r0m_sha256": hashlib.sha256(raw).hexdigest(),
        "synthetic_scenario_count": 2,
        "eligible_second_tier_call_count": 1,
        "tier_c_second_tier_call_count": 0,
        "shadow_rescued_feasible_count": 1,
        "effective_decision_change_count": 0,
        "adaptive_provider_identity_ready": True,
        "adaptive_cache_identity_ready": True,
        "in_memory_observation_ledger_ready": True,
        "persistent_cache_written": False,
        "real_bbdep_shadow_canary_executed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0O_EXECUTE_REAL_BBDEP_ADAPTIVE_SHADOW_CANARY",
        "rescued_observation": rescued_observation.to_document(),
        "control_observation": control_observation.to_document(),
    }
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({"status": "PASS", "output": str(args.output.resolve())}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
