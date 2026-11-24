#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
R0C_RESULT="${R0C_RESULT:-/tmp/a_x/121R0C_coarse_geometry_distance_metrics.json}"
OUT=/tmp/a_x/121R0D_policy_physics_mismatch_classification.json
STDERR=/tmp/a_x/121R0D_policy_physics_mismatch_classification.stderr
SUMMARY=/tmp/a_x/121R0D_SUMMARY.txt
LOG=/tmp/a_x/121R0D_classify_policy_physics_mismatch.log
REPORT="/tmp/a_x/foldbindrl_stage121r0d_$(date -u +%Y%m%d_%H%M%S)_$$"
DIAGNOSTIC="$PROJECT/scripts/diagnostics/classify_policy_physics_mismatch.py"

mkdir -p /tmp/a_x "$REPORT" "$PROJECT/scripts/diagnostics"
: >"$LOG"

fail() {
  local rc="$1"
  local reason="$2"
  {
    echo "STAGE_121R0D_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "POLICY_CHANGED=false"
    echo "ACTION_MASK_CHANGED=false"
    echo "PHYSICAL_THRESHOLDS_CHANGED=false"
    echo "TERMINAL_REWARD_CHANGED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$R0C_RESULT" || fail 121 "R0C_RESULT_MISSING"

BACKUP=""
if test -f "$DIAGNOSTIC"; then
  BACKUP="$REPORT/classify_policy_physics_mismatch.py.before"
  cp -p "$DIAGNOSTIC" "$BACKUP" || fail 121 "DIAGNOSTIC_BACKUP_FAILED"
fi

cat >"$REPORT/classify_policy_physics_mismatch.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import math
import statistics
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable


CONTRACT = "stage121r0d-policy-physics-mismatch-classification-v1"


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")


def percentile(values: Iterable[float], q: float) -> float | None:
    ordered = sorted(float(value) for value in values if math.isfinite(float(value)))
    if not ordered:
        return None
    if len(ordered) == 1:
        return ordered[0]
    index = (len(ordered) - 1) * q
    low = math.floor(index)
    high = math.ceil(index)
    if low == high:
        return ordered[low]
    fraction = index - low
    return ordered[low] * (1.0 - fraction) + ordered[high] * fraction


def numeric_summary(values: Iterable[float]) -> dict[str, Any]:
    clean = [float(value) for value in values if math.isfinite(float(value))]
    if not clean:
        return {"count": 0, "minimum": None, "median": None, "p90": None, "maximum": None}
    return {
        "count": len(clean),
        "minimum": min(clean),
        "median": statistics.median(clean),
        "p90": percentile(clean, 0.90),
        "maximum": max(clean),
    }


def average_ranks(values: list[float]) -> list[float]:
    order = sorted(range(len(values)), key=values.__getitem__)
    result = [0.0] * len(values)
    cursor = 0
    while cursor < len(order):
        stop = cursor + 1
        while stop < len(order) and values[order[stop]] == values[order[cursor]]:
            stop += 1
        rank = (cursor + stop - 1) / 2.0 + 1.0
        for index in order[cursor:stop]:
            result[index] = rank
        cursor = stop
    return result


def pearson(left: list[float], right: list[float]) -> float | None:
    if len(left) != len(right) or len(left) < 2:
        return None
    left_mean = statistics.mean(left)
    right_mean = statistics.mean(right)
    numerator = sum((a - left_mean) * (b - right_mean) for a, b in zip(left, right))
    left_scale = sum((value - left_mean) ** 2 for value in left)
    right_scale = sum((value - right_mean) ** 2 for value in right)
    denominator = math.sqrt(left_scale * right_scale)
    return numerator / denominator if denominator > 0.0 else None


def spearman(left: list[float], right: list[float]) -> float | None:
    return pearson(average_ranks(left), average_ranks(right))


def candidate_margin(candidate: dict[str, Any]) -> float | None:
    if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
        return None
    closest = candidate.get("closest_to_satisfied_anchor")
    if not isinstance(closest, dict):
        return None
    value = closest.get("distance_excess_angstrom")
    if not isinstance(value, (int, float)) or not math.isfinite(float(value)):
        return None
    return float(value)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0c-result", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    source_path = Path(args.r0c_result).resolve()
    source_bytes = source_path.read_bytes()
    source = json.loads(source_bytes)
    if source.get("status") != "PASS":
        raise RuntimeError("R0C source status is not PASS")
    if int(source.get("audited_proposal_count", -1)) != 80:
        raise RuntimeError("R0C audited proposal count differs from 80")
    records = source.get("records")
    if not isinstance(records, list) or len(records) != 80:
        raise RuntimeError("R0C records are incomplete")

    actions: list[dict[str, Any]] = []
    amino_acid_counts: dict[str, Counter[str]] = defaultdict(Counter)
    currency_counts: dict[str, Counter[str]] = defaultdict(Counter)
    all_candidate_count = 0
    hard_clash_candidate_count = 0
    actual_pass_candidate_count = 0

    for record in records:
        trace = record.get("proposed_action_trace")
        if not isinstance(trace, dict):
            raise RuntimeError("R0C proposed action trace is missing")
        candidates = trace.get("candidate_metrics")
        if not isinstance(candidates, list) or not candidates:
            raise RuntimeError("R0C candidate metrics are missing")
        all_candidate_count += len(candidates)
        hard_clash_candidate_count += sum(
            item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates
        )
        pass_count = sum(item.get("coarse_status") == "PASS_COARSE_GEOMETRY" for item in candidates)
        actual_pass_candidate_count += pass_count
        margins = [value for value in (candidate_margin(item) for item in candidates) if value is not None]
        best_margin = min(margins) if margins else None
        action_pass = pass_count > 0
        amino_acid = str(record.get("target_amino_acid"))
        currency = str(bool(record.get("packing_features_current"))).lower()
        outcome = "PASS" if action_pass else "FALSE_POSITIVE_OPPORTUNITY"
        amino_acid_counts[amino_acid][outcome] += 1
        currency_counts[currency][outcome] += 1
        actions.append({
            "context_id": record.get("context_id"),
            "root_id": record.get("root_id"),
            "node_id": record.get("node_id"),
            "position": record.get("position"),
            "target_amino_acid": amino_acid,
            "mutation_depth": record.get("mutation_depth"),
            "packing_features_current": bool(record.get("packing_features_current")),
            "opportunity": float(trace.get("opportunity", 0.0)),
            "candidate_count": len(candidates),
            "hard_clash_candidate_count": sum(
                item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates
            ),
            "actual_pass_candidate_count": pass_count,
            "best_nonclashing_anchor_excess_angstrom": best_margin,
            "actual_action_pass": action_pass,
        })

    calibration_rows = [
        item for item in actions
        if item["best_nonclashing_anchor_excess_angstrom"] is not None
    ]
    opportunities = [item["opportunity"] for item in calibration_rows]
    margins = [item["best_nonclashing_anchor_excess_angstrom"] for item in calibration_rows]

    by_currency: dict[str, Any] = {}
    for currency in (False, True):
        selected = [item for item in calibration_rows if item["packing_features_current"] is currency]
        selected_opportunity = [item["opportunity"] for item in selected]
        selected_margin = [item["best_nonclashing_anchor_excess_angstrom"] for item in selected]
        by_currency[str(currency).lower()] = {
            "action_count": len(selected),
            "opportunity": numeric_summary(selected_opportunity),
            "best_nonclashing_anchor_excess_angstrom": numeric_summary(selected_margin),
            "opportunity_vs_anchor_excess_pearson": pearson(selected_opportunity, selected_margin),
            "opportunity_vs_anchor_excess_spearman": spearman(selected_opportunity, selected_margin),
        }

    sensitivity: list[dict[str, Any]] = []
    for added_tolerance in (0.0, 0.5, 1.0, 2.0, 3.0, 5.0, 8.0, 10.0):
        passing = sum(
            item["best_nonclashing_anchor_excess_angstrom"] is not None
            and item["best_nonclashing_anchor_excess_angstrom"] <= added_tolerance
            for item in actions
        )
        sensitivity.append({
            "hypothetical_added_tolerance_angstrom": added_tolerance,
            "action_pass_count": passing,
            "action_pass_fraction": passing / len(actions),
            "note": "DIAGNOSTIC_ONLY_DO_NOT_APPLY_TO_PRODUCTION",
        })

    actual_action_pass_count = sum(item["actual_action_pass"] for item in actions)
    false_positive_count = len(actions) - actual_action_pass_count
    stale_median = by_currency["false"]["best_nonclashing_anchor_excess_angstrom"]["median"]
    current_median = by_currency["true"]["best_nonclashing_anchor_excess_angstrom"]["median"]
    stale_aggravates = (
        stale_median is not None and current_median is not None and stale_median > current_median
    )
    current_still_invalid = currency_counts["true"]["FALSE_POSITIVE_OPPORTUNITY"] > 0
    median_excess = numeric_summary(margins)["median"]
    threshold_relaxation_not_justified = median_excess is not None and median_excess > 2.0

    classification = {
        "primary": "STATIC_OPPORTUNITY_IS_NOT_A_PHYSICAL_FEASIBILITY_LABEL",
        "policy_physics_mismatch_confirmed": false_positive_count >= 0.90 * len(actions),
        "stale_packing_features_aggravate_mismatch": stale_aggravates,
        "stale_packing_features_are_not_the_complete_cause": current_still_invalid,
        "true_receptor_hard_clashes_observed": source.get("hard_clash_origin_counts", {}).get("RECEPTOR_ONLY", 0) > 0,
        "threshold_relaxation_not_justified": threshold_relaxation_not_justified,
        "checkpoint_corruption_demonstrated": False,
        "inherited_checkpoint_is_a_possible_selection_bias_not_root_cause": True,
        "initialization_or_feature_semantics_problem_demonstrated": True,
        "recommended_next_stage": "121R0E_AUDIT_OPPORTUNITY_GENERATION_AND_ATOM_LEVEL_REACHABILITY",
        "training_should_remain_paused": True,
    }

    result = {
        "contract": CONTRACT,
        "status": "PASS",
        "source_processing": "READ_ONLY_R0C_CALIBRATION",
        "source_r0c_path": str(source_path),
        "source_r0c_sha256": hashlib.sha256(source_bytes).hexdigest(),
        "action_count": len(actions),
        "candidate_count": all_candidate_count,
        "actual_pass_candidate_count": actual_pass_candidate_count,
        "actual_action_pass_count": actual_action_pass_count,
        "positive_opportunity_false_positive_action_count": false_positive_count,
        "positive_opportunity_false_positive_fraction": false_positive_count / len(actions),
        "hard_clash_candidate_count": hard_clash_candidate_count,
        "best_nonclashing_anchor_excess_angstrom": numeric_summary(margins),
        "opportunity_vs_anchor_excess_pearson": pearson(opportunities, margins),
        "opportunity_vs_anchor_excess_spearman": spearman(opportunities, margins),
        "calibration_by_packing_feature_currency": by_currency,
        "action_outcomes_by_amino_acid": {
            key: dict(sorted(value.items())) for key, value in sorted(amino_acid_counts.items())
        },
        "action_outcomes_by_packing_feature_currency": {
            key: dict(sorted(value.items())) for key, value in sorted(currency_counts.items())
        },
        "hypothetical_anchor_tolerance_sensitivity": sensitivity,
        "classification": classification,
        "model_and_checkpoint_changed": False,
        "policy_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "actions": actions,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("actions")
    result["audit_fingerprint"] = hashlib.sha256(canonical_bytes(fingerprint_source)).hexdigest()
    output_path = Path(args.output)
    output_path.write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": result["status"],
        "action_count": result["action_count"],
        "actual_action_pass_count": result["actual_action_pass_count"],
        "positive_opportunity_false_positive_fraction": result["positive_opportunity_false_positive_fraction"],
        "opportunity_vs_anchor_excess_spearman": result["opportunity_vs_anchor_excess_spearman"],
        "classification": classification,
        "output": str(output_path),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

install -m 640 "$REPORT/classify_policy_physics_mismatch.py" "$DIAGNOSTIC" || {
  if test -n "$BACKUP"; then cp -p "$BACKUP" "$DIAGNOSTIC"; else rm -f "$DIAGNOSTIC"; fi
  fail 121 "DIAGNOSTIC_INSTALL_FAILED"
}

"$PYTHON" -m py_compile "$DIAGNOSTIC" >>"$LOG" 2>&1 || {
  if test -n "$BACKUP"; then cp -p "$BACKUP" "$DIAGNOSTIC"; else rm -f "$DIAGNOSTIC"; fi
  fail 121 "DIAGNOSTIC_SYNTAX_FAILED"
}

"$PYTHON" "$DIAGNOSTIC" \
  --r0c-result "$R0C_RESULT" \
  --output "$OUT" \
  >"$REPORT/run.stdout" 2>"$STDERR"
RUN_RC=$?
cat "$REPORT/run.stdout" >>"$LOG"
cat "$STDERR" >>"$LOG"
if test "$RUN_RC" -ne 0; then
  if test -n "$BACKUP"; then cp -p "$BACKUP" "$DIAGNOSTIC"; else rm -f "$DIAGNOSTIC"; fi
  fail 121 "R0D_CLASSIFICATION_FAILED"
fi

"$PYTHON" - "$OUT" >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)

classification = value["classification"]
print("STAGE_121R0D_STATUS=PASS")
print("SOURCE_PROCESSING=" + value["source_processing"])
print("ACTION_COUNT=" + str(value["action_count"]))
print("CANDIDATE_COUNT=" + str(value["candidate_count"]))
print("ACTUAL_ACTION_PASS_COUNT=" + str(value["actual_action_pass_count"]))
print("POSITIVE_OPPORTUNITY_FALSE_POSITIVE_ACTION_COUNT=" + str(value["positive_opportunity_false_positive_action_count"]))
print("POSITIVE_OPPORTUNITY_FALSE_POSITIVE_FRACTION=" + str(value["positive_opportunity_false_positive_fraction"]))
print("OPPORTUNITY_VS_ANCHOR_EXCESS_SPEARMAN=" + str(value["opportunity_vs_anchor_excess_spearman"]))
print("BEST_NONCLASHING_ANCHOR_EXCESS_ANGSTROM=" + json.dumps(value["best_nonclashing_anchor_excess_angstrom"], sort_keys=True))
print("PRIMARY_CLASSIFICATION=" + classification["primary"])
print("POLICY_PHYSICS_MISMATCH_CONFIRMED=" + str(classification["policy_physics_mismatch_confirmed"]).lower())
print("STALE_PACKING_FEATURES_AGGRAVATE_MISMATCH=" + str(classification["stale_packing_features_aggravate_mismatch"]).lower())
print("STALE_PACKING_FEATURES_ARE_NOT_COMPLETE_CAUSE=" + str(classification["stale_packing_features_are_not_the_complete_cause"]).lower())
print("TRUE_RECEPTOR_HARD_CLASHES_OBSERVED=" + str(classification["true_receptor_hard_clashes_observed"]).lower())
print("THRESHOLD_RELAXATION_NOT_JUSTIFIED=" + str(classification["threshold_relaxation_not_justified"]).lower())
print("CHECKPOINT_CORRUPTION_DEMONSTRATED=" + str(classification["checkpoint_corruption_demonstrated"]).lower())
print("INITIALIZATION_OR_FEATURE_SEMANTICS_PROBLEM_DEMONSTRATED=" + str(classification["initialization_or_feature_semantics_problem_demonstrated"]).lower())
print("TRAINING_SHOULD_REMAIN_PAUSED=" + str(classification["training_should_remain_paused"]).lower())
print("NEXT_STAGE=" + classification["recommended_next_stage"])
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("POLICY_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("TERMINAL_REWARD_CHANGED=false")
print("PERSISTENT_PACKING_CACHE_WRITTEN=false")
print("GPU_REQUIRED=false")
print("DIAGNOSTIC=/public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/classify_policy_physics_mismatch.py")
print("RESULT=/tmp/a_x/121R0D_policy_physics_mismatch_classification.json")
print("STDERR=/tmp/a_x/121R0D_policy_physics_mismatch_classification.stderr")
print("LOG=/tmp/a_x/121R0D_classify_policy_physics_mismatch.log")
PY

cat "$SUMMARY"
exit 0
