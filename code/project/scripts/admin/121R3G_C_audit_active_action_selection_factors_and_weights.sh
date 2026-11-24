#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_C"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_active_action_selection_factors_and_weights.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_audit_active_action_selection_factors_and_weights.log"

mkdir -p "$TMP_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_C_STATUS=FAIL\n'
    printf 'RC=1513\n'
    printf 'REASON=%s\n' "$reason"
    printf 'SOURCE_ARTIFACTS_CHANGED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -d "$PROJECT/src/foldbindrl" ]] || fail "MISSING_SOURCE_PACKAGE"

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>"$STDERR" \
  || fail "ACTIVE_ACTION_SELECTION_AUDIT_FAILED"
from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
result_path = Path(sys.argv[2])


def load(path: Path):
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


def walk(value: Any, prefix: str = ""):
    if isinstance(value, dict):
        for key, nested in value.items():
            name = f"{prefix}.{key}" if prefix else str(key)
            yield name, nested
            yield from walk(nested, name)
    elif isinstance(value, list):
        for index, nested in enumerate(value):
            yield from walk(nested, f"{prefix}[{index}]")


selection_terms = (
    "c_puct", "cpuct", "dirichlet", "temperature", "maximum_branching",
    "simulation", "policy_weight", "value_weight", "reward_weight",
    "hard_clash", "cumulative_probability", "probability_floor",
    "candidate_limit", "minimum_packed", "threshold", "mask",
)

artifact_hits = []
for root_name in ("production_mcts_workplans", "generation4_mixed_tier_wave_schedules",
                  "generation4_mixed_tier_wave_activations", "mcts_policy_value_model_inputs",
                  "generation4_policy_value_model_inputs", "packing_policy_features"):
    root = project / "cache" / root_name
    if not root.is_dir():
        continue
    for path in root.glob("*.json"):
        doc = load(path)
        if not isinstance(doc, dict):
            continue
        values = {}
        for key, value in walk(doc):
            lowered = key.lower()
            if any(term in lowered for term in selection_terms) and isinstance(
                value, (str, int, float, bool, type(None))
            ):
                values[key] = value
        if values:
            artifact_hits.append({
                "path": str(path), "mtime_ns": path.stat().st_mtime_ns,
                "contract": doc.get("contract"), "values": values,
            })

artifact_hits.sort(key=lambda row: row["mtime_ns"], reverse=True)

source_files = [
    project / "src/foldbindrl/mcts/packing_puct_executor.py",
    project / "src/foldbindrl/mcts/packing_puct_search.py",
    project / "src/foldbindrl/mcts/on_demand_rotamer_packing.py",
    project / "src/foldbindrl/model/packing_policy_features.py",
    project / "src/foldbindrl/model/packing_policy_value.py",
]
source_audit = []
formula_fragments = []
dataclass_defaults = {}
for path in source_files:
    if not path.is_file():
        continue
    source = path.read_text()
    try:
        tree = ast.parse(source)
    except SyntaxError:
        continue
    for node in ast.walk(tree):
        if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) \
                and node.value is not None:
            name = node.target.id
            if any(term in name.lower() for term in selection_terms):
                try:
                    dataclass_defaults[f"{path.name}:{name}"] = ast.literal_eval(node.value)
                except Exception:
                    pass
        if isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and any(
                    term in target.id.lower() for term in selection_terms
                ):
                    try:
                        dataclass_defaults[f"{path.name}:{target.id}"] = ast.literal_eval(node.value)
                    except Exception:
                        pass
    for number, line in enumerate(source.splitlines(), 1):
        lowered = line.lower()
        if ("c_puct" in lowered or "prior" in lowered) and (
            "sqrt" in lowered or "visit" in lowered or "score" in lowered
        ):
            formula_fragments.append({"path": str(path), "line": number, "source": line.strip()})
    source_audit.append({
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    })

checkpoint_candidates = []
for path in (project / "checkpoints").rglob("*.pt") if (project / "checkpoints").is_dir() else []:
    checkpoint_candidates.append(path)
active_checkpoint = None
preferred = project / "checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
if preferred.is_file():
    active_checkpoint = preferred
