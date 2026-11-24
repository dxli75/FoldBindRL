#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_query import (
    AdaptiveDecisionCacheIdentity,
    AdaptiveProviderIdentity,
    DEFAULT_ESCALATION_POLICY,
    DEFAULT_FIRST_TIER,
    DEFAULT_SECOND_TIER,
    EscalationClass,
    InitialQueryTraceSummary,
    TERMINAL_INFORMATION_FIELDS,
    assert_no_terminal_information,
)


def trace(*, excess, directional=0, clash=0):
    retained = 8
    return InitialQueryTraceSummary.create(
        request_fingerprint="a" * 64, geometry_fingerprint="b" * 64,
        provider_id="first-tier:test", provider_config_fingerprint="c" * 64,
        retained_candidate_count=retained, hard_clash_candidate_count=clash,
        coarse_pass_count=max(directional, 0 if excess is None else 1),
        directional_pass_count=directional,
        best_nonclashing_anchor_excess_angstrom=excess,
        all_top_candidates_clash=clash == retained,
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0l-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0l_result.resolve().read_bytes()
    r0l = json.loads(raw)
    if r0l.get("status") != "PASS" \
            or r0l.get("adaptive_two_tier_query_contract_ready") is not True:
        raise RuntimeError("R0L contract authorization differs")
    policy = DEFAULT_ESCALATION_POLICY
    examples = {
        "tier_a_near": trace(excess=0.5),
        "tier_a_directional": trace(excess=-0.1, directional=1),
        "tier_a_all_clash": trace(excess=None, clash=8),
        "tier_b": trace(excess=2.0),
        "tier_c": trace(excess=4.0),
        "incomplete": trace(excess=None, clash=0),
    }
    classifications = {name: policy.classify(value).value for name, value in examples.items()}
    escalation = {name: policy.should_escalate(value) for name, value in examples.items()}
    expected = {
        "tier_a_near": EscalationClass.TIER_A_NEAR_ANCHOR.value,
        "tier_a_directional": EscalationClass.TIER_A_SIMULTANEOUS.value,
        "tier_a_all_clash": EscalationClass.TIER_A_ALL_TOP_CANDIDATES_CLASH.value,
        "tier_b": EscalationClass.TIER_B_MODERATE_ANCHOR.value,
        "tier_c": EscalationClass.TIER_C_FAR_ANCHOR_CONTROL.value,
        "incomplete": EscalationClass.NOT_ELIGIBLE_INCOMPLETE_TRACE.value,
    }
    if classifications != expected:
        raise RuntimeError("adaptive classification boundary differs")
    if not all(escalation[name] for name in ("tier_a_near", "tier_a_directional", "tier_a_all_clash", "tier_b")):
        raise RuntimeError("eligible escalation boundary differs")
    if escalation["tier_c"] or escalation["incomplete"]:
        raise RuntimeError("control/incomplete trace escalated")
    provider = AdaptiveProviderIdentity.create(
        first_tier_provider_id="first-tier:test",
        second_tier_provider_id="second-tier:test",
        escalation_policy=policy,
    )
    identity = AdaptiveDecisionCacheIdentity.create(
        request_fingerprint="a" * 64, geometry_fingerprint="b" * 64,
        initial_decision_fingerprint="d" * 64,
        initial_trace_fingerprint=examples["tier_a_near"].trace_fingerprint,
        first_tier_config=DEFAULT_FIRST_TIER,
        second_tier_config=DEFAULT_SECOND_TIER,
        escalation_policy=policy, adaptive_provider=provider,
    )
    assert_no_terminal_information(examples["tier_a_near"].to_document().keys())
    result = {
        "contract": "stage121r0m-adaptive-two-tier-query-contract-audit-v1",
        "status": "PASS",
        "source_r0l_sha256": hashlib.sha256(raw).hexdigest(),
        "first_tier_config": {
            "maximum_candidates_per_amino_acid": DEFAULT_FIRST_TIER.maximum_candidates_per_amino_acid,
            "cumulative_probability": DEFAULT_FIRST_TIER.cumulative_probability,
            "maximum_active_positions": DEFAULT_FIRST_TIER.maximum_active_positions,
        },
        "second_tier_config": {
            "maximum_candidates_per_amino_acid": DEFAULT_SECOND_TIER.maximum_candidates_per_amino_acid,
            "cumulative_probability": DEFAULT_SECOND_TIER.cumulative_probability,
            "maximum_active_positions": DEFAULT_SECOND_TIER.maximum_active_positions,
        },
        "classifications": classifications,
        "escalation": escalation,
        "adaptive_provider_id": provider.provider_id,
        "decision_cache_key": identity.cache_key,
        "terminal_information_forbidden_fields": sorted(TERMINAL_INFORMATION_FIELDS),
        "bounded_negative_is_soft_evidence": True,
        "hard_mask_behavior_changed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0N_IMPLEMENT_ADAPTIVE_PROVIDER_WRAPPER_IN_SHADOW_MODE",
    }
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({"status": "PASS", "output": str(args.output.resolve())}, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
