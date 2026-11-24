"""Independent parameter-boundary and metric gates for checkpoint promotion."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

import torch


MCTS_CHECKPOINT_PROMOTION_AUDIT_CONTRACT = "mcts-policy-value-checkpoint-promotion-audit-v1"
PROMOTED_MCTS_MODEL_CONTRACT = "promoted-mcts-policy-value-model-v1"
ACTIVE_MCTS_MODEL_POINTER_CONTRACT = "active-mcts-policy-value-model-pointer-v1"


class CheckpointPromotionError(ValueError):
    pass


def audit_parameter_boundary(
    *,
    parent_state: Mapping[str, torch.Tensor],
    candidate_state: Mapping[str, torch.Tensor],
    trainable_parameter_names: Sequence[str],
    frozen_parameter_names: Sequence[str],
) -> dict[str, Any]:
    if set(parent_state) != set(candidate_state):
        raise CheckpointPromotionError("parent and candidate state inventories differ")
    trainable = set(str(value) for value in trainable_parameter_names)
    frozen = set(str(value) for value in frozen_parameter_names)
    if not trainable or not frozen or trainable & frozen \
            or not (trainable | frozen).issubset(parent_state):
        raise CheckpointPromotionError("checkpoint parameter boundary is invalid")
    changed_trainable = []
    for name in sorted(trainable):
        if not torch.equal(parent_state[name], candidate_state[name]):
            changed_trainable.append(name)
    changed_frozen = [
        name for name in sorted(frozen)
        if not torch.equal(parent_state[name], candidate_state[name])
    ]
    buffer_names = sorted(set(parent_state) - trainable - frozen)
    changed_buffers = [
        name for name in buffer_names
        if not torch.equal(parent_state[name], candidate_state[name])
    ]
    policy_prefixes = (
        "geometry_network.policy_delta.",
        "packing_action_encoder.", "packing_action_head.",
    )
    value_prefixes = (
        "geometry_network.value_head.",
        "packing_state_encoder.", "packing_value_head.",
    )
    policy_changed = [
        name for name in changed_trainable if name.startswith(policy_prefixes)
    ]
    value_changed = [
        name for name in changed_trainable if name.startswith(value_prefixes)
    ]
    if changed_frozen or changed_buffers:
        raise CheckpointPromotionError("frozen geometry trunk or model buffers changed")
    if not changed_trainable or not policy_changed or not value_changed:
        raise CheckpointPromotionError("candidate did not update both policy and value parameters")
    return {
        "trainable_parameter_count": len(trainable),
        "frozen_parameter_count": len(frozen),
        "unchanged_buffer_count": len(buffer_names),
        "changed_trainable_parameter_count": len(changed_trainable),
        "changed_policy_parameter_count": len(policy_changed),
        "changed_value_parameter_count": len(value_changed),
        "changed_frozen_parameter_count": 0,
        "changed_buffer_count": 0,
        "geometry_trunk_unchanged": True,
        "policy_and_value_state_changed": True,
    }


def promotion_metric_gate(
    *, initial: Mapping[str, float], final: Mapping[str, float],
    minimum_policy_top1_accuracy: float = 0.50,
) -> dict[str, Any]:
    keys = ("total_loss", "policy_loss", "value_loss", "value_mae", "policy_top1_accuracy")
    if any(key not in initial or key not in final for key in keys):
        raise CheckpointPromotionError("promotion metrics are incomplete")
    if not 0.0 <= minimum_policy_top1_accuracy <= 1.0:
        raise CheckpointPromotionError("policy accuracy threshold is invalid")
    improved = {
        "total_loss_improved": float(final["total_loss"]) < float(initial["total_loss"]),
        "policy_loss_improved": float(final["policy_loss"]) < float(initial["policy_loss"]),
        "value_loss_improved": float(final["value_loss"]) < float(initial["value_loss"]),
        "value_mae_improved": float(final["value_mae"]) < float(initial["value_mae"]),
        "policy_top1_threshold_pass": (
            float(final["policy_top1_accuracy"]) >= minimum_policy_top1_accuracy
        ),
    }
    if not all(improved.values()):
        raise CheckpointPromotionError("candidate checkpoint failed validation promotion thresholds")
    return {**improved, "promotion_metric_gate_status": "PASS"}
