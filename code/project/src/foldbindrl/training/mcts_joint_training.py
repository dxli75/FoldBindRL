"""Conservative joint policy/value fine-tuning boundary for small MCTS replay."""

from __future__ import annotations

import hashlib
from typing import Any

import torch
from torch import nn


MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT = "packing-aware-mcts-policy-value-checkpoint-v1"
MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT = "packing-aware-mcts-policy-value-training-run-v1"
FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT = "packing-aware-fresh-random-initialization-checkpoint-v1"


class MCTSJointTrainingError(ValueError):
    pass


def enable_full_network_training(model: nn.Module) -> tuple[tuple[str, ...], tuple[str, ...]]:
    for parameter in model.parameters():
        parameter.requires_grad_(True)
    trainable = tuple(sorted(name for name, value in model.named_parameters() if value.requires_grad))
    frozen = tuple(sorted(name for name, value in model.named_parameters() if not value.requires_grad))
    if not trainable or frozen:
        raise MCTSJointTrainingError("full-network training boundary differs")
    return trainable, frozen


def freeze_geometry_trunk_and_enable_heads(model: nn.Module) -> tuple[tuple[str, ...], tuple[str, ...]]:
    for parameter in model.parameters():
        parameter.requires_grad_(False)
    try:
        trainable_modules = (
            model.geometry_network.policy_delta,
            model.geometry_network.value_head,
            model.packing_action_encoder,
            model.packing_state_encoder,
            model.packing_action_head,
            model.packing_value_head,
        )
    except AttributeError as error:
        raise MCTSJointTrainingError("packing-aware policy/value head inventory is incomplete") from error
    for module in trainable_modules:
        for parameter in module.parameters():
            parameter.requires_grad_(True)
    trainable = tuple(sorted(name for name, value in model.named_parameters() if value.requires_grad))
    frozen = tuple(sorted(name for name, value in model.named_parameters() if not value.requires_grad))
    if not trainable or not frozen:
        raise MCTSJointTrainingError("conservative fine-tuning boundary is empty")
    required_prefixes = (
        "geometry_network.policy_delta.", "geometry_network.value_head.",
        "packing_action_encoder.", "packing_state_encoder.",
        "packing_action_head.", "packing_value_head.",
    )
    if any(not any(name.startswith(prefix) for name in trainable) for prefix in required_prefixes):
        raise MCTSJointTrainingError("one or more policy/value adapters remain frozen")
    forbidden_prefixes = (
        "geometry_network.binder_projection.", "geometry_network.target_projection.",
        "geometry_network.binder_blocks.", "geometry_network.target_blocks.",
        "geometry_network.cross_blocks.",
    )
    if any(any(name.startswith(prefix) for prefix in forbidden_prefixes) for name in trainable):
        raise MCTSJointTrainingError("geometry trunk was accidentally made trainable")
    return trainable, frozen


def model_state_fingerprint(model: nn.Module) -> str:
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode())
        digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def clone_cpu_state(model: nn.Module) -> dict[str, torch.Tensor]:
    return {name: value.detach().cpu().clone() for name, value in model.state_dict().items()}


def finite_metrics(metrics: dict[str, Any]) -> bool:
    return all(
        isinstance(value, (int, float)) and float("-inf") < float(value) < float("inf")
        for value in metrics.values()
    )
