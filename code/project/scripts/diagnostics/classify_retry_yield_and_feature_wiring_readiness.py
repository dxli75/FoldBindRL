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


def feature_audit(records: list[dict[str, Any]]) -> dict[str, Any]:
    documents = [item["broader_dynamic_evidence"] for item in records]
    names = documents[0].get("feature_names")
    if not isinstance(names, list) or len(names) != 10:
        raise RuntimeError("dynamic feature names are not Lx20x10")
    rows = []
    labels = []
    for document in documents:
        if document.get("feature_names") != names:
            raise RuntimeError("dynamic feature name ordering differs")
        vector = document.get("feature_vector")
        if not isinstance(vector, list) or len(vector) != len(names):
            raise RuntimeError("dynamic feature vector shape differs")
        rows.append([float(value) for value in vector])
        labels.append(1 if document.get("state") == "FEASIBLE" else 0)
    summaries = {}
    positives = [row for row, label in zip(rows, labels) if label == 1]
    negatives = [row for row, label in zip(rows, labels) if label == 0]
    for index, name in enumerate(names):
        column = [row[index] for row in rows]
        summaries[str(name)] = {
            "minimum": min(column),
            "median": statistics.median(column),
            "maximum": max(column),
            "unique_value_count": len(set(column)),
            "positive_mean": (
                sum(row[index] for row in positives) / len(positives)
                if positives else None
            ),
            "negative_mean": (
                sum(row[index] for row in negatives) / len(negatives)
                if negatives else None
            ),
        }
    informative = sum(value["unique_value_count"] > 1 for value in summaries.values())
    return {
        "feature_shape": "SPARSE_Lx20x10",
        "record_count": len(rows),
        "positive_count": len(positives),
        "bounded_negative_count": len(negatives),
        "informative_feature_count": informative,
        "constant_feature_count": len(names) - informative,
        "descriptive_only_due_to_single_positive": len(positives) == 1,
        "features": summaries,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0d-result", required=True, type=Path)
    parser.add_argument("--r0e-result", required=True, type=Path)
    parser.add_argument("--r0h-result", required=True, type=Path)
    parser.add_argument("--r0i-result", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    r0d_raw, r0d = load(args.r0d_result.resolve())
    r0e_raw, r0e = load(args.r0e_result.resolve())
    r0h_raw, r0h = load(args.r0h_result.resolve())
    r0i_raw, r0i = load(args.r0i_result.resolve())
    if not r0d.get("classification", {}).get("policy_physics_mismatch_confirmed"):
        raise RuntimeError("R0D mismatch classification is absent")
    if not r0e.get("classification", {}).get("feature_semantics_mismatch_confirmed"):
        raise RuntimeError("R0E feature-semantics classification is absent")
    if hashlib.sha256(r0h_raw).hexdigest() != r0i.get("source_plan_sha256"):
        raise RuntimeError("R0I is not bound to the current R0H plan")
    records = r0i.get("records")
    tier_a = r0h.get("tier_a_first_canary")
    if not isinstance(records, list) or len(records) != 9:
        raise RuntimeError("R0I record inventory differs from nine")
    if not isinstance(tier_a, list) or len(tier_a) != len(records):
        raise RuntimeError("R0H/R0I Tier-A inventory differs")
    expected = {str(item["dynamic_request_fingerprint"]) for item in tier_a}
    observed = {str(item["request_fingerprint"]) for item in records}
    # Dynamic identities include the provider configuration, whereas native
    # request identities do not. Bind records through the historical evidence.
    historical_fps = {
        str(item["provider_evidence_fingerprint"]) for item in tier_a
    }
    observed_historical_fps = {
        str(item["historical_provider_evidence_fingerprint"]) for item in records
    }
    if historical_fps != observed_historical_fps or len(expected) != 9 or len(observed) != 9:
        raise RuntimeError("R0H/R0I provenance inventory differs")

    yield_counts = Counter(
        str(item["retry_yield_classification"]) for item in records
    )
    rescued = int(yield_counts["RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"])
    no_gain = int(yield_counts["EXPANDED_ROTAMER_INVENTORY_NO_PHYSICAL_GAIN"]) \
        + int(yield_counts["NO_OBSERVED_GAIN"])
    if rescued != int(r0i.get("rescued_feasible_count", -1)):
        raise RuntimeError("R0I rescued count differs")
    if rescued + no_gain > len(records):
        raise RuntimeError("retry-yield counts are inconsistent")
    rescue_fraction = rescued / len(records)
    proposed_ratios = []
    for item in records:
        old = int(item["historical_candidate_count"])
        new = len(item["broader_proposed_action_trace"]["candidate_metrics"])
        if old <= 0 or new < old:
            raise RuntimeError("broader retry did not preserve candidate inventory")
        proposed_ratios.append(new / old)
    expansion = {
        "count": len(proposed_ratios),
        "minimum": min(proposed_ratios),
        "median": statistics.median(proposed_ratios),
        "maximum": max(proposed_ratios),
    }
    features = feature_audit(records)

    primary = "STATIC_OPPORTUNITY_FEATURE_SEMANTICS_MISMATCH"
    secondary = "BOUNDED_ROTAMER_SEARCH_TRUNCATION"
    mixed_cause = rescued > 0 and no_gain > 0
    blockers = [
        "ONLY_ONE_FEASIBLE_BROADER_RETRY_OBSERVATION",
        "TIER_A_SELECTION_BIAS",
        "TIER_B_NOT_EXECUTED",
        "TIER_C_CONTROL_NOT_EXECUTED",
        "NO_INDEPENDENT_GENERALIZATION_EVIDENCE",
    ]
    result = {
        "contract": "stage121r0j-retry-yield-and-feature-wiring-readiness-v1",
        "status": "PASS",
        "source_processing": "READ_ONLY_RETRY_YIELD_CLASSIFICATION",
        "source_sha256": {
            "r0d": hashlib.sha256(r0d_raw).hexdigest(),
            "r0e": hashlib.sha256(r0e_raw).hexdigest(),
            "r0h": hashlib.sha256(r0h_raw).hexdigest(),
            "r0i": hashlib.sha256(r0i_raw).hexdigest(),
        },
        "request_count": len(records),
        "retry_yield_counts": dict(sorted(yield_counts.items())),
        "rescued_feasible_count": rescued,
        "rescued_feasible_fraction": rescue_fraction,
        "no_physical_gain_count": no_gain,
        "mixed_cause_confirmed": mixed_cause,
        "primary_classification": primary,
        "secondary_classification": secondary,
        "search_truncation_demonstrated": rescued > 0,
        "search_truncation_is_complete_cause": no_gain == 0,
        "feature_semantics_mismatch_remains_primary": no_gain > rescued,
        "universal_broader_retry_as_default_justified": False,
        "candidate_inventory_expansion_ratio": expansion,
        "dynamic_feature_audit": features,
        "model_feature_wiring_ready": False,
        "training_resume_ready": False,
        "readiness_blockers": blockers,
        "recommended_runtime_design": (
            "ADAPTIVE_TWO_TIER_QUERY_DEFAULT_8_THEN_PROVENANCE_BOUND_BROADER_RETRY"
        ),
        "recommended_calibration": {
            "tier_b_shadow_sample_count": 12,
            "tier_c_control_sample_count": 12,
            "maximum_candidates_per_amino_acid": 32,
            "cumulative_probability": 0.995,
            "maximum_active_positions": 16,
            "execution_scope": "STRATIFIED_SHADOW_NO_TREE_MUTATION",
        },
        "hard_mask_ready": False,
        "bounded_negative_remains_soft_evidence": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "next_stage": "121R0K_EXECUTE_STRATIFIED_TIER_B_AND_TIER_C_SHADOW_CALIBRATION",
    }
    result["audit_fingerprint"] = sha(result)
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS",
        "primary_classification": primary,
        "secondary_classification": secondary,
        "rescued_feasible_fraction": rescue_fraction,
        "model_feature_wiring_ready": False,
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