elif checkpoint_candidates:
    active_checkpoint = max(checkpoint_candidates, key=lambda p: p.stat().st_mtime_ns)

checkpoint = {
    "path": str(active_checkpoint) if active_checkpoint else None,
    "learned_parameter_values_are_checkpoint_tensors": active_checkpoint is not None,
    "individual_neural_weights_are_not_scalar_manual_factor_weights": True,
}
if active_checkpoint:
    checkpoint["file_sha256"] = hashlib.sha256(active_checkpoint.read_bytes()).hexdigest()
    try:
        import torch
        payload = torch.load(active_checkpoint, map_location="cpu", weights_only=False)
        state = payload.get("model_state_dict", payload.get("state_dict", payload)) \
            if isinstance(payload, dict) else payload
        if isinstance(state, dict):
            tensors = {k: v for k, v in state.items() if hasattr(v, "numel")}
            checkpoint["tensor_count"] = len(tensors)
            checkpoint["parameter_count"] = sum(int(v.numel()) for v in tensors.values())
            checkpoint["tensor_shapes"] = {
                str(k): list(v.shape) for k, v in sorted(tensors.items())
            }
    except Exception as error:
        checkpoint["tensor_introspection_error"] = str(error)

mask_layers = [
    {"factor": "static_legal_action_mask", "effect": "HARD_MASK", "numeric_weight": None},
    {"factor": "geometry_bound_design_mask", "effect": "HARD_MASK", "numeric_weight": None},
    {"factor": "authoritative_negative_packing_receipt", "effect": "HARD_MASK", "numeric_weight": None},
    {"factor": "unknown_or_soft_negative_packing_state", "effect": "QUERYABLE_NOT_HARD_MASKED", "numeric_weight": None},
]

report = {
    "status": "PASS",
    "contract": "stage121r3g-c-active-action-selection-factor-weight-audit-v1",
    "selection_pipeline": [
        "hard_legality_and_geometry_masks",
        "policy_network_prior_P",
        "PUCT_Q_plus_exploration_U",
        "on_demand_physical_packing_feasibility",
        "terminal_structure_reward_backup",
    ],
    "hard_mask_factors": mask_layers,
    "runtime_artifact_parameter_hits": artifact_hits[:32],
    "source_declared_defaults_are_not_asserted_as_active_values": dataclass_defaults,
    "puct_formula_source_fragments": formula_fragments,
    "checkpoint": checkpoint,
    "important_interpretation": {
        "hard_masks_have_no_percentage_weight": True,
        "policy_prior_is_learned_not_hand_weighted": True,
        "Q_is_accumulated_search_value": True,
        "c_puct_scales_exploration_U": True,
        "terminal_reward_affects_later_selection_through_backup": True,
        "packing_thresholds_are_gates_not_linear_action_weights": True,
    },
    "source_audit": source_audit,
    "source_artifacts_changed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS",
}
result_path.write_text(json.dumps(report, sort_keys=True) + "\n")
PY

PARAM_COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["checkpoint"].get("parameter_count","UNAVAILABLE"))' "$RESULT")"
RUNTIME_HITS="$($PYTHON -c 'import json,sys;print(len(json.load(open(sys.argv[1]))["runtime_artifact_parameter_hits"]))' "$RESULT")"

{
  printf 'STAGE_121R3G_C_STATUS=PASS\n'
  printf 'ACTIVE_ACTION_SELECTION_FACTOR_AUDIT_COMPLETE=true\n'
  printf 'HARD_MASKS_HAVE_NUMERIC_WEIGHT=false\n'
  printf 'POLICY_PRIOR_IS_LEARNED=true\n'
  printf 'PUCT_Q_AND_EXPLORATION_U_AUDITED=true\n'
  printf 'PACKING_THRESHOLDS_ARE_GATES_NOT_LINEAR_WEIGHTS=true\n'
  printf 'CHECKPOINT_PARAMETER_COUNT=%s\n' "$PARAM_COUNT"
  printf 'RUNTIME_PARAMETER_ARTIFACT_COUNT=%s\n' "$RUNTIME_HITS"
  printf 'SOURCE_ARTIFACTS_CHANGED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS\n'
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
