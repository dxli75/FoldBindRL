#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0L -- read-only classification of combined Tier-A/B/C retry yield.
# It decides contract readiness only; no adaptive runtime is installed here.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0I_RESULT="${R0I_RESULT:-$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.json}"
R0J_RESULT="${R0J_RESULT:-$OUT_ROOT/121R0J_retry_yield_and_feature_wiring_readiness.json}"
R0K_RESULT="${R0K_RESULT:-$OUT_ROOT/121R0K_stratified_broader_retry_shadow_calibration.json}"
DEST="$PROJECT/scripts/diagnostics/classify_stratified_calibration_and_adaptive_query_readiness.py"
RESULT="$OUT_ROOT/121R0L_stratified_calibration_and_adaptive_query_readiness.json"
STDERR="$OUT_ROOT/121R0L_stratified_calibration_and_adaptive_query_readiness.stderr"
SUMMARY="$OUT_ROOT/121R0L_SUMMARY.txt"
LOG="$OUT_ROOT/121R0L_classify_stratified_calibration_and_adaptive_query_readiness.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0l_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0L_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_PROCESSING=READ_ONLY"
    echo "ADAPTIVE_QUERY_RUNTIME_WIRED=false"
    echo "MODEL_INPUT_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$report"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
for path in "$R0I_RESULT" "$R0J_RESULT" "$R0K_RESULT"; do
  test -f "$path" || fail 121 "REQUIRED_RESULT_MISSING:$path"
done

if test -f "$DEST"; then
  cp -p "$DEST" "$backup/classify_stratified_calibration_and_adaptive_query_readiness.py"
fi

cat >"$staged/scripts/diagnostics/classify_stratified_calibration_and_adaptive_query_readiness.py" <<'PY'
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
PY

PATCH_RC=0
install -m 750 \
  "$staged/scripts/diagnostics/classify_stratified_calibration_and_adaptive_query_readiness.py" \
  "$DEST" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$DEST" || SYNTAX_RC=$?

HELP_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" --help >/dev/null || HELP_RC=$?

RUN_RC=1
if test "$PATCH_RC" -eq 0 && test "$SYNTAX_RC" -eq 0 && test "$HELP_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" \
    --r0i-result "$R0I_RESULT" \
    --r0j-result "$R0J_RESULT" \
    --r0k-result "$R0K_RESULT" \
    --output "$RESULT" \
    >"$report/run.stdout" 2>"$STDERR"
  RUN_RC=$?
fi
cat "$report/run.stdout" >>"$LOG" 2>/dev/null || true
cat "$STDERR" >>"$LOG" 2>/dev/null || true

AUDIT_RC=1
if test "$RUN_RC" -eq 0; then
  "$PYTHON" - "$RESULT" "$PATCH_RC" "$SYNTAX_RC" "$HELP_RC" "$RUN_RC" \
    >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
if value.get("status") != "PASS" or value.get("combined_request_count") != 33:
    raise RuntimeError("R0L combined inventory differs")
if value.get("combined_rescued_feasible_count") != 2:
    raise RuntimeError("R0L combined rescue count differs")
if value.get("adaptive_two_tier_query_contract_ready") is not True:
    raise RuntimeError("adaptive query contract was not classified ready")
if value.get("adaptive_runtime_implementation_ready") is not False:
    raise RuntimeError("adaptive runtime was prematurely classified ready")
if value.get("model_feature_wiring_ready") is not False:
    raise RuntimeError("model feature wiring was prematurely enabled")
print("STAGE_121R0L_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY_STRATIFIED_CALIBRATION_CLASSIFICATION")
print("COMBINED_REQUEST_COUNT=" + str(value["combined_request_count"]))
print("COMBINED_RESCUED_FEASIBLE_COUNT=" + str(value["combined_rescued_feasible_count"]))
print("RETRY_RATE_ESTIMATES=" + json.dumps(value["retry_rate_estimates"], sort_keys=True))
print("ADAPTIVE_ELIGIBLE_MINUS_CONTROL_FRACTION=" + str(value["adaptive_eligible_minus_control_fraction"]))
print("PRIMARY_CLASSIFICATION=" + value["primary_classification"])
print("SECONDARY_CLASSIFICATION=" + value["secondary_classification"])
print("UNIVERSAL_BROADER_QUERY_DEFAULT_JUSTIFIED=false")
print("ADAPTIVE_TWO_TIER_QUERY_CONTRACT_READY=true")
print("ADAPTIVE_RUNTIME_IMPLEMENTATION_READY=false")
print("ADAPTIVE_RUNTIME_READINESS_BLOCKERS=" + json.dumps(value["adaptive_runtime_readiness_blockers"]))
print("DYNAMIC_FEATURE_POSITIVE_COUNT=" + str(value["dynamic_feature_positive_count"]))
print("MODEL_FEATURE_WIRING_READY=false")
print("TRAINING_RESUME_READY=false")
print("MODEL_READINESS_BLOCKERS=" + json.dumps(value["model_readiness_blockers"]))
print("HARD_MASK_READY=false")
print("ADAPTIVE_QUERY_RUNTIME_WIRED=false")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PATCH_RC=" + sys.argv[2])
print("SYNTAX_RC=" + sys.argv[3])
print("HELP_RC=" + sys.argv[4])
print("RUN_RC=" + sys.argv[5])
print("RESULT=/tmp/a_x/121R0L_stratified_calibration_and_adaptive_query_readiness.json")
print("STDERR=/tmp/a_x/121R0L_stratified_calibration_and_adaptive_query_readiness.stderr")
print("LOG=/tmp/a_x/121R0L_classify_stratified_calibration_and_adaptive_query_readiness.log")
PY
  AUDIT_RC=$?
fi

if test "$PATCH_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 \
    || test "$HELP_RC" -ne 0 || test "$RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  if test -f "$backup/classify_stratified_calibration_and_adaptive_query_readiness.py"; then
    install -m 750 \
      "$backup/classify_stratified_calibration_and_adaptive_query_readiness.py" "$DEST"
  else
    rm -f "$DEST"
  fi
  {
    echo "STAGE_121R0L_STATUS=FAIL"
    echo "RC=12139"
    echo "PATCH_RC=$PATCH_RC"
    echo "SYNTAX_RC=$SYNTAX_RC"
    echo "HELP_RC=$HELP_RC"
    echo "RUN_RC=$RUN_RC"
    echo "AUDIT_RC=$AUDIT_RC"
    echo "ROLLBACK_APPLIED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$report"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
exit 0
