#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0J -- read-only interpretation of the Tier-A broader-retry yield.
# No provider execution and no production/model/cache mutation occurs here.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R0D_RESULT="${R0D_RESULT:-$OUT_ROOT/121R0D_policy_physics_mismatch_classification.json}"
R0E_RESULT="${R0E_RESULT:-$OUT_ROOT/121R0E_opportunity_generation_and_atom_reachability.json}"
R0H_RESULT="${R0H_RESULT:-$OUT_ROOT/121R0H_shadow_feature_information_and_retry_coverage.json}"
R0I_RESULT="${R0I_RESULT:-$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.json}"
DEST="$PROJECT/scripts/diagnostics/classify_retry_yield_and_feature_wiring_readiness.py"
RESULT="$OUT_ROOT/121R0J_retry_yield_and_feature_wiring_readiness.json"
STDERR="$OUT_ROOT/121R0J_retry_yield_and_feature_wiring_readiness.stderr"
SUMMARY="$OUT_ROOT/121R0J_SUMMARY.txt"
LOG="$OUT_ROOT/121R0J_classify_retry_yield_and_feature_wiring_readiness.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0j_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0J_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_PROCESSING=READ_ONLY"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_INPUT_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$report"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
for path in "$R0D_RESULT" "$R0E_RESULT" "$R0H_RESULT" "$R0I_RESULT"; do
  test -f "$path" || fail 121 "REQUIRED_RESULT_MISSING:$path"
done

if test -f "$DEST"; then
  cp -p "$DEST" "$backup/classify_retry_yield_and_feature_wiring_readiness.py"
fi

cat >"$staged/scripts/diagnostics/classify_retry_yield_and_feature_wiring_readiness.py" <<'PY'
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
PY

PATCH_RC=0
install -m 750 \
  "$staged/scripts/diagnostics/classify_retry_yield_and_feature_wiring_readiness.py" \
  "$DEST" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$DEST" || SYNTAX_RC=$?

HELP_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" --help >/dev/null || HELP_RC=$?

RUN_RC=1
if test "$PATCH_RC" -eq 0 && test "$SYNTAX_RC" -eq 0 && test "$HELP_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" \
    --r0d-result "$R0D_RESULT" \
    --r0e-result "$R0E_RESULT" \
    --r0h-result "$R0H_RESULT" \
    --r0i-result "$R0I_RESULT" \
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
if value.get("status") != "PASS":
    raise RuntimeError("R0J result status differs")
print("STAGE_121R0J_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY_RETRY_YIELD_CLASSIFICATION")
print("REQUEST_COUNT=" + str(value["request_count"]))
print("RESCUED_FEASIBLE_COUNT=" + str(value["rescued_feasible_count"]))
print("RESCUED_FEASIBLE_FRACTION=" + str(value["rescued_feasible_fraction"]))
print("NO_PHYSICAL_GAIN_COUNT=" + str(value["no_physical_gain_count"]))
print("MIXED_CAUSE_CONFIRMED=" + str(value["mixed_cause_confirmed"]).lower())
print("PRIMARY_CLASSIFICATION=" + value["primary_classification"])
print("SECONDARY_CLASSIFICATION=" + value["secondary_classification"])
print("SEARCH_TRUNCATION_DEMONSTRATED=" + str(value["search_truncation_demonstrated"]).lower())
print("FEATURE_SEMANTICS_MISMATCH_REMAINS_PRIMARY=" + str(value["feature_semantics_mismatch_remains_primary"]).lower())
print("CANDIDATE_INVENTORY_EXPANSION_RATIO=" + json.dumps(value["candidate_inventory_expansion_ratio"], sort_keys=True))
print("MODEL_FEATURE_WIRING_READY=false")
print("TRAINING_RESUME_READY=false")
print("READINESS_BLOCKERS=" + json.dumps(value["readiness_blockers"]))
print("RECOMMENDED_RUNTIME_DESIGN=" + value["recommended_runtime_design"])
print("HARD_MASK_READY=false")
print("BOUNDED_NEGATIVE_REMAINS_SOFT_EVIDENCE=true")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("ACTION_MASK_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PATCH_RC=" + sys.argv[2])
print("SYNTAX_RC=" + sys.argv[3])
print("HELP_RC=" + sys.argv[4])
print("RUN_RC=" + sys.argv[5])
print("RESULT=/tmp/a_x/121R0J_retry_yield_and_feature_wiring_readiness.json")
print("STDERR=/tmp/a_x/121R0J_retry_yield_and_feature_wiring_readiness.stderr")
print("LOG=/tmp/a_x/121R0J_classify_retry_yield_and_feature_wiring_readiness.log")
PY
  AUDIT_RC=$?
fi

if test "$PATCH_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 \
    || test "$HELP_RC" -ne 0 || test "$RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  if test -f "$backup/classify_retry_yield_and_feature_wiring_readiness.py"; then
    install -m 750 \
      "$backup/classify_retry_yield_and_feature_wiring_readiness.py" "$DEST"
  else
    rm -f "$DEST"
  fi
  {
    echo "STAGE_121R0J_STATUS=FAIL"
    echo "RC=12119"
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
