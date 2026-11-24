#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
R0C_RESULT="${R0C_RESULT:-/tmp/a_x/121R0C_coarse_geometry_distance_metrics.json}"
R0G_RESULT="${R0G_RESULT:-/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.json}"
SUMMARY=/tmp/a_x/121R0H_SUMMARY.txt
RESULT=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.json
STDERR=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.stderr
LOG=/tmp/a_x/121R0H_audit_shadow_feature_information_and_retry_coverage.log
REPORT="/tmp/a_x/foldbindrl_stage121r0h_$(date -u +%Y%m%d_%H%M%S)_$$"
PAYLOAD="$REPORT/payload"
BACKUP="$REPORT/backup"

mkdir -p /tmp/a_x "$PAYLOAD/src/foldbindrl/mcts" "$PAYLOAD/scripts/diagnostics" \
  "$PAYLOAD/tests/unit/mcts" "$PAYLOAD/docs/architecture" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0H_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SOURCE_PROCESSING=READ_ONLY"
    echo "BROADER_RETRY_EXECUTED=false"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$PROJECT/pyproject.toml" || fail 121 "PROJECT_ROOT_INVALID"
test -f "$R0C_RESULT" || fail 121 "R0C_RESULT_MISSING"
test -f "$R0G_RESULT" || fail 121 "R0G_RESULT_MISSING"

cat >"$PAYLOAD/src/foldbindrl/mcts/dynamic_feasibility_retry.py" <<'PY'
"""Read-only retry classification for bounded on-demand packing negatives."""
from __future__ import annotations

import math
import statistics
from dataclasses import dataclass
from enum import Enum
from typing import Any, Iterable, Mapping


RETRY_CONTRACT = "bounded-dynamic-feasibility-retry-portfolio-v1"


class RetryTier(str, Enum):
    TIER_A_SIMULTANEOUS = "TIER_A_SIMULTANEOUS"
    TIER_A_NEAR_ANCHOR = "TIER_A_NEAR_ANCHOR"
    TIER_A_ALL_TOP_CANDIDATES_CLASH = "TIER_A_ALL_TOP_CANDIDATES_CLASH"
    TIER_B_MODERATE_ANCHOR = "TIER_B_MODERATE_ANCHOR"
    TIER_C_FAR_ANCHOR_CONTROL = "TIER_C_FAR_ANCHOR_CONTROL"


@dataclass(frozen=True, slots=True)
class RetryClassification:
    tier: RetryTier
    best_nonclashing_anchor_excess_angstrom: float | None
    directional_pass_count: int
    candidate_count: int
    hard_clash_candidate_count: int

    @property
    def first_canary_eligible(self) -> bool:
        return self.tier in {
            RetryTier.TIER_A_SIMULTANEOUS,
            RetryTier.TIER_A_NEAR_ANCHOR,
            RetryTier.TIER_A_ALL_TOP_CANDIDATES_CLASH,
        }


def classify_retry(trace: Mapping[str, Any]) -> RetryClassification:
    candidates_value = trace.get("candidate_metrics")
    if not isinstance(candidates_value, list) or not candidates_value:
        raise ValueError("candidate metrics are required")
    candidates = [value for value in candidates_value if isinstance(value, Mapping)]
    if len(candidates) != len(candidates_value):
        raise ValueError("candidate metrics contain a non-object")
    margins = []
    hard_clashes = 0
    for candidate in candidates:
        if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
            hard_clashes += 1
            continue
        closest = candidate.get("closest_to_satisfied_anchor")
        if isinstance(closest, Mapping):
            value = closest.get("distance_excess_angstrom")
            if isinstance(value, (int, float)) and math.isfinite(float(value)):
                margins.append(float(value))
    directional = int(trace.get("directional_pass_count", 0))
    best = min(margins) if margins else None
    if directional > 0:
        tier = RetryTier.TIER_A_SIMULTANEOUS
    elif best is None:
        tier = RetryTier.TIER_A_ALL_TOP_CANDIDATES_CLASH
    elif best <= 1.0:
        tier = RetryTier.TIER_A_NEAR_ANCHOR
    elif best <= 3.0:
        tier = RetryTier.TIER_B_MODERATE_ANCHOR
    else:
        tier = RetryTier.TIER_C_FAR_ANCHOR_CONTROL
    return RetryClassification(tier, best, directional, len(candidates), hard_clashes)


