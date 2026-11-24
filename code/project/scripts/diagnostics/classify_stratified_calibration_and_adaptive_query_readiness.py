#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import math
import statistics
from collections import Counter
from pathlib import Path
from typing import Any


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def sha(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path: Path) -> tuple[bytes, dict[str, Any]]:
    raw = path.read_bytes()
    value = json.loads(raw)
    if not isinstance(value, dict) or value.get("status") != "PASS":
        raise RuntimeError(f"PASS JSON object required: {path}")
    return raw, value


def wilson(success: int, total: int, z: float = 1.959963984540054) -> dict[str, float]:
    if total <= 0 or success < 0 or success > total:
        raise ValueError("invalid binomial count")
    proportion = success / total
    denominator = 1.0 + z * z / total
    center = (proportion + z * z / (2.0 * total)) / denominator
    radius = z * math.sqrt(
        proportion * (1.0 - proportion) / total + z * z / (4.0 * total * total)
    ) / denominator
    return {
        "success_count": success,
        "total_count": total,
        "fraction": proportion,
        "wilson_95_lower": max(0.0, center - radius),
        "wilson_95_upper": min(1.0, center + radius),
    }


def expansion_summary(records: list[dict[str, Any]]) -> dict[str, Any]:
    ratios = []
    for item in records:
        old = int(item["historical_candidate_count"])
        new = len(item["broader_proposed_action_trace"]["candidate_metrics"])
        if old <= 0 or new < old:
            raise RuntimeError("candidate expansion inventory differs")
        ratios.append(new / old)
    return {
        "count": len(ratios),
        "minimum": min(ratios),
        "median": statistics.median(ratios),
        "maximum": max(ratios),
    }


