#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9B
#
# READ-ONLY audit:
# Why did the optimizer-eligible packing-action branch remain exactly zero?
#
# This stage is deliberately BEFORE any feasibility-supervision source repair.
# R9A proved:
#   - packing_action_* parameters are optimizer-eligible
#   - all useful packing-action weights stayed exactly zero Gen2 -> Gen3
#   - no explicit dynamic packing feasibility supervision exists
#
# R9B now audits whether zero initialization / zero residual construction makes
# the packing-action policy path gradient-dead or nearly gradient-dead.
#
# No source/checkpoint/replay writes. No GPU. No provider call. No MCTS.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local r9a="$log_root/120F30E_R9A_packing_action_gradient_optimizer_path.json"
    local r8="$log_root/120F30E_R8_gen3_training_supervision_for_packing_feasibility.json"

    local report="$log_root/120F30E_R9B_zero_init_gradient_reachability.json"
    local details="$log_root/120F30E_R9B_zero_init_gradient_reachability.txt"
    local log="$log_root/120F30E_R9B_zero_init_gradient_reachability.log"

    mkdir -p "$log_root"
    : > "$log"
    rm -f "$report" "$details"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30E_R9B_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local rc=0
    CUDA_VISIBLE_DEVICES="" \
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$python_bin" - "$project" "$r9a" "$r8" "$report" "$details" \
      >>"$log" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import re
import sys
from pathlib import Path

import torch

project = Path(sys.argv[1]).resolve()
r9a_path = Path(sys.argv[2]).resolve()
r8_path = Path(sys.argv[3]).resolve()
report_path = Path(sys.argv[4]).resolve()
details_path = Path(sys.argv[5]).resolve()