def feature_information(
    feature_names: Iterable[str], vectors: Iterable[Iterable[float]],
) -> dict[str, Any]:
    names = tuple(str(value) for value in feature_names)
    rows = tuple(tuple(float(value) for value in row) for row in vectors)
    if not rows or any(len(row) != len(names) for row in rows):
        raise ValueError("feature vectors do not match feature names")
    columns = tuple(zip(*rows))
    summaries = {}
    informative = 0
    for name, column in zip(names, columns):
        unique = len(set(column))
        variance = statistics.pvariance(column)
        nonzero = sum(value != 0.0 for value in column)
        if variance > 1.0e-12:
            informative += 1
        summaries[name] = {
            "unique_value_count": unique,
            "variance": variance,
            "nonzero_count": nonzero,
            "nonzero_fraction": nonzero / len(column),
            "minimum": min(column),
            "median": statistics.median(column),
            "maximum": max(column),
            "informative_in_observed_shadow_batch": variance > 1.0e-12,
        }
    return {
        "record_count": len(rows),
        "feature_count": len(names),
        "informative_feature_count": informative,
        "constant_feature_count": len(names) - informative,
        "features": summaries,
    }
PY

cat >"$PAYLOAD/scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py" <<'PY'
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
            "maximum_active_positions": 8,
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
PY

cat >"$PAYLOAD/tests/unit/mcts/test_dynamic_feasibility_retry.py" <<'PY'
from foldbindrl.mcts.dynamic_feasibility_retry import (
    RetryTier,
    classify_retry,
    feature_information,
)


def candidate(status="FAIL_ANCHOR_DISTANCE", excess=2.0):
    return {
        "coarse_status": status,
        "closest_to_satisfied_anchor": {"distance_excess_angstrom": excess},
    }


def test_directional_pass_has_first_simultaneous_retry_priority() -> None:
    result = classify_retry({
        "candidate_metrics": [candidate(excess=-0.2)], "directional_pass_count": 1,
    })
    assert result.tier is RetryTier.TIER_A_SIMULTANEOUS
    assert result.first_canary_eligible is True


def test_near_miss_is_tier_a_but_moderate_is_tier_b() -> None:
    near = classify_retry({"candidate_metrics": [candidate(excess=0.8)]})
    moderate = classify_retry({"candidate_metrics": [candidate(excess=2.2)]})
    assert near.tier is RetryTier.TIER_A_NEAR_ANCHOR
    assert moderate.tier is RetryTier.TIER_B_MODERATE_ANCHOR


def test_all_top_candidates_clashing_gets_broader_rotamer_canary() -> None:
    result = classify_retry({
        "candidate_metrics": [candidate("FAIL_HARD_CLASH", 0.0)] * 8,
    })
    assert result.tier is RetryTier.TIER_A_ALL_TOP_CANDIDATES_CLASH
    assert result.first_canary_eligible is True


def test_feature_information_identifies_constant_columns() -> None:
    result = feature_information(("constant", "varying"), ((1.0, 0.0), (1.0, 1.0)))
    assert result["informative_feature_count"] == 1
    assert result["constant_feature_count"] == 1
PY

cat >"$PAYLOAD/docs/architecture/shadow_feature_information_and_retry_coverage.md" <<'MD'
# Shadow Feature Information and Retry Coverage

Stage 121R0H measures observed variance in each of the ten dynamic feature columns and refuses model wiring while the
shadow batch contains only one provider outcome class. It also constructs a provenance-bound, deduplicated retry
portfolio. Tier A contains actions with existing directional support, anchor excess no greater than 1 A, or an initial
candidate set entirely lost to clashes. Tier B contains 1--3 A anchor misses. Far misses form a control pool rather than
receiving an immediate expensive retry.

This stage plans retries only. No provider call, tree mutation, action-mask change, training, or GPU work occurs.
MD

FILES=(
  src/foldbindrl/mcts/dynamic_feasibility_retry.py
  scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py
  tests/unit/mcts/test_dynamic_feasibility_retry.py
  docs/architecture/shadow_feature_information_and_retry_coverage.md
)

rollback() {
  local relative
  for relative in "${FILES[@]}"; do
    if test -f "$BACKUP/$relative"; then
      mkdir -p "$(dirname "$PROJECT/$relative")"; cp -p "$BACKUP/$relative" "$PROJECT/$relative"
    else
      rm -f "$PROJECT/$relative"
    fi
  done
}

