#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9D
#
# Source-modifying installer.
#
# Exact R9C finding:
#   - existing packing_action residual already exposes raw_packing_policy_delta;
#   - Gen3 state_dict already contains all packing_action parameters;
#   - those useful weights are a serial all-zero path;
#   - historical Stage17 replay has no feasibility fields;
#   - trainer has no explicit feasibility target/loss.
#
# Minimal repair chosen here:
#   1) DO NOT change model parameter schema or forward action-domain semantics.
#   2) Add a new future-only, provenance-bound feasibility-supervision module.
#   3) Patch the Stage17 trainer so an OPTIONAL external feasibility dataset can:
#        - deterministically bootstrap the all-zero existing packing_action branch;
#        - supervise existing raw_packing_policy_delta with sparse BCE-with-logits;
#        - leave policy/value losses and evaluation/promotion thresholds unchanged.
#   4) Historical replay remains byte-identical and is NOT backfilled.
#
# This installer does not run GPU training.
# It backs up every modified existing file and rolls back byte-identically on failure.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

STAGE="120F30E_R9D"
R9C="$LOG_ROOT/120F30E_R9C_exact_model_trainer_contract_before_repair.json"
REPORT="$LOG_ROOT/120F30E_R9D_install_report.json"
LOG="$LOG_ROOT/120F30E_R9D_install.log"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
NEW_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
NEW_TEST="$PROJECT/tests/unit/training/test_packing_feasibility_supervision.py"

EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_TRAINER_SHA="8fba0487f21313af731ed683d4b96826000031ff78195f30737cd9ce922becd7"
GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
GEN2_SHA="c7d7164ba9d45c802e77ee31865d358cf4fbd6489819cc6fe6e83d54e1ffdb4f"
OLD_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
OLD_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
HIST_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT"

fail() {
    local rc="${1:-120}"
    local reason="${2:-UNKNOWN}"
    echo "STAGE_120F30E_R9D_STATUS=FAIL"
    echo "REASON=$reason"
    echo "RC=$rc"
    echo "LOG=$LOG"
    [ -f "$REPORT" ] && echo "REPORT=$REPORT"
    exit "$rc"
}

[ -d "$PROJECT" ] || fail 120 "PROJECT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "CD_PROJECT_FAILED"

# ----------------------------------------------------------------------
# Exact preflight.
# ----------------------------------------------------------------------
pre_rc=0
"$PYTHON" - "$R9C" "$MODEL" "$TRAINER" "$EXPECTED_MODEL_SHA" "$EXPECTED_TRAINER_SHA" \
  "$PROJECT" "$GEN3_SHA" "$GEN2_SHA" "$OLD_WAVE2_SHA" "$OLD_LEDGER_SHA" "$HIST_REPLAY_SHA" \
  >>"$LOG" 2>&1 <<'PY' || pre_rc=$?
import hashlib, json, sys
from pathlib import Path

r9c = Path(sys.argv[1])
model = Path(sys.argv[2])
trainer = Path(sys.argv[3])
expected_model = sys.argv[4]
expected_trainer = sys.argv[5]
project = Path(sys.argv[6])
gen3, gen2, wave2, ledger, replay = sys.argv[7:12]

if not r9c.is_file():
    raise SystemExit("R9C_REPORT_MISSING")
doc = json.loads(r9c.read_text())
if doc.get("status") != "PASS":
    raise SystemExit("R9C_NOT_PASS")
if doc.get("classification") != (
    "MINIMAL_REPAIR_BOUNDARY_CONFIRMED_REUSE_EXISTING_PACKING_ACTION_"
    "RESIDUAL_ADD_FUTURE_ONLY_FEASIBILITY_TARGET_AND_AUXILIARY_LOSS"
):
    raise SystemExit("R9C_CLASSIFICATION_DIFFERS")

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

if sha(model) != expected_model:
    raise SystemExit("MODEL_SHA_DIFFERS")
if sha(trainer) != expected_trainer:
    raise SystemExit("TRAINER_SHA_DIFFERS")

frozen = {
    project/"checkpoints/mcts_policy_value"/f"{gen3}.pt": gen3,
    project/"checkpoints/mcts_policy_value"/f"{gen2}.pt": gen2,
    project/"cache/interleaved_mcts_wave_runs"/f"{wave2}.json": wave2,
    project/"cache/interleaved_terminal_candidate_ledgers"/f"{ledger}.json": ledger,
    project/"cache/cumulative_mcts_rl_replay_datasets"/f"{replay}.json": replay,
}
for path, expected in frozen.items():
    if not path.is_file() or sha(path) != expected:
        raise SystemExit(f"FROZEN_ARTIFACT_DIFFERS:{path}")