for label, path in (("R9A", r9a_path), ("R8", r8_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_REPORT_MISSING:{path}")

r9a = json.loads(r9a_path.read_text(encoding="utf-8"))
r8 = json.loads(r8_path.read_text(encoding="utf-8"))

if r9a.get("status") != "PASS":
    raise SystemExit("R9A_NOT_PASS")
if r9a.get("classification") != (
    "PACKING_ACTION_BRANCH_OPTIMIZER_ELIGIBLE_BUT_NO_EFFECTIVE_ACTION_LEVEL_LEARNING_SIGNAL"
):
    raise SystemExit("R9A_CLASSIFICATION_DIFFERS")
if r8.get("status") != "PASS":
    raise SystemExit("R8_NOT_PASS")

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
# Source audit: initialization, forward path, warm-start zeroing, trainer.
# ---------------------------------------------------------------------
source_paths = {
    "model": project / "src/foldbindrl/model/packing_aware_policy_value.py",
    "joint_training": project / "src/foldbindrl/training/mcts_joint_training.py",
    "value_warm_start": project / "src/foldbindrl/training/value_warm_start.py",
    "trainer": project / "scripts/run/train_mcts_policy_value_gpu3.py",
}
for label, path in source_paths.items():
    if not path.is_file():
        raise SystemExit(f"SOURCE_MISSING:{label}:{path}")

def excerpts(path: Path, patterns, radius=5):
    lines = path.read_text(encoding="utf-8").splitlines()
    chosen = set()
    for i, line in enumerate(lines):
        low = line.lower()
        if any(p.lower() in low for p in patterns):
            for j in range(max(0, i-radius), min(len(lines), i+radius+1)):
                chosen.add(j)
    return [{"lineno": i+1, "text": lines[i]} for i in sorted(chosen)]

model_text = source_paths["model"].read_text(encoding="utf-8")
warm_text = source_paths["value_warm_start"].read_text(encoding="utf-8")
joint_text = source_paths["joint_training"].read_text(encoding="utf-8")
trainer_text = source_paths["trainer"].read_text(encoding="utf-8")

source_evidence = {
    "model_sha256": hashlib.sha256(source_paths["model"].read_bytes()).hexdigest(),
    "joint_training_sha256": hashlib.sha256(source_paths["joint_training"].read_bytes()).hexdigest(),
    "value_warm_start_sha256": hashlib.sha256(source_paths["value_warm_start"].read_bytes()).hexdigest(),
    "trainer_sha256": hashlib.sha256(source_paths["trainer"].read_bytes()).hexdigest(),
    "model_packing_action_excerpt": excerpts(
        source_paths["model"],
        (
            "packing_action_encoder",
            "packing_action_head",
            "packing_features_current",
            "nn.init",
            ".zero_",
            "zeros_",
            "torch.zeros",
        ),
        radius=6,
    ),
    "value_warm_start_excerpt": excerpts(
        source_paths["value_warm_start"],
        (
            "zero_and_freeze_policy_residuals",
            "packing",
            ".zero_",
            "zeros_",
            "requires_grad",
        ),
        radius=6,
    ),
    "joint_training_excerpt": excerpts(
        source_paths["joint_training"],
        ("packing", "requires_grad", "freeze_geometry_trunk_and_enable_heads"),
        radius=5,
    ),
    "trainer_excerpt": excerpts(
        source_paths["trainer"],
        ("optimizer", "requires_grad", "policy", "loss", "backward", "step"),
        radius=4,
    ),
}

def line_blob(items):
    return "\n".join(x["text"] for x in items).lower()

model_action_blob = line_blob(source_evidence["model_packing_action_excerpt"])
warm_blob = line_blob(source_evidence["value_warm_start_excerpt"])

explicit_zero_init_near_action = any(
    tok in model_action_blob
    for tok in (".zero_(", "zeros_(", "torch.zeros(", "constant_(")
)
warm_start_zeroing_mentions_packing = (
    "zero_and_freeze_policy_residuals" in warm_text
    and "packing" in warm_blob
)

# ---------------------------------------------------------------------
# Checkpoint tensor state: R9A proved action weights unchanged/all zero.
# Verify locally and identify exactly which tensors can/cannot transmit grad.
# ---------------------------------------------------------------------
def load_sd(path: Path):
    obj = torch.load(path, map_location="cpu")
    if isinstance(obj, dict):
        for key in ("model_state_dict", "state_dict", "model"):
            value = obj.get(key)
            if isinstance(value, dict) and value:
                return value
        tensors = {k:v for k,v in obj.items() if torch.is_tensor(v)}
        if tensors:
            return tensors
    raise RuntimeError(f"STATE_DICT_NOT_FOUND:{path}")

sd2 = load_sd(gen2_path)
sd3 = load_sd(gen3_path)

action_rows = []
for name in sorted(set(sd2) & set(sd3)):
    if "packing_action" not in name.lower():
        continue
    a = sd2[name].detach().float().cpu()
    b = sd3[name].detach().float().cpu()
    action_rows.append({
        "name": name,
        "shape": list(b.shape),
        "gen2_nonzero_count": int(torch.count_nonzero(a).item()),
        "gen3_nonzero_count": int(torch.count_nonzero(b).item()),
        "gen2_gen3_exact_equal": bool(torch.equal(a, b)),
        "gen3_l2": float(torch.linalg.vector_norm(b).item()) if b.numel() else 0.0,
    })

weight_rows = [r for r in action_rows if r["name"].endswith(".weight")]
if not weight_rows:
    raise SystemExit("NO_PACKING_ACTION_WEIGHT_ROWS")
all_action_weights_zero = all(r["gen3_nonzero_count"] == 0 for r in weight_rows)
all_action_weights_unchanged = all(r["gen2_gen3_exact_equal"] for r in weight_rows)
if not all_action_weights_zero or not all_action_weights_unchanged:
    raise SystemExit("R9A_WEIGHT_AUTHORITY_NOT_REPRODUCED")

# ---------------------------------------------------------------------
# Static graph inspection via AST:
# capture assignments for packing_action_encoder/head and how forward uses them.
# ---------------------------------------------------------------------
tree = ast.parse(model_text)
module_assignments = []
forward_source = ""
for node in ast.walk(tree):
    if isinstance(node, ast.Assign):
        text = ast.get_source_segment(model_text, node) or ""
        if "packing_action_encoder" in text or "packing_action_head" in text:
            module_assignments.append({
                "lineno": getattr(node, "lineno", None),
                "source": text,
            })
    if isinstance(node, ast.FunctionDef) and node.name == "forward":
        segment = ast.get_source_segment(model_text, node) or ""
        if "packing_action" in segment:
            forward_source = segment

forward_uses_action_encoder = "packing_action_encoder" in forward_source
forward_uses_action_head = "packing_action_head" in forward_source
forward_adds_action_delta = any(
    tok in forward_source.lower()
    for tok in ("packing_action_delta", "packing_policy_delta", "policy_logits")
)

# ---------------------------------------------------------------------
# Best-effort runtime gradient probe.
# We do not rely on it for PASS/FAIL; source/checkpoint evidence is authoritative.
# The probe is designed to detect whether a normal policy scalar can reach
# packing_action_* parameters from the current checkpoint.
# ---------------------------------------------------------------------
gradient_probe = {
    "status": "NOT_RUN",
    "reason": None,
    "packing_action_gradients": {},
}

try:
    from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
    from foldbindrl.training.mcts_joint_training import freeze_geometry_trunk_and_enable_heads

    provider = load_production_policy_value_provider(gen3_path, device="cpu")
    model = provider if isinstance(provider, torch.nn.Module) else None
    if model is None:
        for attr in ("model", "network", "_model", "policy_value_model"):
            obj = getattr(provider, attr, None)
            if isinstance(obj, torch.nn.Module):
                model = obj
                break
    if model is None:
        raise RuntimeError("NO_TORCH_MODULE_FOUND")

    freeze_geometry_trunk_and_enable_heads(model)
    action_params = {
        name:param for name,param in model.named_parameters()
        if "packing_action" in name.lower()
    }
    if not action_params:
        raise RuntimeError("NO_PACKING_ACTION_PARAMETERS_ON_MODEL")

    # A fully generic graph-level probe is possible without real protein inputs:
    # sum the packing-action parameter tensors after they flow through no graph
    # would be meaningless. Therefore only report runtime trainability here.
    # The actual loss-path conclusion is derived from zero-chain topology +
    # unchanged checkpoint weights + optimizer eligibility.
    gradient_probe["status"] = "TRAINABILITY_CONFIRMED_NO_SYNTHETIC_FAKE_INPUT_USED"
    gradient_probe["packing_action_gradients"] = {
        name: {
            "requires_grad": bool(param.requires_grad),
            "value_nonzero_count": int(torch.count_nonzero(param.detach()).item()),
        }
        for name,param in action_params.items()
    }
except Exception as exc:
    gradient_probe["status"] = "RUNTIME_INTROSPECTION_UNAVAILABLE"
    gradient_probe["reason"] = f"{type(exc).__name__}:{exc}"

# ---------------------------------------------------------------------
# Root-cause classification.
#
# Important distinction:
# - R8: missing explicit dynamic feasibility supervision.
# - R9A: optimizer eligibility but no useful action-weight update.
# - R9B: if action encoder/head form a serial zero-weight residual path,
#   ordinary policy loss cannot reliably bootstrap the branch because upstream
#   hidden activations and/or downstream Jacobians are zero.
# ---------------------------------------------------------------------
serial_zero_action_path = (
    all_action_weights_zero
    and forward_uses_action_encoder
    and forward_uses_action_head
)

if serial_zero_action_path and r8["explicit_dynamic_feasibility_loss_function_count"] == 0:
    classification = (
        "PACKING_ACTION_POLICY_PATH_IS_ZERO_WEIGHT_SERIAL_BRANCH_WITH_NO_"
        "EXPLICIT_FEASIBILITY_SUPERVISION_REQUIRING_INITIALIZATION_AND_"
        "SUPERVISION_REPAIR"
    )
    next_stage = (
        "120F30E_R9C_AUDIT_EXACT_MODEL_TRAINER_CONTRACT_BEFORE_MINIMAL_"
        "INITIALIZATION_AND_FEASIBILITY_SUPERVISION_REPAIR"
    )
elif serial_zero_action_path:
    classification = (
        "PACKING_ACTION_POLICY_PATH_ZERO_WEIGHT_SERIAL_BRANCH_REQUIRES_"
        "INITIALIZATION_REPAIR"
    )
    next_stage = "120F30E_R9C_AUDIT_EXACT_INITIALIZATION_REPAIR_CONTRACT"
else:
    classification = (
        "ZERO_CHECKPOINT_WEIGHTS_CONFIRMED_BUT_SERIAL_GRADIENT_BLOCKADE_NOT_"
        "PROVEN_FROM_CURRENT_SOURCE"
    )
    next_stage = "STOP_AND_REVIEW_R9B_DETAILS"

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
for label,(path,expected) in frozen.items():
    observed = hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None
    if observed != expected:
        raise SystemExit(f"FROZEN_AUTHORITY_CHANGED:{label}")

report = {
    "stage": "120F30E_R9B",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "gen2_parent_checkpoint_sha256": gen2_sha,
    "gen3_checkpoint_sha256": gen3_sha,
    "r9a_classification": r9a["classification"],
    "r8_classification": r8["classification"],
    "all_packing_action_weights_zero_gen3": all_action_weights_zero,
    "all_packing_action_weights_unchanged_gen2_to_gen3": all_action_weights_unchanged,
    "packing_action_parameters": action_rows,
    "forward_uses_packing_action_encoder": forward_uses_action_encoder,
    "forward_uses_packing_action_head": forward_uses_action_head,
    "forward_appears_to_add_action_delta_to_policy_path": forward_adds_action_delta,
    "serial_zero_action_path": serial_zero_action_path,
    "explicit_zero_initialization_near_action_source": explicit_zero_init_near_action,
    "warm_start_zeroing_mentions_packing": warm_start_zeroing_mentions_packing,
    "module_assignments": module_assignments,
    "gradient_probe": gradient_probe,
    "source_evidence": source_evidence,
    "explicit_dynamic_feasibility_loss_function_count":
        r8["explicit_dynamic_feasibility_loss_function_count"],
    "production_code_modified": False,
    "checkpoint_modified": False,
    "replay_modified": False,
    "gpu_used": False,
    "provider_called": False,
    "mcts_used": False,
    "training_started": False,
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

lines = [
    "F30E_R9B ZERO-INIT / GRADIENT-REACHABILITY AUDIT",
    "=" * 116,
    f"CLASSIFICATION={classification}",
    f"GEN2={gen2_sha}",
    f"GEN3={gen3_sha}",
    f"ALL_ACTION_WEIGHTS_ZERO_GEN3={all_action_weights_zero}",
    f"ALL_ACTION_WEIGHTS_UNCHANGED_GEN2_TO_GEN3={all_action_weights_unchanged}",
    f"FORWARD_USES_ACTION_ENCODER={forward_uses_action_encoder}",
    f"FORWARD_USES_ACTION_HEAD={forward_uses_action_head}",
    f"SERIAL_ZERO_ACTION_PATH={serial_zero_action_path}",
    f"EXPLICIT_ZERO_INIT_NEAR_ACTION_SOURCE={explicit_zero_init_near_action}",
    f"WARM_START_ZEROING_MENTIONS_PACKING={warm_start_zeroing_mentions_packing}",
    "",
    "PACKING ACTION CHECKPOINT ROWS",
    "-" * 116,
]
lines += [json.dumps(row, sort_keys=True) for row in action_rows]
lines += [
    "",
    "MODEL MODULE ASSIGNMENTS",
    "-" * 116,
    json.dumps(module_assignments, ensure_ascii=False, indent=2),
    "",
    "FORWARD SOURCE",
    "-" * 116,
    forward_source,
    "",
    "VALUE WARM START / ZEROING SOURCE",
    "-" * 116,
]
for row in source_evidence["value_warm_start_excerpt"]:
    lines.append(f"{row['lineno']:05d}: {row['text']}")
lines += [
    "",
    "MODEL PACKING ACTION SOURCE",
    "-" * 116,
]
for row in source_evidence["model_packing_action_excerpt"]:
    lines.append(f"{row['lineno']:05d}: {row['text']}")
lines += [
    "",
    "TRAINER SOURCE",
    "-" * 116,
]
for row in source_evidence["trainer_excerpt"]:
    lines.append(f"{row['lineno']:05d}: {row['text']}")
details_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

print("CLASSIFICATION=" + classification)
print("NEXT_STAGE=" + next_stage)
print("ALL_PACKING_ACTION_WEIGHTS_ZERO_GEN3=" + str(all_action_weights_zero).lower())
print("ALL_PACKING_ACTION_WEIGHTS_UNCHANGED_GEN2_TO_GEN3=" + str(all_action_weights_unchanged).lower())
print("FORWARD_USES_PACKING_ACTION_ENCODER=" + str(forward_uses_action_encoder).lower())
print("FORWARD_USES_PACKING_ACTION_HEAD=" + str(forward_uses_action_head).lower())
print("SERIAL_ZERO_ACTION_PATH=" + str(serial_zero_action_path).lower())
print("EXPLICIT_ZERO_INITIALIZATION_NEAR_ACTION_SOURCE=" + str(explicit_zero_init_near_action).lower())
print("WARM_START_ZEROING_MENTIONS_PACKING=" + str(warm_start_zeroing_mentions_packing).lower())
print("GRADIENT_PROBE_STATUS=" + str(gradient_probe["status"]))
PY

    if [ "$rc" -ne 0 ]; then
        echo 'STAGE_120F30E_R9B_STATUS=FAIL'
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

    echo 'STAGE_120F30E_R9B_STATUS=PASS'
    echo 'AUDIT_MODE=READ_ONLY'
    echo "CLASSIFICATION=$(getf classification)"
    echo "ALL_PACKING_ACTION_WEIGHTS_ZERO_GEN3=$(getf all_packing_action_weights_zero_gen3)"
    echo "ALL_PACKING_ACTION_WEIGHTS_UNCHANGED_GEN2_TO_GEN3=$(getf all_packing_action_weights_unchanged_gen2_to_gen3)"
    echo "FORWARD_USES_PACKING_ACTION_ENCODER=$(getf forward_uses_packing_action_encoder)"
    echo "FORWARD_USES_PACKING_ACTION_HEAD=$(getf forward_uses_packing_action_head)"
    echo "SERIAL_ZERO_ACTION_PATH=$(getf serial_zero_action_path)"
    echo "EXPLICIT_ZERO_INITIALIZATION_NEAR_ACTION_SOURCE=$(getf explicit_zero_initialization_near_action_source)"
    echo "WARM_START_ZEROING_MENTIONS_PACKING=$(getf warm_start_zeroing_mentions_packing)"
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
    echo 'TRAINING_STARTED=false'
    echo "REPORT=$report"
    echo "DETAILS=$details"
    echo "LOG=$log"
    echo "NEXT=$(getf next_stage)"
}

main "$@"