for relative in "${FILES[@]}"; do
  if test -f "$PROJECT/$relative"; then
    mkdir -p "$(dirname "$BACKUP/$relative")"
    cp -p "$PROJECT/$relative" "$BACKUP/$relative" || fail 121 "BACKUP_FAILED:$relative"
  fi
  mkdir -p "$(dirname "$PROJECT/$relative")"
  install -m 640 "$PAYLOAD/$relative" "$PROJECT/$relative" || {
    rollback; fail 121 "INSTALL_FAILED:$relative"
  }
done
chmod 750 "$PROJECT/scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py"

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
  "$PROJECT/src/foldbindrl/mcts/dynamic_feasibility_retry.py" \
  "$PROJECT/scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py" \
  "$PROJECT/tests/unit/mcts/test_dynamic_feasibility_retry.py" >>"$LOG" 2>&1
SYNTAX_RC=$?
if test "$SYNTAX_RC" -ne 0; then rollback; fail 121 "SYNTAX_FAILED"; fi

cd "$PROJECT" || { rollback; fail 121 "PROJECT_CD_FAILED"; }
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
  tests/unit/mcts/test_dynamic_atom_feasibility.py \
  tests/unit/mcts/test_dynamic_atom_feasibility_adapter.py \
  tests/unit/mcts/test_dynamic_feasibility_retry.py >>"$LOG" 2>&1
TEST_RC=$?
if test "$TEST_RC" -ne 0; then rollback; fail 121 "RETRY_CONTRACT_TEST_FAILED"; fi

PYTHONPATH="$PROJECT/src" "$PYTHON" \
  "$PROJECT/scripts/diagnostics/audit_shadow_feature_information_and_retry_coverage.py" \
  --r0c-result "$R0C_RESULT" --r0g-result "$R0G_RESULT" --output "$RESULT" \
  >"$REPORT/audit.stdout" 2>"$STDERR"
AUDIT_RC=$?
cat "$REPORT/audit.stdout" >>"$LOG"; cat "$STDERR" >>"$LOG"
if test "$AUDIT_RC" -ne 0; then rollback; fail 121 "SHADOW_INFORMATION_AUDIT_FAILED"; fi

"$PYTHON" - "$RESULT" "$SYNTAX_RC" "$TEST_RC" "$AUDIT_RC" >"$SUMMARY" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
info = value["feature_information"]
print("STAGE_121R0H_STATUS=PASS")
print("SOURCE_PROCESSING=" + value["source_processing"])
print("UNIQUE_DYNAMIC_REQUEST_COUNT=" + str(value["unique_dynamic_request_count"]))
print("DUPLICATE_DYNAMIC_REQUEST_COUNT=" + str(value["duplicate_dynamic_request_count"]))
print("FEATURE_COUNT=" + str(info["feature_count"]))
print("INFORMATIVE_FEATURE_COUNT=" + str(info["informative_feature_count"]))
print("CONSTANT_FEATURE_COUNT=" + str(info["constant_feature_count"]))
print("SINGLE_CLASS_SHADOW_BATCH=" + str(value["single_class_shadow_batch"]).lower())
print("MODEL_WIRING_READY=" + str(value["model_wiring_ready"]).lower())
print("RETRY_TIER_COUNTS_UNIQUE=" + json.dumps(value["retry_tier_counts_unique"], sort_keys=True))
print("TIER_A_FIRST_CANARY_COUNT=" + str(value["tier_a_first_canary_count"]))
print("TIER_B_DEFERRED_COUNT=" + str(value["tier_b_deferred_count"]))
print("TIER_C_CONTROL_POOL_COUNT=" + str(value["tier_c_control_pool_count"]))
print("BROADER_RETRY_EXECUTED=false")
print("SHADOW_MODE=true")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("ACTION_MASK_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("SYNTAX_RC=" + sys.argv[2])
print("TEST_RC=" + sys.argv[3])
print("AUDIT_RC=" + sys.argv[4])
print("RESULT=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.json")
print("STDERR=/tmp/a_x/121R0H_shadow_feature_information_and_retry_coverage.stderr")
print("LOG=/tmp/a_x/121R0H_audit_shadow_feature_information_and_retry_coverage.log")
PY

cat "$SUMMARY"
exit 0