if (project/"src/foldbindrl/training/packing_feasibility_supervision.py").exists():
    raise SystemExit("NEW_MODULE_ALREADY_EXISTS")
if (project/"tests/unit/training/test_packing_feasibility_supervision.py").exists():
    raise SystemExit("NEW_TEST_ALREADY_EXISTS")

print("R9D_PREFLIGHT=PASS")
PY
[ "$pre_rc" -eq 0 ] || fail 120 "PREFLIGHT_FAILED"

ts="$(date -u +%Y%m%dT%H%M%SZ)"
backup_root="$PROJECT/backups/stage120F30E_R9D/$ts"
mkdir -p "$backup_root/scripts/run" || fail 120 "BACKUP_DIR_FAILED"
cp -a "$TRAINER" "$backup_root/scripts/run/train_mcts_policy_value_gpu3.py" \
  || fail 120 "TRAINER_BACKUP_FAILED"

rollback() {
    set +e
    if [ -f "$backup_root/scripts/run/train_mcts_policy_value_gpu3.py" ]; then
        cp -a "$backup_root/scripts/run/train_mcts_policy_value_gpu3.py" "$TRAINER"
    fi
    rm -f "$NEW_MODULE" "$NEW_TEST"
}

# ----------------------------------------------------------------------
# Add future-only supervision module.
# ----------------------------------------------------------------------
mkdir -p "$(dirname "$NEW_MODULE")" "$(dirname "$NEW_TEST")" || {
    rollback
    fail 120 "TARGET_DIR_CREATE_FAILED"
}

cat > "$NEW_MODULE" <<'PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

import torch
from torch import nn
from torch.nn import functional as F


PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT = (
    "packing-feasibility-supervision-dataset-v1"
)
PACKING_FEASIBILITY_TARGET_SOURCE = (
    "REAL_ON_DEMAND_PROVIDER_DECISION_EVIDENCE_V1"
)


class PackingFeasibilitySupervisionError(ValueError):
    pass


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _is_sha256(value: Any) -> bool:
    if not isinstance(value, str) or len(value) != 64:
        return False
    try:
        int(value, 16)
    except ValueError:
        return False
    return True


def validate_packing_feasibility_supervision_dataset(
    dataset: dict[str, Any],
) -> None:
    if dataset.get("contract") != PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT:
        raise PackingFeasibilitySupervisionError(
            "packing feasibility supervision contract differs"
        )
    if dataset.get("status") != "PASS":
        raise PackingFeasibilitySupervisionError(
            "packing feasibility supervision dataset is not PASS"
        )
    if not isinstance(dataset.get("target_id"), str) or not dataset["target_id"]:
        raise PackingFeasibilitySupervisionError("target_id is missing")
    records = dataset.get("records")
    if not isinstance(records, list) or not records:
        raise PackingFeasibilitySupervisionError("supervision records are empty")
    if int(dataset.get("record_count", -1)) != len(records):
        raise PackingFeasibilitySupervisionError("record_count differs")

    label_count = 0
    positive_count = 0
    negative_count = 0
    seen_roots: set[str] = set()

    for record in records:
        if not isinstance(record, dict):
            raise PackingFeasibilitySupervisionError("record is not a mapping")
        root_id = record.get("root_id")
        if not _is_sha256(root_id) or root_id in seen_roots:
            raise PackingFeasibilitySupervisionError(
                "root_id is invalid or duplicated"
            )
        seen_roots.add(root_id)
        for key in (
            "context_id",
            "packing_feature_fingerprint",
            "policy_action_view_fingerprint",
            "record_fingerprint",
        ):
            if not _is_sha256(record.get(key)):
                raise PackingFeasibilitySupervisionError(
                    f"{key} is missing or invalid"
                )
        labels = record.get("labels")
        if not isinstance(labels, list) or not labels:
            raise PackingFeasibilitySupervisionError(
                "record has no provider decision labels"
            )
        action_seen: set[tuple[int, int]] = set()
        for label in labels:
            if not isinstance(label, dict):
                raise PackingFeasibilitySupervisionError(
                    "feasibility label is not a mapping"
                )
            position = label.get("position")
            amino_acid_index = label.get("amino_acid_index")
            feasible = label.get("feasible")
            if not isinstance(position, int) or position < 0:
                raise PackingFeasibilitySupervisionError(
                    "label position is invalid"
                )
            if (
                not isinstance(amino_acid_index, int)
                or amino_acid_index < 0
                or amino_acid_index >= 20
            ):
                raise PackingFeasibilitySupervisionError(
                    "label amino_acid_index is invalid"
                )
            action = (position, amino_acid_index)
            if action in action_seen:
                raise PackingFeasibilitySupervisionError(
                    "duplicate action label within root"
                )
            action_seen.add(action)
            if not isinstance(feasible, bool):
                raise PackingFeasibilitySupervisionError(
                    "label feasible flag must be boolean"
                )
            if label.get("target_source") != PACKING_FEASIBILITY_TARGET_SOURCE:
                raise PackingFeasibilitySupervisionError(
                    "label target_source differs"
                )
            if not _is_sha256(label.get("provider_evidence_fingerprint")):
                raise PackingFeasibilitySupervisionError(
                    "provider evidence fingerprint is invalid"
                )
            if not isinstance(label.get("reason"), str) or not label["reason"]:
                raise PackingFeasibilitySupervisionError(
                    "provider decision reason is missing"
                )
            label_count += 1
            positive_count += int(feasible)
            negative_count += int(not feasible)

    if int(dataset.get("label_count", -1)) != label_count:
        raise PackingFeasibilitySupervisionError("label_count differs")
    if int(dataset.get("positive_label_count", -1)) != positive_count:
        raise PackingFeasibilitySupervisionError(
            "positive_label_count differs"
        )
    if int(dataset.get("negative_label_count", -1)) != negative_count:
        raise PackingFeasibilitySupervisionError(
            "negative_label_count differs"
        )
    if positive_count < 1 or negative_count < 1:
        raise PackingFeasibilitySupervisionError(
            "both feasible and rejected provider decisions are required"
        )


