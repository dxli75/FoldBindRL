#!/usr/bin/env python3
import argparse
import collections
import hashlib
import json
from pathlib import Path

REQUIRED = {
    "contract", "adaptive_provider_id", "request_fingerprint",
    "geometry_fingerprint", "escalation_class", "escalation_requested",
    "second_tier_called", "rescued_feasible_in_shadow", "initial_decision_fingerprint",
    "effective_decision_fingerprint", "observation_fingerprint",
}
FEATURE_FIELDS = {
    "retained_candidate_count", "nonempty_sidechain_expansion_count",
    "coarse_pass_count", "directional_pass_count", "opportunity",
    "minimum_anchor_excess_angstrom", "minimum_receptor_distance_angstrom",
    "minimum_scaffold_distance_angstrom", "proposed_rotamer_count",
    "evaluated_candidate_count",
}
PROVENANCE_FIELDS = {
    "context_id", "root_id", "node_id", "position", "target_amino_acid",
    "current_sequence_fingerprint",
}

def load(path):
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--store-root", required=True)
    parser.add_argument("--canary-result", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    canary = load(Path(args.canary_result))
    search_reference = (
        canary.get("search_run_path")
        or canary.get("search_artifact")
        or canary.get("search_artifact_path")
        or canary.get("cache_path")
    )
    if search_reference:
        search_path = Path(str(search_reference))
    else:
        search_path = Path("/tmp/a_x/121R0S_search.json")
    if not search_path.is_file():
        sha = canary.get("search_artifact_sha256")
        if sha:
            search_path = Path(args.store_root).parents[0] / "production_mcts_search_runs" / (str(sha) + ".json")
    if not search_path.is_file():
        raise RuntimeError(f"bounded canary search artifact cannot be resolved: {search_path}")
    search = load(search_path)
    provider_id = str(search["on_demand_packing_provider_id"])
    documents = []
    invalid = []
    for path in sorted(Path(args.store_root).glob("*/*.json")):
        try:
            item = load(path)
            missing = sorted(REQUIRED - set(item))
            if missing:
                invalid.append({"path": str(path), "missing": missing})
                continue
            if path.stem != str(item["observation_fingerprint"]):
                invalid.append({"path": str(path), "reason": "filename fingerprint differs"})
                continue
            documents.append(item)
        except Exception as exc:
            invalid.append({"path": str(path), "reason": str(exc)})

    current = [x for x in documents if str(x["adaptive_provider_id"]) == provider_id]
    classes = collections.Counter(str(x["escalation_class"]) for x in current)
    second = [x for x in current if bool(x["second_tier_called"])]
    rescued = [x for x in current if bool(x["rescued_feasible_in_shadow"])]
    equivalent = all(
        str(x["initial_decision_fingerprint"]) == str(x["effective_decision_fingerprint"])
        for x in current
    )
    feature_complete = sum(FEATURE_FIELDS.issubset(x) for x in current)
    provenance_complete = sum(PROVENANCE_FIELDS.issubset(x) for x in current)
    request_count = int(search.get("on_demand_packing_request_count", 0))
    increment = int(canary.get("observation_count_increment", canary.get("observation_increment", 0)))
    misses = int(search.get("persistent_packing_miss_count", search.get("persistent_packing_cache_miss_count", 0)))
    hits = int(search.get("persistent_packing_disk_hit_count", 0)) + int(
        search.get("persistent_packing_memory_hit_count", 0)
    )
    miss_coverage = increment == misses if misses else False
    full_request_coverage = increment >= request_count if request_count else False
    result = {
        "status": "PASS",
        "contract": "stage121r0t-production-shadow-coverage-and-model-input-readiness-v1",
        "source_processing": "READ_ONLY_PERSISTENT_SHADOW_AUDIT",
        "store_inventory_count": len(documents),
        "invalid_document_count": len(invalid),
        "invalid_documents": invalid[:10],
        "provider_identity_count": len({str(x["adaptive_provider_id"]) for x in documents}),
        "current_provider_id": provider_id,
        "current_provider_observation_count": len(current),
        "unique_request_fingerprint_count": len({str(x["request_fingerprint"]) for x in current}),
        "unique_geometry_fingerprint_count": len({str(x["geometry_fingerprint"]) for x in current}),
        "escalation_class_counts": dict(sorted(classes.items())),
        "second_tier_call_count": len(second),
        "rescued_feasible_count": len(rescued),
        "second_tier_rescue_fraction": (len(rescued) / len(second)) if second else 0.0,
        "effective_decision_equivalence_verified": equivalent,
        "search_on_demand_request_count": request_count,
        "search_persistent_cache_hit_count": hits,
        "search_persistent_cache_miss_count": misses,
        "canary_observation_increment": increment,
        "cache_miss_observation_coverage_complete": miss_coverage,
        "all_request_observation_coverage_complete": full_request_coverage,
        "feature_payload_complete_count": feature_complete,
        "feature_payload_coverage_fraction": feature_complete / len(current) if current else 0.0,
        "search_provenance_complete_count": provenance_complete,
        "search_provenance_coverage_fraction": provenance_complete / len(current) if current else 0.0,
        "shadow_runtime_validated": bool(current) and equivalent and not invalid,
        "model_input_wiring_ready": False,
        "training_should_remain_paused": True,
        "blocking_reasons": [
            "PERSISTENT_OBSERVATION_FEATURE_PAYLOAD_ABSENT" if feature_complete < len(current) else None,
            "PERSISTENT_OBSERVATION_SEARCH_PROVENANCE_ABSENT" if provenance_complete < len(current) else None,
            "CACHE_HIT_REQUESTS_NOT_FULLY_REPRESENTED" if not full_request_coverage else None,
            "INSUFFICIENT_POSITIVE_AND_CONTEXT_DIVERSITY_FOR_MODEL_CALIBRATION",
        ],
        "next_stage": "121R0U_ENRICH_SHADOW_OBSERVATION_FEATURE_PROVENANCE_AND_CACHE_HIT_COVERAGE",
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
    }
    result["blocking_reasons"] = [x for x in result["blocking_reasons"] if x]
    Path(args.output).write_text(json.dumps(result, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(result, sort_keys=True))

if __name__ == "__main__":
    main()
