#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
R0C_RESULT="${R0C_RESULT:-/tmp/a_x/121R0C_coarse_geometry_distance_metrics.json}"
EVIDENCE_ROOT="${EVIDENCE_ROOT:-$PROJECT/cache/on_demand_packing_evidence}"
SUMMARY=/tmp/a_x/121R0G_SUMMARY.txt
RESULT=/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.json
STDERR=/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.stderr
LOG=/tmp/a_x/121R0G_implement_provider_evidence_adapter_and_shadow_view.log
REPORT="/tmp/a_x/foldbindrl_stage121r0g_$(date -u +%Y%m%d_%H%M%S)_$$"
PAYLOAD="$REPORT/payload"
BACKUP="$REPORT/backup"

mkdir -p /tmp/a_x "$PAYLOAD/src/foldbindrl/mcts" "$PAYLOAD/scripts/diagnostics" \
  "$PAYLOAD/tests/unit/mcts" "$PAYLOAD/docs/architecture" "$BACKUP"
: >"$LOG"

fail() {
  local rc="$1"
  local reason="$2"
  {
    echo "STAGE_121R0G_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "SHADOW_MODE=true"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "ACTION_MASK_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -x "$PYTHON" || fail 121 "PYTHON_NOT_EXECUTABLE"
test -f "$PROJECT/pyproject.toml" || fail 121 "PROJECT_ROOT_INVALID"
test -f "$PROJECT/src/foldbindrl/mcts/dynamic_atom_feasibility.py" || fail 121 "STAGE_121R0F_CONTRACT_MISSING"
test -f "$R0C_RESULT" || fail 121 "R0C_RESULT_MISSING"
test -d "$EVIDENCE_ROOT" || fail 121 "ON_DEMAND_EVIDENCE_ROOT_MISSING"

cat >"$PAYLOAD/src/foldbindrl/mcts/dynamic_atom_feasibility_adapter.py" <<'PY'
"""Convert provenance-bound on-demand provider evidence into dynamic features."""
from __future__ import annotations

import math
from typing import Any, Mapping

from .dynamic_atom_feasibility import (
    DynamicAtomFeasibilityEvidence,
    DynamicFeasibilityError,
    EvidenceState,
)


ADAPTER_CONTRACT = "on-demand-provider-to-dynamic-feasibility-adapter-v1"


def _fraction(numerator: int | float, denominator: int) -> float:
    if denominator <= 0:
        return 0.0
    return min(1.0, max(0.0, float(numerator) / float(denominator)))


def _best_anchor_margin_score(candidates: list[Mapping[str, Any]]) -> float:
    margins = []
    for candidate in candidates:
        if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
            continue
        closest = candidate.get("closest_to_satisfied_anchor")
        if not isinstance(closest, Mapping):
            continue
        value = closest.get("distance_excess_angstrom")
        if isinstance(value, (int, float)) and math.isfinite(float(value)):
            margins.append(float(value))
    if not margins:
        return 0.0
    excess = max(0.0, min(margins))
    return 1.0 / (1.0 + excess)


def _minimum_clearance_margin_score(candidates: list[Mapping[str, Any]]) -> float:
    """Best observed minimum clearance, normalized relative to the 1.8 A clash gate."""
    clearances = []
    for candidate in candidates:
        receptor = candidate.get("minimum_receptor_distance_angstrom")
        scaffold = candidate.get("minimum_scaffold_backbone_distance_angstrom")
        values = [
            float(value) for value in (receptor, scaffold)
            if isinstance(value, (int, float)) and math.isfinite(float(value))
        ]
        if values:
            clearances.append(min(values))
    if not clearances:
        return 0.0
    best_margin = max(clearances) - 1.8
    return min(1.0, max(0.0, best_margin / 4.0))


class OnDemandProviderEvidenceAdapter:
    contract = ADAPTER_CONTRACT

    def adapt(
        self,
        *,
        request_action_identity: Mapping[str, Any],
        decision_evidence: Mapping[str, Any],
        proposed_action_trace: Mapping[str, Any],
        authoritative_exhaustion: bool = False,
    ) -> DynamicAtomFeasibilityEvidence:
        position = int(request_action_identity["position"])
        amino_acid = str(request_action_identity["target_amino_acid"])
        if int(proposed_action_trace.get("position", -1)) != position \
                or str(proposed_action_trace.get("amino_acid")) != amino_acid:
            raise DynamicFeasibilityError("request/trace action identity differs")
        candidates_value = proposed_action_trace.get("candidate_metrics")
        if not isinstance(candidates_value, list):
            raise DynamicFeasibilityError("candidate metrics are absent")
        candidates = [value for value in candidates_value if isinstance(value, Mapping)]
        if len(candidates) != len(candidates_value):
            raise DynamicFeasibilityError("candidate metrics contain a non-object")

        provider_id = str(decision_evidence["provider_id"])
        provider_fingerprint = provider_id.rsplit(":", 1)[-1]
        feasible = bool(decision_evidence.get("feasible"))
        available_value = proposed_action_trace.get("source_candidate_count")
        available = (
            int(available_value)
            if isinstance(available_value, int) and available_value >= len(candidates)
            else None
        )
        exhaustive = bool(authoritative_exhaustion)
        if exhaustive and available is None:
            raise DynamicFeasibilityError("authoritative exhaustion lacks a complete candidate inventory")
        if feasible:
            state = EvidenceState.FEASIBLE
        elif exhaustive:
            state = EvidenceState.INFEASIBLE_AUTHORITATIVE
        else:
            state = EvidenceState.INFEASIBLE_BOUNDED

        candidate_count = len(candidates)
        clash_free_count = sum(
            value.get("coarse_status") != "FAIL_HARD_CLASH" for value in candidates
        )
        coarse_pass_count = sum(
            value.get("coarse_status") == "PASS_COARSE_GEOMETRY" for value in candidates
        )
        directional_pass_count = int(proposed_action_trace.get("directional_pass_count", 0))
        packing_fingerprints = decision_evidence.get("packing_fingerprints")
        simultaneous_support = 1.0 if feasible and isinstance(packing_fingerprints, list) \
            and len(packing_fingerprints) > 0 else 0.0

        return DynamicAtomFeasibilityEvidence.create(
            context_id=str(request_action_identity["context_id"]),
            current_sequence=str(request_action_identity["current_sequence"]),
            position=position,
            target_amino_acid=amino_acid,
            geometry_fingerprint=str(request_action_identity["geometry_fingerprint"]),
            provider_id=provider_id,
            provider_config_fingerprint=provider_fingerprint,
            state=state,
            reason=str(decision_evidence.get("reason", "")),
            evaluated_candidate_count=candidate_count,
            available_candidate_count=available,
            clash_free_fraction=_fraction(clash_free_count, candidate_count),
            anchor_reachable_fraction=_fraction(coarse_pass_count, candidate_count),
            directional_pass_fraction=_fraction(directional_pass_count, candidate_count),
            simultaneous_support_fraction=simultaneous_support,
            best_anchor_margin_score=_best_anchor_margin_score(candidates),
            minimum_clearance_margin_score=_minimum_clearance_margin_score(candidates),
            authoritative_exhaustion=exhaustive,
        )
PY

cat >"$PAYLOAD/scripts/diagnostics/build_shadow_dynamic_atom_feasibility_view.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

from foldbindrl.mcts.dynamic_atom_feasibility import (
    FEATURE_NAMES,
    SparseDynamicAtomFeasibilityView,
)
from foldbindrl.mcts.dynamic_atom_feasibility_adapter import OnDemandProviderEvidenceAdapter


def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    return value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0c-result", required=True)
    parser.add_argument("--evidence-root", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    r0c_path = Path(args.r0c_result).resolve()
    r0c_bytes = r0c_path.read_bytes()
    r0c = json.loads(r0c_bytes)
    records = r0c.get("records")
    if r0c.get("status") != "PASS" or not isinstance(records, list) or len(records) != 80:
        raise RuntimeError("R0C source is not a complete PASS artifact")
    evidence_root = Path(args.evidence_root).resolve()
    adapter = OnDemandProviderEvidenceAdapter()

    evidence_items = []
    evidence_documents = []
    linked_fingerprints = set()
    for record in records:
        evidence_fingerprint = str(record["provider_evidence_fingerprint"])
        matches = list(evidence_root.glob(f"*/{evidence_fingerprint}.json"))
        if len(matches) != 1:
            raise RuntimeError(
                f"expected exactly one provider evidence document for {evidence_fingerprint}; "
                f"observed={len(matches)}"
            )
        document = load_json(matches[0])
        if document.get("evidence_fingerprint") != evidence_fingerprint:
            raise RuntimeError("provider evidence filename/document identity differs")
        request = document.get("request_action_identity")
        decision = document.get("decision_evidence")
        if not isinstance(request, dict) or not isinstance(decision, dict):
            raise RuntimeError("provider evidence contract fields are missing")
        if str(request.get("request_fingerprint")) != str(record["request_fingerprint"]):
            raise RuntimeError("R0C/provider request fingerprint differs")
        item = adapter.adapt(
            request_action_identity=request,
            decision_evidence=decision,
            proposed_action_trace=record["proposed_action_trace"],
            authoritative_exhaustion=False,
        )
        evidence_items.append(item)
        evidence_documents.append({
            "node_id": record["node_id"],
            "root_id": record["root_id"],
            "provider_evidence_fingerprint": evidence_fingerprint,
            "dynamic_evidence": item.to_document(),
        })
        linked_fingerprints.add(evidence_fingerprint)

    if len(linked_fingerprints) != 80:
        raise RuntimeError("provider evidence links are not unique")
    cache_entries = {}
    duplicate_dynamic_request_count = 0
    for item in evidence_items:
        incumbent = cache_entries.get(item.request_fingerprint)
        if incumbent is None:
            cache_entries[item.request_fingerprint] = item
        else:
            duplicate_dynamic_request_count += 1
            if incumbent.evidence_fingerprint != item.evidence_fingerprint:
                raise RuntimeError(
                    "same dynamic feasibility cache identity produced conflicting evidence"
                )

    grouped: dict[tuple[str, str, str], list[tuple[Any, dict[str, Any]]]] = defaultdict(list)
    for item, record in zip(evidence_items, records):
        grouped[(item.context_id, item.current_sequence_sha256, str(record["node_id"]))].append(
            (item, record)
        )

    views = []
    unknown_action_count = 0
    topology_cell_count = 0
    for (_, _, node_id), pairs in sorted(grouped.items()):
        items = [pair[0] for pair in pairs]
        source_document = next(
            document for document in evidence_documents
            if document["node_id"] == node_id
        )
        sequence_sha = items[0].current_sequence_sha256
        provider_fp = source_document["provider_evidence_fingerprint"]
        provider_doc = load_json(next(evidence_root.glob(f"*/{provider_fp}.json")))
        length = len(str(provider_doc["request_action_identity"]["current_sequence"]))
        view = SparseDynamicAtomFeasibilityView(length=length, evidence=items)
        topology_cell_count += length * 20
        unknown_action_count += length * 20 - len(items)
        views.append({
            "node_id": node_id,
            "evaluated_action_count": len(items),
            "unknown_action_count": length * 20 - len(items),
            **view.to_document(),
        })

    states = Counter(item.state.value for item in evidence_items)
    reasons = Counter(item.reason for item in evidence_items)
    hard_mask_count = sum(item.hard_mask_eligible for item in evidence_items)
    feature_columns = list(zip(*(item.feature_vector() for item in evidence_items)))
    feature_summaries = {
        name: {
            "minimum": min(column),
            "median": statistics.median(column),
            "maximum": max(column),
        }
        for name, column in zip(FEATURE_NAMES, feature_columns)
    }
    result = {
        "contract": "stage121r0g-dynamic-atom-feasibility-shadow-view-v1",
        "status": "PASS",
        "source_processing": "READ_ONLY_PROVENANCE_LINKED_SHADOW_ADAPTATION",
        "source_r0c_sha256": hashlib.sha256(r0c_bytes).hexdigest(),
        "provider_evidence_link_count": len(linked_fingerprints),
        "dynamic_evidence_count": len(evidence_items),
        "unique_dynamic_request_count": len(cache_entries),
        "unique_dynamic_evidence_count": len({
            item.evidence_fingerprint for item in cache_entries.values()
        }),
        "duplicate_dynamic_request_count": duplicate_dynamic_request_count,
        "shadow_view_count": len(views),
        "feature_shape": "SPARSE_Lx20x10",
        "feature_names": list(FEATURE_NAMES),
        "evidence_state_counts": dict(sorted(states.items())),
        "decision_reason_counts": dict(sorted(reasons.items())),
        "hard_mask_eligible_evidence_count": hard_mask_count,
        "bounded_negative_preserved_as_soft_evidence_count": states.get("INFEASIBLE_BOUNDED", 0),
        "unknown_action_count": unknown_action_count,
        "total_lx20_action_cell_count": topology_cell_count,
        "feature_summaries": feature_summaries,
        "shadow_mode": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "gpu_required": False,
        "next_stage": "121R0H_AUDIT_SHADOW_FEATURE_INFORMATION_AND_RETRY_COVERAGE",
        "views": views,
        "evidence": evidence_documents,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("views")
    fingerprint_source.pop("evidence")
    result["audit_fingerprint"] = hashlib.sha256(
        json.dumps(fingerprint_source, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": result["status"],
        "provider_evidence_link_count": result["provider_evidence_link_count"],
        "dynamic_evidence_count": result["dynamic_evidence_count"],
        "unique_dynamic_request_count": result["unique_dynamic_request_count"],
        "duplicate_dynamic_request_count": result["duplicate_dynamic_request_count"],
        "shadow_view_count": result["shadow_view_count"],
        "evidence_state_counts": result["evidence_state_counts"],
        "hard_mask_eligible_evidence_count": result["hard_mask_eligible_evidence_count"],
        "output": str(Path(args.output)),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

cat >"$PAYLOAD/tests/unit/mcts/test_dynamic_atom_feasibility_adapter.py" <<'PY'
import pytest

from foldbindrl.mcts.dynamic_atom_feasibility import EvidenceState
from foldbindrl.mcts.dynamic_atom_feasibility_adapter import OnDemandProviderEvidenceAdapter


def request(sequence="AAAA"):
    return {
        "context_id": "context", "current_sequence": sequence,
        "position": 1, "target_amino_acid": "R", "geometry_fingerprint": "a" * 64,
    }


def decision(feasible=False):
    return {
        "provider_id": "provider:" + "b" * 64,
        "feasible": feasible,
        "reason": "PASS" if feasible else "REJECT_PROPOSED_ROTAMER_GEOMETRY",
        "packing_fingerprints": ["c" * 64] if feasible else [],
    }


def trace():
    return {
        "position": 1, "amino_acid": "R", "source_candidate_count": None,
        "directional_pass_count": 0,
        "candidate_metrics": [{
            "coarse_status": "FAIL_ANCHOR_DISTANCE",
            "minimum_receptor_distance_angstrom": 4.0,
            "minimum_scaffold_backbone_distance_angstrom": 3.0,
            "closest_to_satisfied_anchor": {"distance_excess_angstrom": 2.0},
        }],
    }


def test_negative_with_unknown_candidate_inventory_is_bounded_and_soft() -> None:
    item = OnDemandProviderEvidenceAdapter().adapt(
        request_action_identity=request(), decision_evidence=decision(),
        proposed_action_trace=trace(),
    )
    assert item.state is EvidenceState.INFEASIBLE_BOUNDED
    assert item.hard_mask_eligible is False
    assert item.available_candidate_count is None


def test_positive_provider_decision_is_feasible_support() -> None:
    item = OnDemandProviderEvidenceAdapter().adapt(
        request_action_identity=request(), decision_evidence=decision(True),
        proposed_action_trace=trace(),
    )
    assert item.state is EvidenceState.FEASIBLE
    assert item.simultaneous_support_fraction == 1.0


def test_dynamic_sequence_changes_identity() -> None:
    adapter = OnDemandProviderEvidenceAdapter()
    first = adapter.adapt(
        request_action_identity=request("AAAA"), decision_evidence=decision(),
        proposed_action_trace=trace(),
    )
    second = adapter.adapt(
        request_action_identity=request("ARAA"), decision_evidence=decision(),
        proposed_action_trace=trace(),
    )
    assert first.request_fingerprint != second.request_fingerprint


def test_request_trace_action_mismatch_is_rejected() -> None:
    bad = trace()
    bad["amino_acid"] = "K"
    with pytest.raises(ValueError, match="identity differs"):
        OnDemandProviderEvidenceAdapter().adapt(
            request_action_identity=request(), decision_evidence=decision(),
            proposed_action_trace=bad,
        )
PY

cat >"$PAYLOAD/docs/architecture/provider_evidence_shadow_view.md" <<'MD'
# Provider Evidence Adapter and Shadow View

Stage 121R0G joins immutable on-demand provider decision evidence to candidate-level coarse/directional traces by their
provider evidence fingerprint. The adapter uses the exact dynamic MCTS sequence and geometry fingerprint; it never
substitutes the static scaffold sequence.

The resulting sparse Lx20x10 view is shadow-only. It is serialized and audited but is not passed to the neural network,
PUCT, or action mask. All current negative decisions remain `INFEASIBLE_BOUNDED` because the retained BBDep candidate
inventory is limited and the complete source inventory is not proven exhausted. Consequently their hard-mask count is
zero. Unevaluated Lx20 cells remain explicit unknowns.

Later wiring requires an information-content and retry-coverage audit before any model architecture change.
MD

FILES=(
  src/foldbindrl/mcts/dynamic_atom_feasibility_adapter.py
  scripts/diagnostics/build_shadow_dynamic_atom_feasibility_view.py
  tests/unit/mcts/test_dynamic_atom_feasibility_adapter.py
  docs/architecture/provider_evidence_shadow_view.md
)

rollback() {
  local relative
  for relative in "${FILES[@]}"; do
    if test -f "$BACKUP/$relative"; then
      mkdir -p "$(dirname "$PROJECT/$relative")"
      cp -p "$BACKUP/$relative" "$PROJECT/$relative"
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
    rollback
    fail 121 "INSTALL_FAILED:$relative"
  }
done
chmod 750 "$PROJECT/scripts/diagnostics/build_shadow_dynamic_atom_feasibility_view.py"

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
  "$PROJECT/src/foldbindrl/mcts/dynamic_atom_feasibility_adapter.py" \
  "$PROJECT/scripts/diagnostics/build_shadow_dynamic_atom_feasibility_view.py" \
  "$PROJECT/tests/unit/mcts/test_dynamic_atom_feasibility_adapter.py" >>"$LOG" 2>&1
SYNTAX_RC=$?
if test "$SYNTAX_RC" -ne 0; then rollback; fail 121 "SYNTAX_FAILED"; fi

cd "$PROJECT" || { rollback; fail 121 "PROJECT_CD_FAILED"; }
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
  tests/unit/mcts/test_dynamic_atom_feasibility.py \
  tests/unit/mcts/test_dynamic_atom_feasibility_adapter.py >>"$LOG" 2>&1
TEST_RC=$?
if test "$TEST_RC" -ne 0; then rollback; fail 121 "ADAPTER_TEST_FAILED"; fi

PYTHONPATH="$PROJECT/src" "$PYTHON" \
  "$PROJECT/scripts/diagnostics/build_shadow_dynamic_atom_feasibility_view.py" \
  --r0c-result "$R0C_RESULT" \
  --evidence-root "$EVIDENCE_ROOT" \
  --output "$RESULT" \
  >"$REPORT/shadow.stdout" 2>"$STDERR"
SHADOW_RC=$?
cat "$REPORT/shadow.stdout" >>"$LOG"
cat "$STDERR" >>"$LOG"
if test "$SHADOW_RC" -ne 0; then rollback; fail 121 "SHADOW_VIEW_BUILD_FAILED"; fi

"$PYTHON" - "$RESULT" "$SYNTAX_RC" "$TEST_RC" "$SHADOW_RC" >"$SUMMARY" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)
print("STAGE_121R0G_STATUS=PASS")
print("IMPLEMENTATION_SCOPE=PROVIDER_ADAPTER_AND_SHADOW_VIEW_ONLY")
print("PROVIDER_EVIDENCE_ADAPTER_READY=true")
print("DYNAMIC_SEQUENCE_IDENTITY_PRESERVED=true")
print("PROVENANCE_LINKED_EVIDENCE_COUNT=" + str(value["provider_evidence_link_count"]))
print("DYNAMIC_FEASIBILITY_EVIDENCE_COUNT=" + str(value["dynamic_evidence_count"]))
print("UNIQUE_DYNAMIC_REQUEST_COUNT=" + str(value["unique_dynamic_request_count"]))
print("DUPLICATE_DYNAMIC_REQUEST_COUNT=" + str(value["duplicate_dynamic_request_count"]))
print("SHADOW_VIEW_COUNT=" + str(value["shadow_view_count"]))
print("FEATURE_SHAPE=" + value["feature_shape"])
print("EVIDENCE_STATE_COUNTS=" + json.dumps(value["evidence_state_counts"], sort_keys=True))
print("HARD_MASK_ELIGIBLE_EVIDENCE_COUNT=" + str(value["hard_mask_eligible_evidence_count"]))
print("BOUNDED_NEGATIVE_PRESERVED_AS_SOFT_EVIDENCE_COUNT=" + str(value["bounded_negative_preserved_as_soft_evidence_count"]))
print("UNKNOWN_ACTION_COUNT=" + str(value["unknown_action_count"]))
print("SHADOW_MODE=true")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("ACTION_MASK_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("TERMINAL_REWARD_CHANGED=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("SYNTAX_RC=" + sys.argv[2])
print("TEST_RC=" + sys.argv[3])
print("SHADOW_RC=" + sys.argv[4])
print("RESULT=/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.json")
print("STDERR=/tmp/a_x/121R0G_dynamic_atom_feasibility_shadow_view.stderr")
print("LOG=/tmp/a_x/121R0G_implement_provider_evidence_adapter_and_shadow_view.log")
PY

cat "$SUMMARY"
exit 0