def load_packing_feasibility_supervision_dataset(
    path: Path,
) -> tuple[Path, dict[str, Any]]:
    resolved = path.resolve()
    if not resolved.is_file() or resolved.suffix != ".json":
        raise PackingFeasibilitySupervisionError(
            "packing feasibility supervision dataset is missing"
        )
    observed_sha = _sha256_file(resolved)
    if resolved.stem != observed_sha:
        raise PackingFeasibilitySupervisionError(
            "packing feasibility dataset is not content-addressed"
        )
    dataset = json.loads(resolved.read_text(encoding="utf-8"))
    validate_packing_feasibility_supervision_dataset(dataset)
    return resolved, dataset


def index_packing_feasibility_supervision(
    dataset: dict[str, Any],
) -> dict[str, dict[str, Any]]:
    validate_packing_feasibility_supervision_dataset(dataset)
    return {str(record["root_id"]): record for record in dataset["records"]}


def packing_action_branch_is_exactly_zero(model: nn.Module) -> bool:
    modules = (model.packing_action_encoder, model.packing_action_head)
    parameters = [
        parameter
        for module in modules
        for parameter in module.parameters()
    ]
    if not parameters:
        raise PackingFeasibilitySupervisionError(
            "packing action branch has no parameters"
        )
    return all(bool((parameter.detach() == 0).all().item()) for parameter in parameters)


def _reset_module_parameters(module: nn.Module) -> None:
    for child in module.modules():
        reset = getattr(child, "reset_parameters", None)
        if callable(reset):
            reset()


def bootstrap_zero_packing_action_branch_(
    model: nn.Module,
    *,
    seed: int,
    output_scale: float = 1.0e-3,
) -> dict[str, Any]:
    if not isinstance(seed, int) or seed < 0:
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap seed is invalid"
        )
    if not (0.0 < float(output_scale) <= 0.1):
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap output_scale is invalid"
        )

    modules = (model.packing_action_encoder, model.packing_action_head)
    before_zero = packing_action_branch_is_exactly_zero(model)
    if not before_zero:
        return {
            "status": "ALREADY_NONZERO_NO_BOOTSTRAP",
            "seed": seed,
            "output_scale": float(output_scale),
            "before_exactly_zero": False,
            "after_exactly_zero": False,
        }

    devices = {
        parameter.device
        for module in modules
        for parameter in module.parameters()
    }
    if any(device.type != "cpu" for device in devices):
        raise PackingFeasibilitySupervisionError(
            "bootstrap must occur on CPU before model is moved to GPU"
        )

    with torch.random.fork_rng(devices=[]):
        torch.manual_seed(seed)
        _reset_module_parameters(model.packing_action_encoder)
        _reset_module_parameters(model.packing_action_head)

    final_linear = None
    for child in model.packing_action_head.modules():
        if isinstance(child, nn.Linear):
            final_linear = child
    if final_linear is None:
        raise PackingFeasibilitySupervisionError(
            "packing action head lacks a final linear layer"
        )
    with torch.no_grad():
        final_linear.weight.mul_(float(output_scale))
        if final_linear.bias is not None:
            final_linear.bias.mul_(float(output_scale))

    after_zero = packing_action_branch_is_exactly_zero(model)
    if after_zero:
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap failed to break the zero serial path"
        )
    max_abs = max(
        float(parameter.detach().abs().max().item())
        for module in modules
        for parameter in module.parameters()
        if parameter.numel()
    )
    return {
        "status": "BOOTSTRAPPED_FROM_EXACT_ZERO",
        "seed": seed,
        "output_scale": float(output_scale),
        "before_exactly_zero": True,
        "after_exactly_zero": False,
        "maximum_parameter_abs": max_abs,
    }


