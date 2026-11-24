#!/usr/bin/env bash
set -u

# Stage 121R0C -- exact coarse-geometry metric audit.
# Reuses the R0B exact-replay implementation by import and adds diagnostic-only
# metric capture. Production provider code and all scientific thresholds remain unchanged.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
CONFIG="${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}"
INTERNAL="$PROJECT/cache/interleaved_internal_node_evidence/8132d52354d74b3d0baa23e59dacb946811f5b6b7997e0d3a6881a9e62f68bdb.json"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence/692139321729ce010ff5e78c1dc6f6875e03b1337b5fa2c661312070be38064e"
R0B_DIAGNOSTIC="$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"
DEST="$PROJECT/scripts/diagnostics/audit_coarse_geometry_distance_metrics.py"
RESULT="$OUT_ROOT/121R0C_coarse_geometry_distance_metrics.json"
STDERR="$OUT_ROOT/121R0C_coarse_geometry_distance_metrics.stderr"
SUMMARY="$OUT_ROOT/121R0C_SUMMARY.txt"
LOG="$OUT_ROOT/121R0C_audit_coarse_geometry_distance_metrics.log"

mkdir -p "$OUT_ROOT"
report="$OUT_ROOT/foldbindrl_stage121r0c_$(date -u +%Y%m%dT%H%M%SZ)_$$"
staged="$report/staged"
backup="$report/backup"
mkdir -p "$staged/scripts/diagnostics" "$backup"
: >"$LOG"

rollback() {
  if [ -f "$backup/audit_coarse_geometry_distance_metrics.py" ]; then
    install -m 750 "$backup/audit_coarse_geometry_distance_metrics.py" "$DEST"
  else
    rm -f "$DEST"
  fi
}

if [ -f "$DEST" ]; then
  cp -p "$DEST" "$backup/audit_coarse_geometry_distance_metrics.py"
fi

cat >"$staged/scripts/diagnostics/audit_coarse_geometry_distance_metrics.py" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations

import argparse
import contextlib
import hashlib
import importlib.util
import io
import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable

