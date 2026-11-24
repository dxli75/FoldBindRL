#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path
from typing import Any

from foldbindrl.mcts.dynamic_feasibility_retry import (
    RETRY_CONTRACT,
    classify_retry,
    feature_information,
)


def load(path: Path) -> tuple[bytes, dict[str, Any]]:
    raw = path.read_bytes()
    value = json.loads(raw)
    if not isinstance(value, dict) or value.get("status") != "PASS":
        raise RuntimeError(f"PASS JSON object required: {path}")
    return raw, value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0c-result", required=True)
    parser.add_argument("--r0g-result", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    r0c_raw, r0c = load(Path(args.r0c_result).resolve())
    r0g_raw, r0g = load(Path(args.r0g_result).resolve())
    records = r0c.get("records")
    evidence_documents = r0g.get("evidence")
    feature_names = r0g.get("feature_names")
    if not isinstance(records, list) or len(records) != 80:
        raise RuntimeError("R0C record inventory differs from 80")
    if not isinstance(evidence_documents, list) or len(evidence_documents) != 80:
        raise RuntimeError("R0G evidence inventory differs from 80")
    if not isinstance(feature_names, list) or len(feature_names) != 10:
        raise RuntimeError("R0G feature names are not Lx20x10")

    r0c_by_provider = {str(item["provider_evidence_fingerprint"]): item for item in records}
    if len(r0c_by_provider) != 80:
        raise RuntimeError("R0C provider evidence identities are not unique")
    vectors = []
    portfolio_records = []
    tier_counts = Counter()
    tier_counts_unique = Counter()
    cache_rows = {}
    duplicate_count = 0
    for linked in evidence_documents:
        provider_fp = str(linked["provider_evidence_fingerprint"])
        source = r0c_by_provider.get(provider_fp)
        if source is None:
            raise RuntimeError("R0G evidence link is absent from R0C")
        dynamic = linked.get("dynamic_evidence")
        if not isinstance(dynamic, dict):
            raise RuntimeError("R0G dynamic evidence document is missing")
        vector = dynamic.get("feature_vector")
        if not isinstance(vector, list) or len(vector) != 10:
            raise RuntimeError("R0G feature vector is not length 10")
        vectors.append(vector)
        classification = classify_retry(source["proposed_action_trace"])
        tier_counts[classification.tier.value] += 1
        row = {
            "dynamic_request_fingerprint": dynamic["request_fingerprint"],
            "dynamic_evidence_fingerprint": dynamic["evidence_fingerprint"],
            "provider_evidence_fingerprint": provider_fp,
            "node_id": linked["node_id"],
            "root_id": linked["root_id"],
            "context_id": dynamic["context_id"],
            "current_sequence_sha256": dynamic["current_sequence_sha256"],
            "position": dynamic["position"],
            "target_amino_acid": dynamic["target_amino_acid"],
            "tier": classification.tier.value,
            "first_canary_eligible": classification.first_canary_eligible,
            "best_nonclashing_anchor_excess_angstrom": (
                classification.best_nonclashing_anchor_excess_angstrom
            ),
            "directional_pass_count": classification.directional_pass_count,
            "candidate_count": classification.candidate_count,
            "hard_clash_candidate_count": classification.hard_clash_candidate_count,
        }
        incumbent = cache_rows.get(dynamic["request_fingerprint"])
        if incumbent is None:
            cache_rows[dynamic["request_fingerprint"]] = row
            tier_counts_unique[classification.tier.value] += 1
        else:
            duplicate_count += 1
            comparable = (
                "dynamic_evidence_fingerprint", "tier",
                "best_nonclashing_anchor_excess_angstrom", "directional_pass_count",
                "candidate_count", "hard_clash_candidate_count",
            )
            if any(incumbent[key] != row[key] for key in comparable):
                raise RuntimeError("duplicate dynamic request has conflicting retry evidence")
        portfolio_records.append(row)

    information = feature_information(feature_names, vectors)
    unique_records = sorted(
        cache_rows.values(),
        key=lambda value: (
            value["tier"], value["context_id"], value["position"],
            value["target_amino_acid"], value["dynamic_request_fingerprint"],
        ),
    )
    tier_a = [value for value in unique_records if value["first_canary_eligible"]]
    tier_b = [value for value in unique_records if value["tier"] == "TIER_B_MODERATE_ANCHOR"]
    tier_c = [value for value in unique_records if value["tier"] == "TIER_C_FAR_ANCHOR_CONTROL"]
    evidence_states = r0g.get("evidence_state_counts", {})
    single_class = len([key for key, count in evidence_states.items() if int(count) > 0]) == 1
    model_wiring_ready = (
        not single_class
        and information["informative_feature_count"] >= 5
        and any(value[0] > 0.0 for value in vectors)
    )

    result = {
        "contract": "stage121r0h-shadow-information-and-retry-coverage-audit-v1",
        "retry_contract": RETRY_CONTRACT,
        "status": "PASS",
        "source_processing": "READ_ONLY_SHADOW_INFORMATION_AND_RETRY_PLANNING",
        "source_r0c_sha256": hashlib.sha256(r0c_raw).hexdigest(),
        "source_r0g_sha256": hashlib.sha256(r0g_raw).hexdigest(),
        "linked_record_count": len(portfolio_records),
        "unique_dynamic_request_count": len(unique_records),
        "duplicate_dynamic_request_count": duplicate_count,
        "feature_information": information,
        "single_class_shadow_batch": single_class,
        "model_wiring_ready": model_wiring_ready,
        "retry_tier_counts_linked": dict(sorted(tier_counts.items())),
        "retry_tier_counts_unique": dict(sorted(tier_counts_unique.items())),
        "tier_a_first_canary_count": len(tier_a),
        "tier_b_deferred_count": len(tier_b),
        "tier_c_control_pool_count": len(tier_c),
        "tier_a_recommended_config": {
            "maximum_candidates_per_amino_acid": 32,
            "cumulative_probability": 0.995,
            "maximum_active_positions": 16,
            "minimum_packed_positions": 2,
            "execution_scope": "SHADOW_ONLY_NO_TREE_MUTATION",
        },
        "broader_retry_executed": False,
        "shadow_mode": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "gpu_required": False,
        "next_stage": "121R0I_EXECUTE_TIER_A_BROADER_RETRY_SHADOW_CANARY",
        "tier_a_first_canary": tier_a,
        "tier_b_deferred": tier_b,
        "tier_c_control_pool": tier_c,
        "linked_retry_records": portfolio_records,
    }
    fingerprint_source = dict(result)
    for key in (
        "tier_a_first_canary", "tier_b_deferred", "tier_c_control_pool",
        "linked_retry_records",
    ):
        fingerprint_source.pop(key)
    result["audit_fingerprint"] = hashlib.sha256(
        json.dumps(fingerprint_source, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": result["status"],
        "unique_dynamic_request_count": result["unique_dynamic_request_count"],
        "informative_feature_count": information["informative_feature_count"],
        "single_class_shadow_batch": single_class,
        "model_wiring_ready": model_wiring_ready,
        "tier_a_first_canary_count": len(tier_a),
        "tier_b_deferred_count": len(tier_b),
        "tier_c_control_pool_count": len(tier_c),
        "output": str(Path(args.output)),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
