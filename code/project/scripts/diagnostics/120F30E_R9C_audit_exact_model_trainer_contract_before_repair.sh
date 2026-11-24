#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9C
#
# READ-ONLY exact contract audit before any source repair.
#
# Purpose:
#   Determine the minimal, evidence-backed repair boundary for the dead
#   packing-action policy branch and future-only dynamic packing feasibility
#   supervision.
#
# This stage audits:
#   1) exact packing_action encoder/head construction and forward semantics;
#   2) exact value-warm-start zero/freeze behavior;
#   3) exact joint-training trainability boundary;
#   4) exact Stage17 optimizer/loss/target construction;
#   5) exact replay schema/adapter and policy action-mask authority;
#   6) whether an auxiliary feasibility target/head can be added without
#      mutating historical replay and while preserving strict Gen3 load.
#
# Safety:
#   - NO src/foldbindrl/** modification
#   - NO checkpoint/replay/registry modification
#   - NO GPU
#   - NO provider / MCTS / terminal evaluation / backup
#   - NO training
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F30E_R9C_audit_exact_model_trainer_contract_before_repair.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r9a="$log_root/120F30E_R9A_packing_action_gradient_optimizer_path.json"
    local r9b="$log_root/120F30E_R9B_zero_init_gradient_reachability.json"
    local r8="$log_root/120F30E_R8_gen3_training_supervision_for_packing_feasibility.json"

    local report="$log_root/120F30E_R9C_exact_model_trainer_contract_before_repair.json"
    local details="$log_root/120F30E_R9C_exact_model_trainer_contract_before_repair.txt"
    local log="$log_root/120F30E_R9C_exact_model_trainer_contract_before_repair.log"

    mkdir -p "$log_root"
    : > "$log"
    rm -f "$report" "$details"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R9C_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    CUDA_VISIBLE_DEVICES="" \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - "$project" "$r9a" "$r9b" "$r8" "$report" "$details" \
      >>"$log" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import re
import sys
from pathlib import Path
from typing import Any

import torch

project = Path(sys.argv[1]).resolve()
r9a_path = Path(sys.argv[2]).resolve()
r9b_path = Path(sys.argv[3]).resolve()
r8_path = Path(sys.argv[4]).resolve()
report_path = Path(sys.argv[5]).resolve()
details_path = Path(sys.argv[6]).resolve()

