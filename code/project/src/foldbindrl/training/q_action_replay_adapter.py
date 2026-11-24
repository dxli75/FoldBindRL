"""Materialize action-level Q targets from semantic replay records."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Iterable

import torch
import torch.nn.functional as F


@dataclass(frozen=True)
class QActionTarget:
    sample_index: int
    position: int
    amino_acid_index: int
    target: float
    weight: float


def _actions(row: dict[str, Any]) -> Iterable[dict[str, Any]]:
    value = row.get("transition_action_from_parent")
    if isinstance(value, dict):
        return (value,)
    if isinstance(value, list):
        return tuple(x for x in value if isinstance(x, dict))
    return ()


def materialize_q_targets(rows: list[dict[str, Any]]) -> list[QActionTarget]:
    result: list[QActionTarget] = []
    for sample_index, row in enumerate(rows):
        target = row.get("value_target", row.get("terminal_reward"))
        if not isinstance(target, (int, float)):
            continue
        emitted = 0
        for action in _actions(row):
            position = action.get("position_index", action.get("position"))
            amino = action.get("amino_acid_index")
            try:
                position, amino = int(position), int(amino)
            except (TypeError, ValueError):
                continue
            visit = action.get("visit_probability", 1.0)
            weight = float(row.get("sample_weight", 1.0)) * float(visit if isinstance(visit, (int, float)) else 1.0)
            if position >= 0 and 0 <= amino < 20 and weight > 0:
                result.append(QActionTarget(sample_index, position, amino, float(target), weight))
                emitted += 1
        # Reward-aware replay stores audited action credit on policy_target when
        # the semantically collapsed row has no unique parent transition.
        if emitted == 0:
            policy_target = row.get("policy_target") or []
            for action in policy_target if isinstance(policy_target, list) else ():
                if not isinstance(action, dict):
                    continue
                try:
                    position = int(action.get("position_index", action.get("position")))
                    amino = int(action.get("amino_acid_index"))
                    advantage = float(action["reward_advantage"])
                except (KeyError, TypeError, ValueError):
                    continue
                visit = action.get("visit_probability", action.get("probability", 1.0))
                weight = float(row.get("sample_weight", 1.0)) * float(visit if isinstance(visit, (int, float)) else 1.0)
                q_target = max(-1.0, min(1.0, float(target) + advantage))
                if position >= 0 and 0 <= amino < 20 and weight > 0:
                    result.append(QActionTarget(sample_index, position, amino, q_target, weight))
    return result


def q_action_regression_loss(q_action: torch.Tensor, targets: list[QActionTarget]) -> torch.Tensor:
    if not targets:
        raise RuntimeError("Q action supervision is empty")
    device = q_action.device
    index = torch.tensor([[x.sample_index, x.position, x.amino_acid_index] for x in targets], device=device)
    if int(index[:, 0].max()) >= q_action.shape[0] or int(index[:, 1].max()) >= q_action.shape[1]:
        raise RuntimeError("Q action target index exceeds model tensor shape")
    prediction = q_action[index[:, 0], index[:, 1], index[:, 2]]
    target = torch.tensor([x.target for x in targets], dtype=prediction.dtype, device=device)
    weight = torch.tensor([x.weight for x in targets], dtype=prediction.dtype, device=device)
    return (F.smooth_l1_loss(prediction, target, reduction="none") * weight).sum() / weight.sum()