def rescued(item: dict[str, Any]) -> bool:
    return item.get("retry_yield_classification") \
        == "RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0i-result", required=True, type=Path)
    parser.add_argument("--r0j-result", required=True, type=Path)
    parser.add_argument("--r0k-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    r0i_raw, r0i = load(args.r0i_result.resolve())
    r0j_raw, r0j = load(args.r0j_result.resolve())
    r0k_raw, r0k = load(args.r0k_result.resolve())
    if hashlib.sha256(r0i_raw).hexdigest() != r0j.get("source_sha256", {}).get("r0i"):
        raise RuntimeError("R0J is not bound to current R0I")
    if hashlib.sha256(r0j_raw).hexdigest() != r0k.get("source_r0j_sha256"):
        raise RuntimeError("R0K is not bound to current R0J")
    tier_a = r0i.get("records")
    calibration = r0k.get("records")
    if not isinstance(tier_a, list) or len(tier_a) != 9:
        raise RuntimeError("Tier-A inventory differs")
    if not isinstance(calibration, list) or len(calibration) != 24:
        raise RuntimeError("R0K calibration inventory differs")
    tier_b = [item for item in calibration if item.get("calibration_stratum") == "TIER_B"]
    tier_c = [
        item for item in calibration
        if item.get("calibration_stratum") == "TIER_C_CONTROL"
    ]
    if len(tier_b) != 12 or len(tier_c) != 12:
        raise RuntimeError("R0K stratum inventory differs")
    identities = [
        str(item["historical_provider_evidence_fingerprint"])
        for item in tier_a + tier_b + tier_c
    ]
    if len(set(identities)) != 33:
        raise RuntimeError("combined retry evidence identities are not unique")

    a_success = sum(rescued(item) for item in tier_a)
    b_success = sum(rescued(item) for item in tier_b)
    c_success = sum(rescued(item) for item in tier_c)
    if (a_success, b_success, c_success) != (1, 1, 0):
        raise RuntimeError("observed retry yields differ from audited result")
    eligible = tier_a + tier_b
    all_records = eligible + tier_c
    eligible_success = a_success + b_success
    all_success = eligible_success + c_success
    rates = {
        "tier_a": wilson(a_success, len(tier_a)),
        "tier_b": wilson(b_success, len(tier_b)),
        "tier_c_control": wilson(c_success, len(tier_c)),
        "adaptive_eligible_tier_a_plus_b": wilson(eligible_success, len(eligible)),
        "all_broader_retries": wilson(all_success, len(all_records)),
    }
    control_difference = rates["adaptive_eligible_tier_a_plus_b"]["fraction"] \
        - rates["tier_c_control"]["fraction"]
    positive_documents = [
        item["broader_dynamic_evidence"] for item in all_records if rescued(item)
    ]
    positive_context_count = len({
        str(item["broader_dynamic_evidence"]["context_id"]) for item in all_records if rescued(item)
    })
    positive_amino_acid_count = len({
        str(item["broader_dynamic_evidence"]["target_amino_acid"]) for item in all_records if rescued(item)
    })
    if len(positive_documents) != 2:
        raise RuntimeError("combined feasible feature evidence count differs")

    result = {
        "contract": "stage121r0l-stratified-calibration-adaptive-query-readiness-v1",
        "status": "PASS",
        "source_processing": "READ_ONLY_STRATIFIED_CALIBRATION_CLASSIFICATION",
        "source_sha256": {
            "r0i": hashlib.sha256(r0i_raw).hexdigest(),
            "r0j": hashlib.sha256(r0j_raw).hexdigest(),
            "r0k": hashlib.sha256(r0k_raw).hexdigest(),
        },
        "combined_request_count": len(all_records),
        "combined_rescued_feasible_count": all_success,
        "retry_rate_estimates": rates,
        "adaptive_eligible_minus_control_fraction": control_difference,
        "candidate_inventory_expansion_ratio": expansion_summary(all_records),
        "primary_classification": "STATIC_OPPORTUNITY_FEATURE_SEMANTICS_MISMATCH",
        "secondary_classification": "SELECTIVE_BOUNDED_ROTAMER_SEARCH_TRUNCATION",
        "tier_c_far_anchor_control_supported": c_success == 0,
        "universal_broader_query_default_justified": False,
        "adaptive_two_tier_query_contract_ready": True,
        "adaptive_runtime_implementation_ready": False,
        "adaptive_runtime_readiness_blockers": [
            "QUERY_ESCALATION_CONTRACT_NOT_IMPLEMENTED",
            "INITIAL_QUERY_TRACE_SUMMARY_NOT_PERSISTED_BY_RUNTIME",
            "ADAPTIVE_PROVIDER_IDENTITY_NOT_DEFINED",
            "ADAPTIVE_DECISION_CACHE_IDENTITY_NOT_DEFINED",
            "REAL_RUNTIME_CANARY_NOT_EXECUTED",
        ],
        "recommended_adaptive_query_contract": {
            "first_tier_maximum_candidates_per_amino_acid": 8,
            "first_tier_cumulative_probability": 0.95,
            "second_tier_maximum_candidates_per_amino_acid": 32,
            "second_tier_cumulative_probability": 0.995,
            "maximum_active_positions": 16,
            "escalate_tiers": [
                "TIER_A_SIMULTANEOUS",
                "TIER_A_NEAR_ANCHOR",
                "TIER_A_ALL_TOP_CANDIDATES_CLASH",
                "TIER_B_MODERATE_ANCHOR",
            ],
            "do_not_escalate_tiers": ["TIER_C_FAR_ANCHOR_CONTROL"],
            "bounded_negative_is_soft_evidence": True,
            "terminal_information_leakage_forbidden": True,
        },
        "dynamic_feature_positive_count": len(positive_documents),
        "dynamic_feature_positive_context_count": positive_context_count,
        "dynamic_feature_positive_amino_acid_count": positive_amino_acid_count,
        "model_feature_wiring_ready": False,
        "training_resume_ready": False,
        "model_readiness_blockers": [
            "ONLY_TWO_FEASIBLE_DYNAMIC_FEATURE_EXAMPLES",
            "POSITIVE_CONTEXT_COVERAGE_INSUFFICIENT",
            "POSITIVE_AMINO_ACID_COVERAGE_INSUFFICIENT",
            "NO_INDEPENDENT_DYNAMIC_FEATURE_VALIDATION_SET",
        ],
        "hard_mask_ready": False,
        "bounded_negative_remains_soft_evidence": True,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "next_stage": "121R0M_DESIGN_ADAPTIVE_TWO_TIER_ON_DEMAND_QUERY_CONTRACT",
    }
    result["audit_fingerprint"] = sha(result)
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS",
        "combined_request_count": len(all_records),
        "combined_rescued_feasible_count": all_success,
        "adaptive_two_tier_query_contract_ready": True,
        "model_feature_wiring_ready": False,
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
