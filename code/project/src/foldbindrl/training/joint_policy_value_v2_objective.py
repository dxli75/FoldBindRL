"""Formal objectives and parameter ownership for joint Policy-Value V2."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable

import torch
import torch.nn.functional as F

FAILURE_STAGE_CLASSES = ("MONOMER_FAIL", "COMPLEX_FAIL", "PASS")
FAILURE_STAGE_INDEX = {name: index for index, name in enumerate(FAILURE_STAGE_CLASSES)}


def _local_name(name: str) -> str:
    return name[len("base_network."):] if name.startswith("base_network.") else name


def explicit_policy_parameter(name: str) -> bool:
    name = _local_name(name)
    return (name.startswith("geometry_network.policy_delta.") or
            name.startswith("packing_action_encoder.") or
            name.startswith("packing_action_head."))


def value_parameter(name: str) -> bool:
    if name.startswith("failure_stage_head.") or name.startswith("conditional_reward_head."):
        return True
    name = _local_name(name)
    return (name.startswith("geometry_network.value_head.") or
            name.startswith("packing_state_encoder.") or
            name.startswith("packing_value_head."))


def parameter_groups(model: torch.nn.Module) -> dict[str, list[torch.nn.Parameter]]:
    groups = {"policy": [], "value": [], "shared": []}
    seen: set[int] = set()
    for name, parameter in model.named_parameters():
        identity = id(parameter)
        if identity in seen:
            raise RuntimeError("parameter appears more than once")
        seen.add(identity)
        key = "policy" if explicit_policy_parameter(name) else "value" if value_parameter(name) else "shared"
        groups[key].append(parameter)
    if not all(groups.values()):
        raise RuntimeError("policy/value/shared parameter partition is incomplete")
    return groups


def failure_stage_target(rows: Iterable[dict], device: torch.device) -> torch.Tensor:
    values = []
    for row in rows:
        stage = row.get("failure_stage")
        if stage not in FAILURE_STAGE_INDEX:
            raise RuntimeError("explicit failure_stage supervision is absent")
        values.append(FAILURE_STAGE_INDEX[stage])
    return torch.tensor(values, dtype=torch.long, device=device)


@dataclass(frozen=True, slots=True)
class ValueLossTerms:
    total: torch.Tensor
    regression_mse: torch.Tensor
    failure_cross_entropy: torch.Tensor
    global_ranking: torch.Tensor
    viable_ranking: torch.Tensor
    moment_calibration: torch.Tensor


def _ranking(prediction: torch.Tensor, target: torch.Tensor, threshold: float) -> torch.Tensor:
    delta = target[:, None] - target[None, :]
    predicted_delta = prediction[:, None] - prediction[None, :]
    valid = delta.abs() >= threshold
    return (F.softplus(-torch.sign(delta[valid]) * predicted_delta[valid] * 4).mean()
            if valid.any() else prediction.sum() * 0)


def value_loss(output: dict[str, torch.Tensor], rows: list[dict], device: torch.device) -> ValueLossTerms:
    required = {"value", "failure_stage_logits"}
    if not required <= set(output):
        raise RuntimeError("V2 network outputs are incomplete")
    target = torch.tensor([float(row["value_target"]) for row in rows], device=device)
    prediction = output["value"].reshape(-1)
    if prediction.shape != target.shape or output["failure_stage_logits"].shape != (len(rows), 3):
        raise RuntimeError("V2 Value output shape differs")
    stage_target = failure_stage_target(rows, device)
    regression = F.mse_loss(prediction, target)
    classification = F.cross_entropy(output["failure_stage_logits"], stage_target)
    global_ranking = _ranking(prediction, target, 0.10)
    viable = stage_target == FAILURE_STAGE_INDEX["PASS"]
    viable_ranking = (_ranking(prediction[viable], target[viable], 0.02)
                      if int(viable.sum()) >= 2 else prediction.sum() * 0)
    moment = ((prediction.mean() - target.mean()).square() +
              (prediction.std(unbiased=False) - target.std(unbiased=False)).square())
    total = regression + 0.35 * classification + 0.20 * global_ranking + 0.35 * viable_ranking + 0.50 * moment
    return ValueLossTerms(total, regression, classification, global_ranking, viable_ranking, moment)