for label, path in (("R9A", r9a_path), ("R9B", r9b_path), ("R8", r8_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_REPORT_MISSING:{path}")

r9a = json.loads(r9a_path.read_text(encoding="utf-8"))
r9b = json.loads(r9b_path.read_text(encoding="utf-8"))
r8 = json.loads(r8_path.read_text(encoding="utf-8"))

if r9a.get("status") != "PASS":
    raise SystemExit("R9A_NOT_PASS")
if r9b.get("status") != "PASS":
    raise SystemExit("R9B_NOT_PASS")
if r8.get("status") != "PASS":
    raise SystemExit("R8_NOT_PASS")

expected_r9b = (
    "PACKING_ACTION_POLICY_PATH_IS_ZERO_WEIGHT_SERIAL_BRANCH_WITH_NO_"
    "EXPLICIT_FEASIBILITY_SUPERVISION_REQUIRING_INITIALIZATION_AND_"
    "SUPERVISION_REPAIR"
)
if r9b.get("classification") != expected_r9b:
    raise SystemExit("R9B_CLASSIFICATION_DIFFERS")

gen2_sha = str(r9a["gen2_parent_checkpoint_sha256"])
gen3_sha = str(r9a["gen3_checkpoint_sha256"])
gen2_path = project / "checkpoints/mcts_policy_value" / f"{gen2_sha}.pt"
gen3_path = project / "checkpoints/mcts_policy_value" / f"{gen3_sha}.pt"

for label, path, expected in (
    ("GEN2", gen2_path, gen2_sha),
    ("GEN3", gen3_path, gen3_sha),
):
    if not path.is_file():
        raise SystemExit(f"{label}_CHECKPOINT_MISSING")
    if hashlib.sha256(path.read_bytes()).hexdigest() != expected:
        raise SystemExit(f"{label}_CHECKPOINT_SHA_DIFFERS")

# ---------------------------------------------------------------------
# Required exact source surface.
# ---------------------------------------------------------------------
sources = {
    "model": project / "src/foldbindrl/model/packing_aware_policy_value.py",
    "value_warm_start": project / "src/foldbindrl/training/value_warm_start.py",
    "joint_training": project / "src/foldbindrl/training/mcts_joint_training.py",
    "replay": project / "src/foldbindrl/training/mcts_rl_replay.py",
    "cumulative_replay": project / "src/foldbindrl/training/cumulative_replay.py",
    "mask_authority": project / "src/foldbindrl/training/policy_action_mask_authority.py",
    "trainer": project / "scripts/run/train_mcts_policy_value_gpu3.py",
    "trainer_retry": project / "scripts/run/train_mcts_policy_value_gpu3_retry.py",
    "replay_builder": project / "scripts/data/cache_mcts_rl_replay_dataset.py",
    "cumulative_builder": project / "scripts/data/cache_cumulative_mcts_rl_replay_dataset.py",
}
for label, path in sources.items():
    if not path.is_file():
        raise SystemExit(f"REQUIRED_SOURCE_MISSING:{label}:{path}")

def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")

def function_records(path: Path):
    text = read(path)
    tree = ast.parse(text)
    rows = []
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            src = ast.get_source_segment(text, node) or ""
            rows.append({
                "kind": type(node).__name__,
                "name": node.name,
                "lineno": node.lineno,
                "end_lineno": getattr(node, "end_lineno", None),
                "source": src,
            })
    return rows

def pick(rows, names):
    return [row for row in rows if row["name"] in set(names)]

parsed = {label: function_records(path) for label, path in sources.items()}

model_defs = pick(parsed["model"], (
    "PackingPolicyValueInput",
    "PackingAwarePolicyValueNetwork",
    "__init__",
    "forward",
    "collate_packing_policy_value_inputs",
    "load_real_packing_policy_value_samples",
))
warm_defs = pick(parsed["value_warm_start"], (
    "zero_and_freeze_policy_residuals",
    "policy_residuals_are_exactly_zero",
))
joint_defs = pick(parsed["joint_training"], (
    "freeze_geometry_trunk_and_enable_heads",
))
replay_defs = pick(parsed["replay"], (
    "build_mcts_rl_replay_dataset",
    "validate",
))
mask_defs = pick(parsed["mask_authority"], (
    "search_policy_action_mask_semantics",
    "replay_dataset_policy_action_mask_semantics",
    "replay_record_policy_action_mask_semantics",
    "effective_policy_action_mask",
    "adapt_sample_for_policy_action_mask_semantics",
))
trainer_defs = pick(parsed["trainer"], (
    "_targets",
    "_evaluate",
    "main",
))

# ---------------------------------------------------------------------
# Exact model semantics.
# ---------------------------------------------------------------------
model_text = read(sources["model"])
model_lower = model_text.lower()

def contains_any(text, terms):
    low = text.lower()
    return any(term.lower() in low for term in terms)

forward_sources = [r["source"] for r in model_defs if r["name"] == "forward"]
if not forward_sources:
    raise SystemExit("MODEL_FORWARD_NOT_FOUND")
forward = max(forward_sources, key=len)

init_sources = [r["source"] for r in model_defs if r["name"] == "__init__"]
if not init_sources:
    raise SystemExit("MODEL_INIT_NOT_FOUND")
model_init = max(init_sources, key=len)

model_contract = {
    "packing_action_encoder_declared":
        "packing_action_encoder" in model_init,
    "packing_action_head_declared":
        "packing_action_head" in model_init,
    "packing_state_encoder_declared":
        "packing_state_encoder" in model_init,
    "packing_value_head_declared":
        "packing_value_head" in model_init,
    "forward_uses_packing_action_encoder":
        "packing_action_encoder" in forward,
    "forward_uses_packing_action_head":
        "packing_action_head" in forward,
    "forward_uses_packing_features_current":
        "packing_features_current" in forward,
    "forward_uses_proposal_action_mask":
        "proposal_action_mask" in forward,
    "forward_uses_packing_action_mask":
        "packing_action_mask" in forward,
    "forward_additive_policy_residual":
        contains_any(forward, (
            "+ packing",
            "policy_logits = policy_logits +",
            "policy_logits +=",
            "packing_policy_delta",
            "packing_action_delta",
        )),
    "forward_additive_value_residual":
        contains_any(forward, (
            "value = value +",
            "value +=",
            "packing_value",
        )),
}

# ---------------------------------------------------------------------
# Warm-start zero/freeze semantics.
# ---------------------------------------------------------------------
warm_source = "\n\n".join(r["source"] for r in warm_defs)
warm_contract = {
    "zero_helper_exists": "zero_and_freeze_policy_residuals" in warm_source,
    "packing_action_zeroing_mentioned":
        "packing_action" in warm_source and contains_any(
            warm_source, (".zero_(", "zeros_", "zero_", "fill_(0")
        ),
    "packing_action_requires_grad_false_mentioned":
        "packing_action" in warm_source and "requires_grad" in warm_source,
    "packing_value_mentioned":
        "packing_value" in warm_source,
    "policy_residual_zero_verifier_exists":
        "policy_residuals_are_exactly_zero" in warm_source,
}

# ---------------------------------------------------------------------
# Joint-training boundary semantics.
# ---------------------------------------------------------------------
joint_source = "\n\n".join(r["source"] for r in joint_defs)
joint_contract = {
    "freeze_helper_exists":
        "freeze_geometry_trunk_and_enable_heads" in joint_source,
    "packing_action_mentioned":
        "packing_action" in joint_source,
    "packing_state_mentioned":
        "packing_state" in joint_source,
    "packing_value_mentioned":
        "packing_value" in joint_source,
    "requires_grad_manipulated":
        "requires_grad" in joint_source,
}

# ---------------------------------------------------------------------
# Trainer optimizer/target/loss semantics.
# ---------------------------------------------------------------------
trainer_text = read(sources["trainer"])
trainer_lower = trainer_text.lower()
trainer_contract = {
    "policy_target_used": "policy_target" in trainer_lower,
    "value_target_used": "value_target" in trainer_lower,
    "sample_weight_used": "sample_weight" in trainer_lower,
    "optimizer_constructed":
        "optimizer" in trainer_lower and contains_any(
            trainer_lower, ("adam(", "adamw(", "torch.optim")
        ),
    "optimizer_filters_requires_grad":
        "requires_grad" in trainer_lower,
    "backward_called":
        ".backward(" in trainer_lower,
    "optimizer_step_called":
        "optimizer.step(" in trainer_lower,
    "explicit_feasibility_target_used":
        contains_any(trainer_lower, (
            "feasibility_target",
            "packing_feasibility_target",
            "provider_feasible",
            "on_demand_feasible",
        )),
    "explicit_feasibility_loss_used":
        contains_any(trainer_lower, (
            "feasibility_loss",
            "binary_cross_entropy",
            "bce_with_logits",
        )),
}

# ---------------------------------------------------------------------
# Replay schema and future-only compatibility.
# ---------------------------------------------------------------------
replay_text = read(sources["replay"])
cumulative_text = read(sources["cumulative_replay"])
mask_text = read(sources["mask_authority"])

replay_contract = {
    "policy_target_persisted":
        "policy_target" in replay_text,
    "value_target_persisted":
        "value_target" in replay_text,
    "packing_feature_fingerprint_persisted":
        "packing_feature_fingerprint" in replay_text,
    "provider_evidence_persisted":
        "provider_evidence" in replay_text,
    "explicit_feasibility_label_persisted":
        contains_any(replay_text, (
            "provider_feasible",
            "packing_feasible",
            "feasibility_target",
            "on_demand_feasible",
        )),
    "cumulative_replay_copies_source_records":
        contains_any(cumulative_text, (
            "source_replay_records",
            "source_observation",
            "record",
        )),
    "record_level_policy_mask_semantics_supported":
        "replay_record_policy_action_mask_semantics" in mask_text,
    "proposal_action_mask_supported":
        "proposal_action_mask" in mask_text,
    "packing_features_current_supported":
        "packing_features_current" in mask_text,
}

actual_stage17_replay = Path(r9a["actual_stage17_replay_path"]).resolve()
if not actual_stage17_replay.is_file():
    raise SystemExit("ACTUAL_STAGE17_REPLAY_MISSING")
actual_doc = json.loads(actual_stage17_replay.read_text(encoding="utf-8"))

def locate_records(doc: Any):
    if isinstance(doc, list):
        return doc
    if isinstance(doc, dict):
        for key in ("records", "samples", "replay", "items"):
            if isinstance(doc.get(key), list):
                return doc[key]
    return []

historical_records = locate_records(actual_doc)
if len(historical_records) != 100:
    raise SystemExit(f"ACTUAL_STAGE17_RECORD_COUNT_DIFFERS:{len(historical_records)}")

historical_field_union = sorted({
    key for row in historical_records if isinstance(row, dict) for key in row
})
historical_contains_feasibility = any(
    key.lower() in {
        "provider_evidence",
        "provider_feasible",
        "packing_feasible",
        "feasibility_target",
        "on_demand_feasible",
    }
    for key in historical_field_union
)

# ---------------------------------------------------------------------
# Strict checkpoint schema compatibility boundary.
# New trainable PARAMETERS would break strict Gen3 load unless migration/optional
# load is designed. Reusing existing packing_action_head for an auxiliary loss
# avoids changing state_dict schema.
# ---------------------------------------------------------------------
def load_sd(path: Path):
    obj = torch.load(path, map_location="cpu")
    if isinstance(obj, dict):
        for key in ("model_state_dict", "state_dict", "model"):
            if isinstance(obj.get(key), dict):
                return obj[key]
        tensors = {k:v for k,v in obj.items() if torch.is_tensor(v)}
        if tensors:
            return tensors
    raise RuntimeError("STATE_DICT_NOT_FOUND")

sd3 = load_sd(gen3_path)
existing_action_parameter_names = sorted(
    name for name in sd3 if "packing_action" in name.lower()
)

schema_contract = {
    "gen3_has_existing_packing_action_parameters":
        bool(existing_action_parameter_names),
    "existing_packing_action_parameter_names":
        existing_action_parameter_names,
    "adding_new_parameterized_feasibility_head_would_change_state_dict_schema":
        True,
    "reusing_existing_packing_action_head_can_preserve_parameter_schema":
        True,
}

# ---------------------------------------------------------------------
# Minimal repair decision.
# ---------------------------------------------------------------------
preconditions = {
    "r9b_serial_zero_action_path":
        bool(r9b.get("serial_zero_action_path")),
    "no_explicit_feasibility_supervision":
        int(r8["explicit_dynamic_feasibility_loss_function_count"]) == 0
        and int(r8["replay_supervision_counts"]["explicit_feasibility_label_record_count"]) == 0,
    "existing_action_head_available":
        schema_contract["gen3_has_existing_packing_action_parameters"],
    "historical_replay_has_no_feasibility_fields":
        not historical_contains_feasibility,
    "record_level_action_domain_adapter_exists":
        replay_contract["record_level_policy_mask_semantics_supported"],
}

if not all(preconditions.values()):
    classification = "MINIMAL_REPAIR_PRECONDITIONS_NOT_ALL_PROVEN"
    next_stage = "STOP_AND_REVIEW_R9C_DETAILS"
else:
    classification = (
        "MINIMAL_REPAIR_BOUNDARY_CONFIRMED_REUSE_EXISTING_PACKING_ACTION_"
        "RESIDUAL_ADD_FUTURE_ONLY_FEASIBILITY_TARGET_AND_AUXILIARY_LOSS"
    )
    next_stage = (
        "120F30E_R9D_INSTALL_FUTURE_ONLY_PACKING_FEASIBILITY_"
        "SUPERVISION_AND_SAFE_ACTION_BRANCH_BOOTSTRAP"
    )

recommended_files = [
    {
        "path": "src/foldbindrl/model/packing_aware_policy_value.py",
        "role": (
            "Preserve existing parameter schema; expose/reuse existing packing_action "
            "residual logits for auxiliary feasibility supervision and make safe "
            "non-dead bootstrap behavior explicit without changing proposal-domain semantics."
        ),
        "source_modification_required": True,
    },
    {
        "path": "src/foldbindrl/training/mcts_rl_replay.py",
        "role": (
            "Define future-only optional feasibility target/evidence fields and validation; "
            "historical replay remains readable and byte-unchanged."
        ),
        "source_modification_required": True,
    },
    {
        "path": "src/foldbindrl/training/cumulative_replay.py",
        "role": (
            "Preserve optional future feasibility provenance through cumulative replay "
            "without backfilling or mutating historical records."
        ),
        "source_modification_required": True,
    },
    {
        "path": "scripts/run/train_mcts_policy_value_gpu3.py",
        "role": (
            "Consume optional future-only feasibility targets with an explicit auxiliary "
            "loss; policy/value losses and promotion thresholds remain unchanged."
        ),
        "source_modification_required": True,
    },
]
# The exact need to modify policy_action_mask_authority is only if the future
# target view requires an explicit helper. Current audit says domain adapter exists.
recommended_optional_files = [
    {
        "path": "src/foldbindrl/training/policy_action_mask_authority.py",
        "role": (
            "Only modify if R9D needs a provenance-bound feasibility-supervision action "
            "view. Do not alter packing_action_mask evidence semantics or proposal domain."
        ),
        "source_modification_required": False,
    }
]

# Frozen invariants.
frozen = {
    "gen2": (gen2_path, gen2_sha),
    "gen3": (gen3_path, gen3_sha),
    "wave2": (
        project / "cache/interleaved_mcts_wave_runs"
        / "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
        "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99",
    ),
    "ledger": (
        project / "cache/interleaved_terminal_candidate_ledgers"
        / "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
        "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d",
    ),
}
for label, (path, expected) in frozen.items():
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    if observed != expected:
        raise SystemExit(f"FROZEN_AUTHORITY_CHANGED:{label}")

source_status = {
    label: {
        "path": str(path),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }
    for label, path in sources.items()
}

report = {
    "stage": "120F30E_R9C",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "gen2_parent_checkpoint_sha256": gen2_sha,
    "gen3_checkpoint_sha256": gen3_sha,
    "model_contract": model_contract,
    "warm_start_contract": warm_contract,
    "joint_training_contract": joint_contract,
    "trainer_contract": trainer_contract,
    "replay_contract": replay_contract,
    "schema_contract": schema_contract,
    "minimal_repair_preconditions": preconditions,
    "historical_stage17_replay_path": str(actual_stage17_replay),
    "historical_stage17_record_count": len(historical_records),
    "historical_stage17_field_union": historical_field_union,
    "historical_stage17_contains_feasibility_fields":
        historical_contains_feasibility,
    "recommended_required_files": recommended_files,
    "recommended_optional_files": recommended_optional_files,
    "source_status": source_status,
    "production_code_modified": False,
    "checkpoint_modified": False,
    "replay_modified": False,
    "gpu_used": False,
    "provider_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R9C EXACT MODEL/TRAINER CONTRACT BEFORE REPAIR",
    "=" * 118,
    f"CLASSIFICATION={classification}",
    f"GEN2={gen2_sha}",
    f"GEN3={gen3_sha}",
    "",
    "MINIMAL REPAIR PRECONDITIONS",
    "-" * 118,
    json.dumps(preconditions, sort_keys=True, indent=2),
    "",
    "MODEL CONTRACT",
    "-" * 118,
    json.dumps(model_contract, sort_keys=True, indent=2),
    "",
    "VALUE WARM-START CONTRACT",
    "-" * 118,
    json.dumps(warm_contract, sort_keys=True, indent=2),
    "",
    "JOINT TRAINING CONTRACT",
    "-" * 118,
    json.dumps(joint_contract, sort_keys=True, indent=2),
    "",
    "TRAINER CONTRACT",
    "-" * 118,
    json.dumps(trainer_contract, sort_keys=True, indent=2),
    "",
    "REPLAY CONTRACT",
    "-" * 118,
    json.dumps(replay_contract, sort_keys=True, indent=2),
    "",
    "STATE_DICT SCHEMA CONTRACT",
    "-" * 118,
    json.dumps(schema_contract, sort_keys=True, indent=2),
    "",
    "RECOMMENDED REQUIRED FILES",
    "-" * 118,
    json.dumps(recommended_files, ensure_ascii=False, indent=2),
    "",
    "EXACT FORWARD SOURCE",
    "-" * 118,
    forward,
    "",
    "EXACT VALUE-WARM-START FUNCTIONS",
    "-" * 118,
]
for row in warm_defs:
    lines.append(row["source"])
    lines.append("")
lines += [
    "EXACT JOINT-TRAINING FUNCTION",
    "-" * 118,
]
for row in joint_defs:
    lines.append(row["source"])
    lines.append("")
lines += [
    "EXACT TRAINER TARGET/EVALUATION FUNCTIONS",
    "-" * 118,
]
for row in trainer_defs:
    lines.append(row["source"])
    lines.append("")
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("R9B_SERIAL_ZERO_ACTION_PATH=" + str(preconditions["r9b_serial_zero_action_path"]).lower())
print("NO_EXPLICIT_FEASIBILITY_SUPERVISION=" + str(preconditions["no_explicit_feasibility_supervision"]).lower())
print("EXISTING_PACKING_ACTION_HEAD_AVAILABLE=" + str(preconditions["existing_action_head_available"]).lower())
print("HISTORICAL_REPLAY_HAS_NO_FEASIBILITY_FIELDS=" + str(preconditions["historical_replay_has_no_feasibility_fields"]).lower())
print("RECORD_LEVEL_ACTION_DOMAIN_ADAPTER_EXISTS=" + str(preconditions["record_level_action_domain_adapter_exists"]).lower())
print("ADDING_NEW_PARAMETERIZED_HEAD_WOULD_CHANGE_SCHEMA=" + str(schema_contract["adding_new_parameterized_feasibility_head_would_change_state_dict_schema"]).lower())
print("REUSING_EXISTING_ACTION_HEAD_CAN_PRESERVE_SCHEMA=" + str(schema_contract["reusing_existing_packing_action_head_can_preserve_parameter_schema"]).lower())
print("REQUIRED_SOURCE_MODIFICATION_COUNT=" + str(len(recommended_files)))
PY

    if [ "$rc" -ne 0 ]; then
        echo 'STAGE_120F30E_R9C_STATUS=FAIL'
        echo "AUDIT_RC=$rc"
        echo 'AUDIT_MODE=READ_ONLY'
        echo 'PRODUCTION_CODE_MODIFIED=false'
        echo 'GPU_USED=false'
        echo 'TRAINING_STARTED=false'
        echo "REPORT=$report"
        echo "DETAILS=$details"
        echo "LOG=$log"
        return 120
    fi

    getf() {
        "$python_bin" - "$report" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d[sys.argv[2]])
PY
    }

    echo 'STAGE_120F30E_R9C_STATUS=PASS'
    echo 'AUDIT_MODE=READ_ONLY'
    echo "CLASSIFICATION=$(getf classification)"
    echo "HISTORICAL_STAGE17_RECORD_COUNT=$(getf historical_stage17_record_count)"
    echo "HISTORICAL_STAGE17_CONTAINS_FEASIBILITY_FIELDS=$(getf historical_stage17_contains_feasibility_fields)"
    echo 'GEN2_PARENT_CHECKPOINT_UNCHANGED=true'
    echo 'GEN3_CHECKPOINT_UNCHANGED=true'
    echo 'OLD_WAVE2_UNCHANGED=true'
    echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
    echo 'PRODUCTION_CODE_MODIFIED=false'
    echo 'CHECKPOINT_MODIFIED=false'
    echo 'REPLAY_MODIFIED=false'
    echo 'GPU_USED=false'
    echo 'PROVIDER_CALLED=false'
    echo 'MCTS_USED=false'
    echo 'TERMINAL_EVALUATION_STARTED=false'
    echo 'NATIVE_BACKUP_STARTED=false'
    echo 'TRAINING_STARTED=false'
    echo "REPORT=$report"
    echo "DETAILS=$details"
    echo "LOG=$log"
    echo "NEXT=$(getf next_stage)"
}

main "$@"