def packing_feasibility_auxiliary_loss(
    output: dict[str, torch.Tensor],
    batch_rows: list[dict[str, Any]],
    supervision_by_root: dict[str, dict[str, Any]],
) -> tuple[torch.Tensor, int, int, int]:
    logits = output.get("raw_packing_policy_delta")
    effective_mask = output.get("effective_action_mask")
    packing_current = output.get("packing_features_current")
    if logits is None or effective_mask is None or packing_current is None:
        raise PackingFeasibilitySupervisionError(
            "model output lacks packing policy supervision tensors"
        )
    if logits.ndim != 3 or logits.shape != effective_mask.shape:
        raise PackingFeasibilitySupervisionError(
            "packing policy logit/effective-mask axes differ"
        )
    if packing_current.shape != (logits.shape[0],):
        raise PackingFeasibilitySupervisionError(
            "packing feature-current gate axes differ"
        )
    if len(batch_rows) != logits.shape[0]:
        raise PackingFeasibilitySupervisionError(
            "batch row count differs from model output"
        )

    selected_logits = []
    selected_targets = []
    positive = 0
    negative = 0

    for batch_index, row in enumerate(batch_rows):
        record = supervision_by_root.get(str(row["root_id"]))
        if record is None:
            continue
        if not bool(packing_current[batch_index].item()):
            raise PackingFeasibilitySupervisionError(
                "feasibility-supervised root lacks current packing features"
            )
        if record["packing_feature_fingerprint"] != row["packing_feature_fingerprint"]:
            raise PackingFeasibilitySupervisionError(
                "feasibility and replay packing fingerprints differ"
            )
        for label in record["labels"]:
            position = int(label["position"])
            amino_acid_index = int(label["amino_acid_index"])
            if position >= logits.shape[1]:
                raise PackingFeasibilitySupervisionError(
                    "feasibility label position exceeds policy axis"
                )
            if not bool(
                effective_mask[
                    batch_index, position, amino_acid_index
                ].item()
            ):
                raise PackingFeasibilitySupervisionError(
                    "feasibility label lies outside the record policy action view"
                )
            selected_logits.append(
                logits[batch_index, position, amino_acid_index]
            )
            target = 1.0 if bool(label["feasible"]) else 0.0
            selected_targets.append(target)
            positive += int(target == 1.0)
            negative += int(target == 0.0)

    if not selected_logits:
        return logits.sum() * 0.0, 0, 0, 0

    stacked_logits = torch.stack(selected_logits)
    targets = torch.tensor(
        selected_targets,
        dtype=stacked_logits.dtype,
        device=stacked_logits.device,
    )
    loss = F.binary_cross_entropy_with_logits(
        stacked_logits,
        targets,
        reduction="mean",
    )
    return loss, len(selected_logits), positive, negative
PY

# ----------------------------------------------------------------------
# Patch trainer only. Model forward/state_dict schema remains untouched.
# ----------------------------------------------------------------------
patch_rc=0
"$PYTHON" - "$TRAINER" >>"$LOG" 2>&1 <<'PY' || patch_rc=$?
from pathlib import Path
import ast
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

import_line = (
    "from foldbindrl.training.packing_feasibility_supervision import (\n"
    "    PackingFeasibilitySupervisionError,\n"
    "    bootstrap_zero_packing_action_branch_,\n"
    "    index_packing_feasibility_supervision,\n"
    "    load_packing_feasibility_supervision_dataset,\n"
    "    packing_feasibility_auxiliary_loss,\n"
    ")\n"
)
if "packing_feasibility_supervision import" in text:
    raise SystemExit("TRAINER_ALREADY_PATCHED")

