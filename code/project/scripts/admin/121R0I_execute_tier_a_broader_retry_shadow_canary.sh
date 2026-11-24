#!/usr/bin/env bash
set -uo pipefail

# Stage 121R0I -- execute the nine provenance-bound Tier-A broader retries.
# This is a CPU shadow canary. It never writes the persistent packing cache,
# mutates a search tree, changes the action mask, or resumes training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
PLAN="${PLAN:-$OUT_ROOT/121R0H_shadow_feature_information_and_retry_coverage.json}"
EVIDENCE_ROOT="${EVIDENCE_ROOT:-$PROJECT/cache/on_demand_packing_evidence/692139321729ce010ff5e78c1dc6f6875e03b1337b5fa2c661312070be38064e}"
R0B_DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
DEST="$PROJECT/scripts/diagnostics/execute_tier_a_broader_retry_shadow_canary.py"
RESULT="$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.json"
STDERR="$OUT_ROOT/121R0I_tier_a_broader_retry_shadow_canary.stderr"
SUMMARY="$OUT_ROOT/121R0I_SUMMARY.txt"
LOG="$OUT_ROOT/121R0I_execute_tier_a_broader_retry_shadow_canary.log"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
GEOMETRY_AUDIT="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0i_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R0I_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "BROADER_RETRY_EXECUTED=false"
    echo "PRODUCTION_MCTS_WIRED=false"
    echo "MODEL_INPUT_WIRED=false"
    echo "ACTION_MASK_CHANGED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "PERSISTENT_PACKING_CACHE_WRITTEN=false"
    echo "REPORT=$report"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$PLAN" "$R0B_DIAGNOSTIC" "$CONTEXT" "$VERIFIED" \
  "$FIELD" "$INDEX" "$GEOMETRY_AUDIT" "$RECEPTOR"; do
  test -e "$path" || fail 121 "REQUIRED_INPUT_MISSING:$path"
done
test -d "$SCAFFOLD_ROOT" || fail 121 "SCAFFOLD_ROOT_MISSING"
test -d "$EVIDENCE_ROOT" || fail 121 "PROVIDER_EVIDENCE_ROOT_MISSING"

if test -f "$DEST"; then
  cp -p "$DEST" "$backup/execute_tier_a_broader_retry_shadow_canary.py"
fi

cat >"$staged/scripts/diagnostics/execute_tier_a_broader_retry_shadow_canary.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import math
import sys
from collections import Counter
from pathlib import Path
from typing import Any, Mapping

import foldbindrl.rotamer_library.geometric_screen as geometric_screen_module
from foldbindrl.mcts.dynamic_atom_feasibility_adapter import OnDemandProviderEvidenceAdapter
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def fingerprint(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path: Path, *, require_pass: bool = False) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    if require_pass and value.get("status") != "PASS":
        raise RuntimeError(f"PASS artifact required: {path}")
    return value


