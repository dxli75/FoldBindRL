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


def packing_action_branch_has_zero_weight_serial_path(
    model: nn.Module,
) -> bool:
    named_weights = [
        (name, parameter)
        for module in (
            model.packing_action_encoder,
            model.packing_action_head,
        )
        for name, parameter in module.named_parameters()
        if name.endswith("weight")
    ]
    if not named_weights:
        raise PackingFeasibilitySupervisionError(
            "packing action branch has no weight tensors"
        )
    return all(
        bool((parameter.detach() == 0).all().item())
        for _, parameter in named_weights
    )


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
    before_zero_weight_path = packing_action_branch_has_zero_weight_serial_path(
        model
    )
    if not before_zero_weight_path:
        return {
            "status": "ACTION_DEPENDENT_WEIGHTS_ALREADY_NONZERO_NO_BOOTSTRAP",
            "seed": seed,
            "output_scale": float(output_scale),
            "before_exactly_zero": before_zero,
            "before_zero_weight_serial_path": False,
            "after_exactly_zero": before_zero,
            "after_zero_weight_serial_path": False,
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
    after_zero_weight_path = packing_action_branch_has_zero_weight_serial_path(
        model
    )
    if after_zero_weight_path:
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap failed to break the zero-weight serial path"
        )
    max_abs = max(
        float(parameter.detach().abs().max().item())
        for module in modules
        for parameter in module.parameters()
        if parameter.numel()
    )
    return {
        "status": "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH",
        "seed": seed,
        "output_scale": float(output_scale),
        "before_exactly_zero": before_zero,
        "before_zero_weight_serial_path": before_zero_weight_path,
        "after_exactly_zero": after_zero,
        "after_zero_weight_serial_path": after_zero_weight_path,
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