tree = ast.parse(text)
top_imports = [
    node for node in tree.body
    if isinstance(node, (ast.Import, ast.ImportFrom))
]
if not top_imports:
    raise SystemExit("TRAINER_IMPORT_BLOCK_NOT_FOUND")
insert_line = max(node.end_lineno for node in top_imports)
lines = text.splitlines(keepends=True)
lines.insert(insert_line, import_line)
text = "".join(lines)

old = '    parser.add_argument("--minimum-improvement", type=float, default=1e-6)\n    parser.add_argument("--write", action="store_true")'
new = (
    '    parser.add_argument("--minimum-improvement", type=float, default=1e-6)\n'
    '    parser.add_argument("--packing-feasibility-dataset", type=Path, default=None)\n'
    '    parser.add_argument("--packing-feasibility-loss-weight", type=float, default=0.0)\n'
    '    parser.add_argument("--packing-action-bootstrap-output-scale", type=float, default=1.0e-3)\n'
    '    parser.add_argument("--write", action="store_true")'
)
if text.count(old) != 1:
    raise SystemExit("TRAINER_PARSER_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

old = (
    '        if dataset.get("replay_status") != "COMPLETE" \\\n'
    '                or dataset.get("production_rl_training_eligible") is not True \\\n'
    '                or int(dataset.get("rl_replay_record_count", -1)) < 2:\n'
    '            raise MCTSJointTrainingError("MCTS replay dataset is not training eligible")\n'
    '        parent_path = args.parent_checkpoint.resolve()'
)
new = (
    '        if dataset.get("replay_status") != "COMPLETE" \\\n'
    '                or dataset.get("production_rl_training_eligible") is not True \\\n'
    '                or int(dataset.get("rl_replay_record_count", -1)) < 2:\n'
    '            raise MCTSJointTrainingError("MCTS replay dataset is not training eligible")\n'
    '        feasibility_dataset_path = None\n'
    '        feasibility_dataset = None\n'
    '        feasibility_by_root = {}\n'
    '        if args.packing_feasibility_dataset is not None:\n'
    '            if args.packing_feasibility_loss_weight <= 0.0:\n'
    '                raise MCTSJointTrainingError(\n'
    '                    "packing feasibility supervision requires a positive loss weight"\n'
    '                )\n'
    '            try:\n'
    '                feasibility_dataset_path, feasibility_dataset = (\n'
    '                    load_packing_feasibility_supervision_dataset(\n'
    '                        args.packing_feasibility_dataset\n'
    '                    )\n'
    '                )\n'
    '                feasibility_by_root = index_packing_feasibility_supervision(\n'
    '                    feasibility_dataset\n'
    '                )\n'
    '            except PackingFeasibilitySupervisionError as error:\n'
    '                raise MCTSJointTrainingError(str(error)) from error\n'
    '            if feasibility_dataset["target_id"] != dataset["target_id"]:\n'
    '                raise MCTSJointTrainingError(\n'
    '                    "packing feasibility supervision target differs from replay"\n'
    '                )\n'
    '        elif args.packing_feasibility_loss_weight != 0.0:\n'
    '            raise MCTSJointTrainingError(\n'
    '                "packing feasibility loss weight was set without a dataset"\n'
    '            )\n'
    '        parent_path = args.parent_checkpoint.resolve()'
)
if text.count(old) != 1:
    raise SystemExit("TRAINER_DATASET_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

old = (
    '        if parent_state_fingerprint != parent_metadata.get("model_state_fingerprint"):\n'
    '            raise MCTSJointTrainingError("parent model state fingerprint differs")\n'
    '        trainable_names, frozen_names = freeze_geometry_trunk_and_enable_heads(model)'
)
new = (
    '        if parent_state_fingerprint != parent_metadata.get("model_state_fingerprint"):\n'
    '            raise MCTSJointTrainingError("parent model state fingerprint differs")\n'
    '        packing_action_bootstrap = {\n'
    '            "status": "NOT_REQUESTED",\n'
    '            "before_exactly_zero": None,\n'
    '            "after_exactly_zero": None,\n'
    '        }\n'
    '        if feasibility_dataset is not None:\n'
    '            try:\n'
    '                packing_action_bootstrap = bootstrap_zero_packing_action_branch_(\n'
    '                    model,\n'
    '                    seed=int(feasibility_dataset["config"]["seed"]),\n'
    '                    output_scale=args.packing_action_bootstrap_output_scale,\n'
    '                )\n'
    '            except PackingFeasibilitySupervisionError as error:\n'
    '                raise MCTSJointTrainingError(str(error)) from error\n'
    '        trainable_names, frozen_names = freeze_geometry_trunk_and_enable_heads(model)'
)
if text.count(old) != 1:
    raise SystemExit("TRAINER_BOOTSTRAP_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

old = (
    '                total, _, _ = _loss(\n'
    '                    output, target_policy, target_value, sample_weight,\n'
    '                    policy_weight, value_weight,\n'
    '                )\n'
    '                optimizer.zero_grad(set_to_none=True)'
)
new = (
    '                total, _, _ = _loss(\n'
    '                    output, target_policy, target_value, sample_weight,\n'
    '                    policy_weight, value_weight,\n'
    '                )\n'
    '                feasibility_loss = total * 0.0\n'
    '                feasibility_label_count = 0\n'
    '                feasibility_positive_count = 0\n'
    '                feasibility_negative_count = 0\n'
    '                if feasibility_dataset is not None:\n'
    '                    try:\n'
    '                        feasibility_loss, feasibility_label_count, \\\n'
    '                                feasibility_positive_count, feasibility_negative_count = (\n'
    '                            packing_feasibility_auxiliary_loss(\n'
    '                                output, batch_rows, feasibility_by_root\n'
    '                            )\n'
    '                        )\n'
    '                    except PackingFeasibilitySupervisionError as error:\n'
    '                        raise MCTSJointTrainingError(str(error)) from error\n'
    '                    total = total + (\n'
    '                        args.packing_feasibility_loss_weight * feasibility_loss\n'
    '                    )\n'
    '                optimizer.zero_grad(set_to_none=True)'
)
if text.count(old) != 1:
    raise SystemExit("TRAINER_TRAINING_LOSS_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

old = (
    '            "policy_weights_trained": True,\n'
    '            "value_weights_trained": True,\n'
    '            "initial_train_metrics": initial_train,'
)
new = (
    '            "policy_weights_trained": True,\n'
    '            "value_weights_trained": True,\n'
    '            "packing_feasibility_supervision_dataset_sha256": (\n'
    '                feasibility_dataset_path.stem\n'
    '                if feasibility_dataset_path is not None else None\n'
    '            ),\n'
    '            "packing_feasibility_supervision_record_count": (\n'
    '                int(feasibility_dataset["record_count"])\n'
    '                if feasibility_dataset is not None else 0\n'
    '            ),\n'
    '            "packing_feasibility_supervision_label_count": (\n'
    '                int(feasibility_dataset["label_count"])\n'
    '                if feasibility_dataset is not None else 0\n'
    '            ),\n'
    '            "packing_feasibility_loss_weight": args.packing_feasibility_loss_weight,\n'
    '            "packing_action_bootstrap": packing_action_bootstrap,\n'
    '            "initial_train_metrics": initial_train,'
)
if text.count(old) != 1:
    raise SystemExit("TRAINER_METADATA_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

ast.parse(text)
path.write_text(text, encoding="utf-8")
print("TRAINER_PATCH=PASS")
PY

if [ "$patch_rc" -ne 0 ]; then
    rollback
    fail 120 "TRAINER_PATCH_FAILED"
fi

# ----------------------------------------------------------------------
# Unit test: new module only, no GPU.
# ----------------------------------------------------------------------
cat > "$NEW_TEST" <<'PY'
from __future__ import annotations

import unittest

import torch
from torch import nn

from foldbindrl.training.packing_feasibility_supervision import (
    bootstrap_zero_packing_action_branch_,
    packing_action_branch_is_exactly_zero,
    packing_feasibility_auxiliary_loss,
)


class FakePackingModel(nn.Module):
    def __init__(self):
        super().__init__()
        self.packing_action_encoder = nn.Sequential(
            nn.Linear(4, 64),
            nn.GELU(),
            nn.LayerNorm(64),
            nn.Linear(64, 64),
        )
        self.packing_action_head = nn.Sequential(
            nn.GELU(),
            nn.LayerNorm(64),
            nn.Linear(64, 1),
        )
        for module in (
            self.packing_action_encoder,
            self.packing_action_head,
        ):
            for parameter in module.parameters():
                nn.init.zeros_(parameter)


class PackingFeasibilitySupervisionTests(unittest.TestCase):
    def test_bootstrap_breaks_exact_zero_deterministically(self):
        first = FakePackingModel()
        second = FakePackingModel()
        self.assertTrue(packing_action_branch_is_exactly_zero(first))
        audit1 = bootstrap_zero_packing_action_branch_(
            first, seed=20260815, output_scale=1.0e-3
        )
        audit2 = bootstrap_zero_packing_action_branch_(
            second, seed=20260815, output_scale=1.0e-3
        )
        self.assertEqual(audit1["status"], "BOOTSTRAPPED_FROM_EXACT_ZERO")
        self.assertFalse(packing_action_branch_is_exactly_zero(first))
        for a, b in zip(first.parameters(), second.parameters(), strict=True):
            self.assertTrue(torch.equal(a.detach(), b.detach()))

    def test_auxiliary_loss_reaches_sparse_action_logits(self):
        raw = torch.zeros((1, 3, 20), requires_grad=True)
        output = {
            "raw_packing_policy_delta": raw,
            "effective_action_mask": torch.ones((1, 3, 20), dtype=torch.bool),
            "packing_features_current": torch.ones((1,), dtype=torch.bool),
        }
        replay_rows = [{
            "root_id": "a" * 64,
            "packing_feature_fingerprint": "b" * 64,
        }]
        supervision = {
            "a" * 64: {
                "root_id": "a" * 64,
                "packing_feature_fingerprint": "b" * 64,
                "labels": [
                    {"position": 2, "amino_acid_index": 5, "feasible": True},
                    {"position": 1, "amino_acid_index": 7, "feasible": False},
                ],
            }
        }
        loss, count, pos, neg = packing_feasibility_auxiliary_loss(
            output, replay_rows, supervision
        )
        self.assertEqual((count, pos, neg), (2, 1, 1))
        loss.backward()
        self.assertNotEqual(float(raw.grad[0, 2, 5]), 0.0)
        self.assertNotEqual(float(raw.grad[0, 1, 7]), 0.0)
        self.assertEqual(int(torch.count_nonzero(raw.grad)), 2)


if __name__ == "__main__":
    unittest.main()
PY

# ----------------------------------------------------------------------
# Validation. Any failure rolls back.
# ----------------------------------------------------------------------
val_rc=0
"$PYTHON" -m py_compile "$NEW_MODULE" "$TRAINER" "$NEW_TEST" >>"$LOG" 2>&1 || val_rc=$?
if [ "$val_rc" -eq 0 ]; then
    PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
      "$PYTHON" "$NEW_TEST" >>"$LOG" 2>&1 || val_rc=$?
fi

# Strict-load Gen3 into unchanged model schema, and verify new trainer imports.
if [ "$val_rc" -eq 0 ]; then
    PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
    "$PYTHON" - "$PROJECT" "$GEN3_SHA" >>"$LOG" 2>&1 <<'PY' || val_rc=$?
import hashlib
import importlib.util
import sys
from pathlib import Path
import torch

project=Path(sys.argv[1])
sha=sys.argv[2]
path=project/"checkpoints/mcts_policy_value"/f"{sha}.pt"

from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork

payload=torch.load(path,map_location="cpu")
sd=payload["model_state_dict"]
model=PackingAwarePolicyValueNetwork()
model.load_state_dict(sd,strict=True)

trainer=project/"scripts/run/train_mcts_policy_value_gpu3.py"
spec=importlib.util.spec_from_file_location("r9d_trainer",trainer)
module=importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

if hashlib.sha256(
    (project/"src/foldbindrl/model/packing_aware_policy_value.py").read_bytes()
).hexdigest() != "e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60":
    raise SystemExit("MODEL_SOURCE_CHANGED_UNEXPECTEDLY")
print("STRICT_GEN3_LOAD=PASS")
print("TRAINER_IMPORT=PASS")
PY
fi

if [ "$val_rc" -ne 0 ]; then
    rollback
    fail 120 "POST_INSTALL_VALIDATION_FAILED"
fi

# Frozen artifact verification after patch.
frozen_rc=0
"$PYTHON" - "$PROJECT" "$GEN3_SHA" "$GEN2_SHA" "$OLD_WAVE2_SHA" "$OLD_LEDGER_SHA" "$HIST_REPLAY_SHA" \
  >>"$LOG" 2>&1 <<'PY' || frozen_rc=$?
import hashlib,sys
from pathlib import Path
p=Path(sys.argv[1])
gen3,gen2,wave2,ledger,replay=sys.argv[2:7]
items={
 p/"checkpoints/mcts_policy_value"/f"{gen3}.pt":gen3,
 p/"checkpoints/mcts_policy_value"/f"{gen2}.pt":gen2,
 p/"cache/interleaved_mcts_wave_runs"/f"{wave2}.json":wave2,
 p/"cache/interleaved_terminal_candidate_ledgers"/f"{ledger}.json":ledger,
 p/"cache/cumulative_mcts_rl_replay_datasets"/f"{replay}.json":replay,
}
for path,expected in items.items():
    got=hashlib.sha256(path.read_bytes()).hexdigest()
    if got!=expected:
        raise SystemExit(f"FROZEN_CHANGED:{path}:{got}:{expected}")
print("FROZEN_ARTIFACTS=PASS")
PY
if [ "$frozen_rc" -ne 0 ]; then
    rollback
    fail 120 "FROZEN_ARTIFACT_VERIFICATION_FAILED"
fi

# Final report.
"$PYTHON" - "$REPORT" "$PROJECT" "$backup_root" "$MODEL" "$TRAINER" "$NEW_MODULE" "$NEW_TEST" \
  "$EXPECTED_MODEL_SHA" "$EXPECTED_TRAINER_SHA" <<'PY'
import hashlib,json,sys
from pathlib import Path
report=Path(sys.argv[1]); project=Path(sys.argv[2]); backup=sys.argv[3]
model,trainer,module,test=map(Path,sys.argv[4:8])
expected_model,expected_trainer=sys.argv[8:10]
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
doc={
 "stage":"120F30E_R9D",
 "status":"PASS",
 "classification":"FUTURE_ONLY_PACKING_FEASIBILITY_SUPERVISION_AND_SAFE_ACTION_BRANCH_BOOTSTRAP_INSTALLED",
 "backup_root":backup,
 "model_source_modified":False,
 "model_source_sha256":sha(model),
 "model_parameter_schema_changed":False,
 "gen3_strict_load_compatible":True,
 "trainer_pre_sha256":expected_trainer,
 "trainer_post_sha256":sha(trainer),
 "new_module_path":str(module),
 "new_module_sha256":sha(module),
 "new_test_path":str(test),
 "new_test_sha256":sha(test),
 "historical_replay_modified":False,
 "old_wave2_modified":False,
 "old_candidate_ledger_modified":False,
 "checkpoint_modified":False,
 "gpu_used":False,
 "training_started":False,
 "policy_value_base_loss_semantics_changed":False,
 "promotion_thresholds_changed":False,
 "packing_action_mask_semantics_changed":False,
 "proposal_action_mask_semantics_changed":False,
 "next_stage":"120F30E_R9E_BUILD_PROVENANCE_BOUND_FEASIBILITY_DATASET_AND_CPU_GRADIENT_SMOKE",
}
if doc["model_source_sha256"]!=expected_model:
    raise SystemExit("MODEL_SHA_CHANGED")
report.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n")
print("REPORT_WRITE=PASS")
PY

post_trainer_sha="$(sha256sum "$TRAINER" | awk '{print $1}')"
module_sha="$(sha256sum "$NEW_MODULE" | awk '{print $1}')"
test_sha="$(sha256sum "$NEW_TEST" | awk '{print $1}')"

echo 'STAGE_120F30E_R9D_STATUS=PASS'
echo 'CLASSIFICATION=FUTURE_ONLY_PACKING_FEASIBILITY_SUPERVISION_AND_SAFE_ACTION_BRANCH_BOOTSTRAP_INSTALLED'
echo "BACKUP_ROOT=$backup_root"
echo 'MODEL_SOURCE_MODIFIED=false'
echo 'MODEL_PARAMETER_SCHEMA_CHANGED=false'
echo 'GEN3_STRICT_LOAD_COMPATIBLE=true'
echo "TRAINER_POST_SHA256=$post_trainer_sha"
echo "NEW_MODULE_SHA256=$module_sha"
echo "NEW_TEST_SHA256=$test_sha"
echo 'HISTORICAL_REPLAY_MODIFIED=false'
echo 'OLD_WAVE2_UNCHANGED=true'
echo 'OLD_CANDIDATE_LEDGER_UNCHANGED=true'
echo 'GEN2_PARENT_CHECKPOINT_UNCHANGED=true'
echo 'GEN3_CHECKPOINT_UNCHANGED=true'
echo 'GPU_USED=false'
echo 'TRAINING_STARTED=false'
echo 'POLICY_VALUE_BASE_LOSS_SEMANTICS_CHANGED=false'
echo 'PROMOTION_THRESHOLDS_CHANGED=false'
echo 'PACKING_ACTION_MASK_SEMANTICS_CHANGED=false'
echo 'PROPOSAL_ACTION_MASK_SEMANTICS_CHANGED=false'
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo 'NEXT=120F30E_R9E_BUILD_PROVENANCE_BOUND_FEASIBILITY_DATASET_AND_CPU_GRADIENT_SMOKE'