def import_r0b(path: Path) -> Any:
    spec = importlib.util.spec_from_file_location("stage121r0b_retry_trace", path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load installed R0B diagnostic")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def install_metric_trace(r0b: Any) -> None:
    original_screen = r0b.CoarseTrace.screen
    original_summarize = r0b.summarize_query

    def enhanced_screen(self: Any, expanded: Any, **kwargs: Any) -> Any:
        decision = original_screen(self, expanded, **kwargs)
        event = self.trace.active_candidate
        if event is None:
            raise RuntimeError("coarse screen lacks active candidate")
        compatible = []
        for anchor in tuple(kwargs.get("anchors", ())):
            if expanded.amino_acid not in anchor.partner_amino_acids:
                continue
            points = geometric_screen_module._feature_points(
                expanded, anchor.interaction_kind,
            )
            if not points:
                continue
            distance = min(
                geometric_screen_module._distance(point, anchor.position)
                for point in points
            )
            compatible.append({
                "anchor_id": str(anchor.anchor_id),
                "interaction_kind": str(anchor.interaction_kind),
                "directional": bool(anchor.directional),
                "distance_angstrom": float(distance),
                "distance_tolerance_angstrom": float(anchor.distance_tolerance),
                "distance_excess_angstrom": float(distance - anchor.distance_tolerance),
                "satisfied": bool(distance <= anchor.distance_tolerance),
                "weight": float(anchor.weight),
            })
        event["closest_to_satisfied_anchor"] = (
            min(
                compatible,
                key=lambda item: (
                    item["distance_excess_angstrom"],
                    item["distance_angstrom"],
                    item["anchor_id"],
                ),
            ) if compatible else None
        )
        event["feature_bearing_compatible_anchor_count"] = len(compatible)
        event["hard_clash_threshold_angstrom"] = float(
            self.base.config.hard_clash_distance_angstrom
        )
        return decision

    def enhanced_summarize(query: dict[str, Any]) -> dict[str, Any]:
        summary = original_summarize(query)
        if query["is_proposed_action"]:
            metrics = []
            for event in query["candidate_events"]:
                decision = event.get("coarse_decision")
                metrics.append({
                    "candidate_id": event["candidate_id"],
                    "rank": event["rank"],
                    "probability": event["probability"],
                    "sidechain_heavy_atom_count": event["sidechain_heavy_atom_count"],
                    "coarse_status": event["coarse_status"],
                    "receptor_hard_clash_count": (
                        None if decision is None
                        else int(decision["receptor_hard_clash_count"])
                    ),
                    "scaffold_backbone_hard_clash_count": (
                        None if decision is None
                        else int(decision["scaffold_backbone_hard_clash_count"])
                    ),
                    "minimum_receptor_distance_angstrom": (
                        None if decision is None
                        else decision["minimum_receptor_distance_angstrom"]
                    ),
                    "minimum_scaffold_backbone_distance_angstrom": (
                        None if decision is None
                        else decision["minimum_scaffold_backbone_distance_angstrom"]
                    ),
                    "compatible_anchor_count": (
                        None if decision is None
                        else int(decision["compatible_anchor_count"])
                    ),
                    "feature_bearing_compatible_anchor_count": event.get(
                        "feature_bearing_compatible_anchor_count"
                    ),
                    "best_anchor_distance_angstrom": (
                        None if decision is None
                        else decision["best_anchor_distance_angstrom"]
                    ),
                    "closest_to_satisfied_anchor": event.get(
                        "closest_to_satisfied_anchor"
                    ),
                    "hard_clash_threshold_angstrom": event.get(
                        "hard_clash_threshold_angstrom"
                    ),
                })
            summary["candidate_metrics"] = metrics
        return summary

    r0b.CoarseTrace.screen = enhanced_screen
    r0b.summarize_query = enhanced_summarize


def decision_document(decision: Any) -> dict[str, Any]:
    return {
        "request_fingerprint": decision.request_fingerprint,
        "provider_id": decision.provider_id,
        "feasible": bool(decision.feasible),
        "reason": decision.reason,
        "packing_fingerprints": list(decision.packing_fingerprints),
        "evaluated_candidate_count": int(decision.evaluated_candidate_count),
        "decision_fingerprint": decision.decision_fingerprint,
    }


def classify_yield(
    *, baseline: Mapping[str, Any], decision: Any, trace: Mapping[str, Any],
) -> str:
    baseline_directional = int(baseline.get("directional_pass_count", 0))
    baseline_candidates = int(baseline.get("candidate_count", 0))
    directional = int(trace.get("directional_pass_count", 0))
    coarse = int(trace.get("coarse_pass_count", 0))
    candidates = len(trace.get("candidate_metrics", ()))
    if bool(decision.feasible):
        return "RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"
    if directional > baseline_directional:
        return "GAINED_DIRECTIONAL_SUPPORT_NOT_PACKABLE"
    if coarse > 0 and baseline_directional == 0:
        return "GAINED_COARSE_SUPPORT_NOT_DIRECTIONAL"
    if candidates > baseline_candidates:
        return "EXPANDED_ROTAMER_INVENTORY_NO_PHYSICAL_GAIN"
    return "NO_OBSERVED_GAIN"


def numeric_summary(values: list[float]) -> dict[str, Any]:
    ordered = sorted(float(value) for value in values if math.isfinite(float(value)))
    if not ordered:
        return {"count": 0, "minimum": None, "median": None, "maximum": None}
    middle = len(ordered) // 2
    median = (
        ordered[middle] if len(ordered) % 2
        else (ordered[middle - 1] + ordered[middle]) / 2.0
    )
    return {
        "count": len(ordered), "minimum": ordered[0],
        "median": median, "maximum": ordered[-1],
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--plan", required=True, type=Path)
    parser.add_argument("--provider-evidence-root", required=True, type=Path)
    parser.add_argument("--r0b-diagnostic", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--expected-request-count", type=int, default=9)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    project = args.project_root.resolve()
    plan = load(args.plan.resolve(), require_pass=True)
    records = plan.get("tier_a_first_canary")
    config_value = plan.get("tier_a_recommended_config")
    if not isinstance(records, list) or len(records) != args.expected_request_count:
        raise RuntimeError("Tier-A canary inventory differs")
    if not isinstance(config_value, dict):
        raise RuntimeError("Tier-A recommended config is missing")
    expected_config = {
        "maximum_candidates_per_amino_acid": 32,
        "cumulative_probability": 0.995,
        "maximum_active_positions": 16,
        "minimum_packed_positions": 2,
        "execution_scope": "SHADOW_ONLY_NO_TREE_MUTATION",
    }
    if config_value != expected_config:
        raise RuntimeError("Tier-A broader retry config differs")
    request_ids = [str(item["dynamic_request_fingerprint"]) for item in records]
    if len(set(request_ids)) != len(request_ids):
        raise RuntimeError("Tier-A request identities are not unique")

    r0b = import_r0b(args.r0b_diagnostic.resolve())
    install_metric_trace(r0b)
    resolver = StaticGeometryResolver(
        project_root=project,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        field_artifact=args.field_artifact.resolve(),
        scaffold_root=args.scaffold_root.resolve(),
        receptor_path=args.receptor.resolve(),
    )
    provider_config = OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=32,
        cumulative_probability=0.995,
        maximum_active_positions=16,
    )
    if provider_config.minimum_packed_positions != 2:
        raise RuntimeError("installed physical minimum packed-position threshold differs")
    provider = BBDepOnDemandPackingProvider(
        project_root=project,
        resolver=resolver,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        index_artifact=args.index_artifact.resolve(),
        geometry_audit_artifact=args.geometry_audit.resolve(),
        config=provider_config,
    )
    trace = r0b.TraceSession()
    provider._candidate_provider = r0b.CandidateProviderTrace(
        provider._candidate_provider, trace,
    )
    provider._expander = r0b.ExpanderTrace(provider._expander, trace)
    provider._coarse = r0b.CoarseTrace(provider._coarse, trace)
    provider._directional = r0b.DirectionalTrace(provider._directional, trace)
    provider._packer = r0b.PackerTrace(provider._packer, trace)
    adapter = OnDemandProviderEvidenceAdapter()

    outputs = []
    yield_counts: Counter[str] = Counter()
    reason_counts: Counter[str] = Counter()
    evidence_state_counts: Counter[str] = Counter()
    evaluated_counts = []
    proposed_counts = []
    try:
        for ordinal, baseline in enumerate(records, start=1):
            provider_fp = str(baseline["provider_evidence_fingerprint"])
            evidence_path = args.provider_evidence_root.resolve() / f"{provider_fp}.json"
            historical_doc = load(evidence_path)
            if str(historical_doc.get("evidence_fingerprint")) != provider_fp:
                raise RuntimeError("historical evidence fingerprint differs")
            action = historical_doc["request_action_identity"]
            if str(action["context_id"]) != str(baseline["context_id"]):
                raise RuntimeError("Tier-A context provenance differs")
            sequence = str(action["current_sequence"])
            if hashlib.sha256(sequence.encode("utf-8")).hexdigest() \
                    != str(baseline["current_sequence_sha256"]):
                raise RuntimeError("Tier-A dynamic sequence provenance differs")
            request = OnDemandPackingRequest.create(
                context_id=str(action["context_id"]),
                scaffold_id=str(action["scaffold_id"]),
                pose_id=str(action["pose_id"]),
                current_sequence=sequence,
                position=int(action["position"]),
                target_amino_acid=str(action["target_amino_acid"]),
                remaining_budget=int(action["remaining_budget"]),
                mutation_history=action["mutation_history"],
            )
            if request.request_fingerprint != str(action["request_fingerprint"]):
                raise RuntimeError("historical request reconstruction differs")
            if request.position != int(baseline["position"]) \
                    or request.target_amino_acid != str(baseline["target_amino_acid"]):
                raise RuntimeError("Tier-A action provenance differs")
            trace.prepare(provider, request)
            geometry = resolver.resolve(request.context_id)
            if geometry.geometry_fingerprint != str(action["geometry_fingerprint"]):
                raise RuntimeError("static geometry provenance differs")
            decision = provider.evaluate(request, geometry)
            if trace.query_index != len(trace.query_queue):
                raise RuntimeError("provider did not consume expected query inventory")
            summaries = [r0b.summarize_query(value) for value in trace.queries]
            proposed = [value for value in summaries if value["is_proposed_action"]]
            if len(proposed) != 1:
                raise RuntimeError("exactly one proposed action trace is required")
            proposed_trace = proposed[0]
            dynamic = adapter.adapt(
                request_action_identity=action,
                decision_evidence=decision_document(decision),
                proposed_action_trace=proposed_trace,
                authoritative_exhaustion=False,
            )
            if dynamic.hard_mask_eligible:
                raise RuntimeError("bounded broader retry became hard-mask eligible")
            outcome = classify_yield(
                baseline=baseline, decision=decision, trace=proposed_trace,
            )
            yield_counts[outcome] += 1
            reason_counts[str(decision.reason)] += 1
            evidence_state_counts[dynamic.state.value] += 1
            evaluated_counts.append(float(decision.evaluated_candidate_count))
            proposed_counts.append(float(len(proposed_trace["candidate_metrics"])))
            outputs.append({
                "ordinal": ordinal,
                "root_id": str(baseline["root_id"]),
                "node_id": str(baseline["node_id"]),
                "request_fingerprint": request.request_fingerprint,
                "historical_provider_evidence_fingerprint": provider_fp,
                "historical_tier": str(baseline["tier"]),
                "historical_candidate_count": int(baseline["candidate_count"]),
                "historical_directional_pass_count": int(
                    baseline["directional_pass_count"]
                ),
                "historical_reason": str(
                    historical_doc["decision_evidence"]["reason"]
                ),
                "broader_decision": decision_document(decision),
                "broader_proposed_action_trace": proposed_trace,
                "broader_dynamic_evidence": dynamic.to_document(),
                "retry_yield_classification": outcome,
                "eligible_query_count": len(summaries),
                "packer_calls": list(trace.packer_calls),
            })
            print(
                f"[{ordinal}/{len(records)}] {request.request_fingerprint[:12]} "
                f"{outcome} {decision.reason}", file=sys.stderr, flush=True,
            )
    finally:
        provider.close()

    rescued = int(yield_counts["RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"])
    gained = rescued + int(yield_counts["GAINED_DIRECTIONAL_SUPPORT_NOT_PACKABLE"]) \
        + int(yield_counts["GAINED_COARSE_SUPPORT_NOT_DIRECTIONAL"])
    result = {
        "contract": "stage121r0i-tier-a-broader-retry-shadow-canary-v1",
        "status": "PASS",
        "source_processing": "PROVENANCE_BOUND_SHADOW_RETRY_NO_TREE_MUTATION",
        "source_plan_sha256": hashlib.sha256(args.plan.resolve().read_bytes()).hexdigest(),
        "broader_provider_id": provider.provider_id,
        "broader_retry_config": expected_config,
        "request_count": len(outputs),
        "exact_request_reconstruction_count": len(outputs),
        "retry_yield_counts": dict(sorted(yield_counts.items())),
        "broader_decision_reason_counts": dict(sorted(reason_counts.items())),
        "broader_evidence_state_counts": dict(sorted(evidence_state_counts.items())),
        "rescued_feasible_count": rescued,
        "new_atom_level_support_count": gained,
        "evaluated_candidate_count": numeric_summary(evaluated_counts),
        "proposed_rotamer_count": numeric_summary(proposed_counts),
        "hard_mask_eligible_evidence_count": 0,
        "broader_retry_executed": True,
        "shadow_mode": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "next_stage": "121R0J_CLASSIFY_RETRY_YIELD_AND_FEATURE_WIRING_READINESS",
        "records": outputs,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("records")
    result["audit_fingerprint"] = fingerprint(fingerprint_source)
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS", "request_count": len(outputs),
        "rescued_feasible_count": rescued,
        "new_atom_level_support_count": gained,
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
PY

PATCH_RC=0
install -m 750 \
  "$staged/scripts/diagnostics/execute_tier_a_broader_retry_shadow_canary.py" \
  "$DEST" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$DEST" || SYNTAX_RC=$?

HELP_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" --help >/dev/null || HELP_RC=$?

RUN_RC=1
if test "$PATCH_RC" -eq 0 && test "$SYNTAX_RC" -eq 0 && test "$HELP_RC" -eq 0; then
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" \
    --project-root "$PROJECT" \
    --plan "$PLAN" \
    --provider-evidence-root "$EVIDENCE_ROOT" \
    --r0b-diagnostic "$R0B_DIAGNOSTIC" \
    --context-artifact "$CONTEXT" \
    --verified-context-artifact "$VERIFIED" \
    --field-artifact "$FIELD" \
    --index-artifact "$INDEX" \
    --geometry-audit "$GEOMETRY_AUDIT" \
    --scaffold-root "$SCAFFOLD_ROOT" \
    --receptor "$RECEPTOR" \
    --expected-request-count 9 \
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
if value.get("status") != "PASS" or value.get("request_count") != 9:
    raise RuntimeError("R0I result contract differs")
if value.get("hard_mask_eligible_evidence_count") != 0:
    raise RuntimeError("bounded retry incorrectly enabled a hard mask")
print("STAGE_121R0I_STATUS=PASS")
print("SOURCE_PROCESSING=PROVENANCE_BOUND_SHADOW_RETRY_NO_TREE_MUTATION")
print("TIER_A_BROADER_RETRY_EXECUTED=true")
print("REQUEST_COUNT=" + str(value["request_count"]))
print("EXACT_REQUEST_RECONSTRUCTION_COUNT=" + str(value["exact_request_reconstruction_count"]))
print("RETRY_YIELD_COUNTS=" + json.dumps(value["retry_yield_counts"], sort_keys=True))
print("BROADER_DECISION_REASON_COUNTS=" + json.dumps(value["broader_decision_reason_counts"], sort_keys=True))
print("BROADER_EVIDENCE_STATE_COUNTS=" + json.dumps(value["broader_evidence_state_counts"], sort_keys=True))
print("RESCUED_FEASIBLE_COUNT=" + str(value["rescued_feasible_count"]))
print("NEW_ATOM_LEVEL_SUPPORT_COUNT=" + str(value["new_atom_level_support_count"]))
print("EVALUATED_CANDIDATE_COUNT=" + json.dumps(value["evaluated_candidate_count"], sort_keys=True))
print("PROPOSED_ROTAMER_COUNT=" + json.dumps(value["proposed_rotamer_count"], sort_keys=True))
print("HARD_MASK_ELIGIBLE_EVIDENCE_COUNT=0")
print("SHADOW_MODE=true")
print("PRODUCTION_MCTS_WIRED=false")
print("MODEL_INPUT_WIRED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print("PERSISTENT_PACKING_CACHE_WRITTEN=false")
print("GPU_REQUIRED=false")
print("NEXT_STAGE=" + value["next_stage"])
print("PATCH_RC=" + sys.argv[2])
print("SYNTAX_RC=" + sys.argv[3])
print("HELP_RC=" + sys.argv[4])
print("RUN_RC=" + sys.argv[5])
print("RESULT=/tmp/a_x/121R0I_tier_a_broader_retry_shadow_canary.json")
print("STDERR=/tmp/a_x/121R0I_tier_a_broader_retry_shadow_canary.stderr")
print("LOG=/tmp/a_x/121R0I_execute_tier_a_broader_retry_shadow_canary.log")
PY
  AUDIT_RC=$?
fi

if test "$PATCH_RC" -ne 0 || test "$SYNTAX_RC" -ne 0 \
    || test "$HELP_RC" -ne 0 || test "$RUN_RC" -ne 0 || test "$AUDIT_RC" -ne 0; then
  if test -f "$backup/execute_tier_a_broader_retry_shadow_canary.py"; then
    install -m 750 \
      "$backup/execute_tier_a_broader_retry_shadow_canary.py" "$DEST"
  else
    rm -f "$DEST"
  fi
  {
    echo "STAGE_121R0I_STATUS=FAIL"
    echo "RC=12109"
    echo "PATCH_RC=$PATCH_RC"
    echo "SYNTAX_RC=$SYNTAX_RC"
    echo "HELP_RC=$HELP_RC"
    echo "RUN_RC=$RUN_RC"
    echo "AUDIT_RC=$AUDIT_RC"
    echo "ROLLBACK_APPLIED=true"
    echo "PRODUCTION_MCTS_WIRED=false"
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