import foldbindrl.rotamer_library.geometric_screen as geometric_screen_module


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def sha(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    return value


def numeric_summary(values: Iterable[float]) -> dict[str, Any]:
    ordered = sorted(float(value) for value in values if math.isfinite(float(value)))
    if not ordered:
        return {"count": 0, "minimum": None, "median": None, "p90": None, "maximum": None}
    p90_index = min(len(ordered) - 1, max(0, math.ceil(0.90 * len(ordered)) - 1))
    return {
        "count": len(ordered),
        "minimum": ordered[0],
        "median": float(statistics.median(ordered)),
        "p90": ordered[p90_index],
        "maximum": ordered[-1],
    }


def import_r0b(path: Path) -> Any:
    spec = importlib.util.spec_from_file_location("stage121r0b_exact_replay", path)
    if spec is None or spec.loader is None:
        raise RuntimeError("cannot load the installed Stage 121R0B diagnostic")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--internal-node-evidence", required=True, type=Path)
    parser.add_argument("--provider-evidence-root", required=True, type=Path)
    parser.add_argument("--r0b-diagnostic", required=True, type=Path)
    parser.add_argument("--expected-proposal-count", type=int, default=80)
    args = parser.parse_args()

    r0b = import_r0b(args.r0b_diagnostic.resolve())
    original_coarse_screen = r0b.CoarseTrace.screen
    original_summarize_query = r0b.summarize_query

    def enhanced_coarse_screen(self: Any, expanded: Any, **kwargs: Any) -> Any:
        decision = original_coarse_screen(self, expanded, **kwargs)
        event = self.trace.active_candidate
        if event is None:
            raise RuntimeError("enhanced coarse audit lacks an active candidate")
        anchors = tuple(kwargs.get("anchors", ()))
        compatible_metrics = []
        for anchor in anchors:
            if expanded.amino_acid not in anchor.partner_amino_acids:
                continue
            points = geometric_screen_module._feature_points(
                expanded, anchor.interaction_kind
            )
            if not points:
                continue
            distance = min(
                geometric_screen_module._distance(point, anchor.position)
                for point in points
            )
            compatible_metrics.append(
                {
                    "anchor_id": str(anchor.anchor_id),
                    "interaction_kind": str(anchor.interaction_kind),
                    "directional": bool(anchor.directional),
                    "distance_angstrom": float(distance),
                    "distance_tolerance_angstrom": float(anchor.distance_tolerance),
                    "distance_excess_angstrom": float(
                        distance - anchor.distance_tolerance
                    ),
                    "satisfied": bool(distance <= anchor.distance_tolerance),
                    "weight": float(anchor.weight),
                }
            )
        closest = None
        if compatible_metrics:
            closest = min(
                compatible_metrics,
                key=lambda value: (
                    value["distance_excess_angstrom"],
                    value["distance_angstrom"],
                    value["anchor_id"],
                ),
            )
        event["closest_to_satisfied_anchor"] = closest
        event["feature_bearing_compatible_anchor_count"] = len(compatible_metrics)
        event["hard_clash_threshold_angstrom"] = float(
            self.base.config.hard_clash_distance_angstrom
        )
        return decision

    def enhanced_summarize_query(query: dict[str, Any]) -> dict[str, Any]:
        summary = original_summarize_query(query)
        if query["is_proposed_action"]:
            metrics = []
            for event in query["candidate_events"]:
                decision = event.get("coarse_decision")
                metrics.append(
                    {
                        "candidate_id": event["candidate_id"],
                        "rank": event["rank"],
                        "probability": event["probability"],
                        "sidechain_heavy_atom_count": event[
                            "sidechain_heavy_atom_count"
                        ],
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
                            else decision[
                                "minimum_scaffold_backbone_distance_angstrom"
                            ]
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
                    }
                )
            summary["candidate_metrics"] = metrics
        return summary

    r0b.CoarseTrace.screen = enhanced_coarse_screen
    r0b.summarize_query = enhanced_summarize_query

    saved_argv = list(sys.argv)
    replay_stdout = io.StringIO()
    try:
        sys.argv = [
            str(args.r0b_diagnostic),
            "--project-root", str(args.project_root),
            "--config", str(args.config),
            "--internal-node-evidence", str(args.internal_node_evidence),
            "--provider-evidence-root", str(args.provider_evidence_root),
            "--expected-proposal-count", str(args.expected_proposal_count),
        ]
        with contextlib.redirect_stdout(replay_stdout):
            r0b.main()
    finally:
        sys.argv = saved_argv
    replay_text = replay_stdout.getvalue().strip()
    replay = json.loads(replay_text)
    if replay.get("status") != "PASS":
        raise RuntimeError("underlying exact replay did not pass")

    internal = load_json(args.internal_node_evidence.resolve())
    packing_current = {
        str(record["node_id"]): bool(record["packing_features_current"])
        for record in internal["records"]
    }

    status_counts = Counter()
    status_by_amino_acid: dict[str, Counter[str]] = defaultdict(Counter)
    status_by_feature_currency: dict[str, Counter[str]] = defaultdict(Counter)
    anchor_excess = []
    anchor_distance = []
    anchor_tolerance = []
    anchor_kind_counts = Counter()
    anchor_excess_by_amino_acid: dict[str, list[float]] = defaultdict(list)
    receptor_minimums = []
    scaffold_minimums = []
    clash_origin_counts = Counter()
    candidate_count = 0

    for record in replay["records"]:
        current = packing_current[str(record["node_id"])]
        record["packing_features_current"] = current
        amino_acid = str(record["target_amino_acid"])
        metrics = record["proposed_action_trace"].get("candidate_metrics", [])
        for metric in metrics:
            candidate_count += 1
            status = str(metric["coarse_status"])
            status_counts[status] += 1
            status_by_amino_acid[amino_acid][status] += 1
            status_by_feature_currency[str(current).lower()][status] += 1
            if status == "FAIL_ANCHOR_DISTANCE":
                closest = metric.get("closest_to_satisfied_anchor")
                if closest is not None:
                    excess = float(closest["distance_excess_angstrom"])
                    anchor_excess.append(excess)
                    anchor_distance.append(float(closest["distance_angstrom"]))
                    anchor_tolerance.append(
                        float(closest["distance_tolerance_angstrom"])
                    )
                    anchor_kind_counts[str(closest["interaction_kind"])] += 1
                    anchor_excess_by_amino_acid[amino_acid].append(excess)
            if status == "FAIL_HARD_CLASH":
                receptor_count = int(metric["receptor_hard_clash_count"] or 0)
                scaffold_count = int(
                    metric["scaffold_backbone_hard_clash_count"] or 0
                )
                if receptor_count and scaffold_count:
                    clash_origin_counts["RECEPTOR_AND_SCAFFOLD"] += 1
                elif receptor_count:
                    clash_origin_counts["RECEPTOR_ONLY"] += 1
                elif scaffold_count:
                    clash_origin_counts["SCAFFOLD_ONLY"] += 1
                else:
                    clash_origin_counts["NO_COUNT_INCONSISTENCY"] += 1
                receptor_distance = metric["minimum_receptor_distance_angstrom"]
                scaffold_distance = metric[
                    "minimum_scaffold_backbone_distance_angstrom"
                ]
                if receptor_distance is not None:
                    receptor_minimums.append(float(receptor_distance))
                if scaffold_distance is not None:
                    scaffold_minimums.append(float(scaffold_distance))

    result = {
        "status": "PASS",
        "contract": "stage121r0c-coarse-geometry-distance-metric-audit-v1",
        "source_processing": "READ_ONLY_EXACT_REPLAY",
        "source_r0b_audit_fingerprint": replay["audit_fingerprint"],
        "audited_proposal_count": replay["audited_proposal_count"],
        "exact_decision_reproduction_count": replay[
            "exact_decision_reproduction_count"
        ],
        "audited_proposed_candidate_count": candidate_count,
        "coarse_status_counts": dict(sorted(status_counts.items())),
        "coarse_status_counts_by_amino_acid": {
            key: dict(sorted(value.items()))
            for key, value in sorted(status_by_amino_acid.items())
        },
        "coarse_status_counts_by_packing_feature_currency": {
            key: dict(sorted(value.items()))
            for key, value in sorted(status_by_feature_currency.items())
        },
        "anchor_distance_excess_angstrom": numeric_summary(anchor_excess),
        "closest_anchor_distance_angstrom": numeric_summary(anchor_distance),
        "closest_anchor_tolerance_angstrom": numeric_summary(anchor_tolerance),
        "closest_anchor_interaction_kind_counts": dict(
            sorted(anchor_kind_counts.items())
        ),
        "anchor_distance_excess_by_amino_acid": {
            key: numeric_summary(value)
            for key, value in sorted(anchor_excess_by_amino_acid.items())
        },
        "hard_clash_origin_counts": dict(sorted(clash_origin_counts.items())),
        "hard_clash_minimum_receptor_distance_angstrom": numeric_summary(
            receptor_minimums
        ),
        "hard_clash_minimum_scaffold_distance_angstrom": numeric_summary(
            scaffold_minimums
        ),
        "hard_clash_threshold_angstrom": 1.80,
        "records": replay["records"],
        "model_and_checkpoint_changed": False,
        "policy_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
    }
    result["audit_fingerprint"] = sha(result)
    print(json.dumps(result, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
PY

PATCH_RC=0
install -m 750 \
  "$staged/scripts/diagnostics/audit_coarse_geometry_distance_metrics.py" \
  "$DEST" || PATCH_RC=$?

SYNTAX_RC=0
"$PYTHON" -m py_compile "$DEST" || SYNTAX_RC=$?

HELP_RC=0
PYTHONPATH="$PROJECT/src" "$PYTHON" "$DEST" --help >/dev/null || HELP_RC=$?

RUN_RC=1
if [ "$PATCH_RC" -eq 0 ] && [ "$SYNTAX_RC" -eq 0 ] && [ "$HELP_RC" -eq 0 ] \
    && [ -f "$R0B_DIAGNOSTIC" ]; then
  PYTHONPATH="$PROJECT/src" \
  "$PYTHON" "$DEST" \
    --project-root "$PROJECT" \
    --config "$CONFIG" \
    --internal-node-evidence "$INTERNAL" \
    --provider-evidence-root "$EVIDENCE_ROOT" \
    --r0b-diagnostic "$R0B_DIAGNOSTIC" \
    --expected-proposal-count 80 \
    >"$RESULT" 2>"$STDERR"
  RUN_RC=$?
fi

AUDIT_RC=1
if [ "$RUN_RC" -eq 0 ]; then
  "$PYTHON" - "$RESULT" <<'PY' >"$SUMMARY"
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    value = json.load(handle)

print("STAGE_121R0C_STATUS=PASS")
print("SOURCE_PROCESSING=READ_ONLY_EXACT_REPLAY")
print(f"AUDITED_PROPOSAL_COUNT={value['audited_proposal_count']}")
print(f"EXACT_DECISION_REPRODUCTION_COUNT={value['exact_decision_reproduction_count']}")
print(f"AUDITED_PROPOSED_CANDIDATE_COUNT={value['audited_proposed_candidate_count']}")
print("COARSE_STATUS_COUNTS=" + json.dumps(value["coarse_status_counts"], sort_keys=True))
print("ANCHOR_DISTANCE_EXCESS_ANGSTROM=" + json.dumps(value["anchor_distance_excess_angstrom"], sort_keys=True))
print("CLOSEST_ANCHOR_DISTANCE_ANGSTROM=" + json.dumps(value["closest_anchor_distance_angstrom"], sort_keys=True))
print("CLOSEST_ANCHOR_TOLERANCE_ANGSTROM=" + json.dumps(value["closest_anchor_tolerance_angstrom"], sort_keys=True))
print("CLOSEST_ANCHOR_INTERACTION_KIND_COUNTS=" + json.dumps(value["closest_anchor_interaction_kind_counts"], sort_keys=True))
print("HARD_CLASH_ORIGIN_COUNTS=" + json.dumps(value["hard_clash_origin_counts"], sort_keys=True))
print("HARD_CLASH_MINIMUM_RECEPTOR_DISTANCE_ANGSTROM=" + json.dumps(value["hard_clash_minimum_receptor_distance_angstrom"], sort_keys=True))
print("HARD_CLASH_MINIMUM_SCAFFOLD_DISTANCE_ANGSTROM=" + json.dumps(value["hard_clash_minimum_scaffold_distance_angstrom"], sort_keys=True))
print("PACKING_FEATURE_CURRENCY_COUNTS=" + json.dumps(value["coarse_status_counts_by_packing_feature_currency"], sort_keys=True))
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("POLICY_CHANGED=false")
print("ACTION_MASK_CHANGED=false")
print("PHYSICAL_THRESHOLDS_CHANGED=false")
print("TERMINAL_REWARD_CHANGED=false")
print("PERSISTENT_PACKING_CACHE_WRITTEN=false")
print("GPU_REQUIRED=false")
print("NEXT_ACTION=CLASSIFY_FEATURE_SEMANTICS_VS_THRESHOLD_VS_TRUE_CLASH")
PY
  AUDIT_RC=$?
fi

cat "$STDERR" >>"$LOG" 2>/dev/null || true
cat "$RESULT" >>"$LOG" 2>/dev/null || true
printf '\n' >>"$LOG"
cat "$SUMMARY" >>"$LOG" 2>/dev/null || true

if [ "$PATCH_RC" -ne 0 ] || [ "$SYNTAX_RC" -ne 0 ] \
    || [ "$HELP_RC" -ne 0 ] || [ "$RUN_RC" -ne 0 ] || [ "$AUDIT_RC" -ne 0 ]; then
  rollback
  cat >"$SUMMARY" <<EOF
STAGE_121R0C_STATUS=FAIL
PATCH_RC=$PATCH_RC
SYNTAX_RC=$SYNTAX_RC
HELP_RC=$HELP_RC
RUN_RC=$RUN_RC
AUDIT_RC=$AUDIT_RC
ROLLBACK_APPLIED=true
MODEL_AND_CHECKPOINT_CHANGED=false
RESULT=$RESULT
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
fi

cat "$SUMMARY"
printf 'DIAGNOSTIC=%s\nRESULT=%s\nSTDERR=%s\nLOG=%s\n' \
  "$DEST" "$RESULT" "$STDERR" "$LOG"

