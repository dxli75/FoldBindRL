"""Reward-aware Policy V3 objective; Q(s,a) is intentionally excluded."""
from __future__ import annotations

from dataclasses import dataclass
import torch
import torch.nn.functional as F


ADVANTAGE_FIELD = "reward_aware_policy_advantage"


@dataclass(frozen=True, slots=True)
class RewardAwarePolicyTerms:
    total: torch.Tensor
    visit_cross_entropy: torch.Tensor
    reward_advantage: torch.Tensor
    parent_kl: torch.Tensor
    supervised_state_count: int


def _advantage(rows: list[dict], logits: torch.Tensor, device: torch.device) -> tuple[torch.Tensor, torch.Tensor]:
    target = torch.zeros_like(logits, device=device)
    state_mask = torch.zeros(logits.shape[0], dtype=torch.bool, device=device)
    for index, row in enumerate(rows):
        raw = row.get(ADVANTAGE_FIELD)
        if raw is None:
            continue
        if isinstance(raw, list) and (not raw or isinstance(raw[0], dict)):
            for item in raw:
                position = int(item["position"]); amino = int(item["amino_acid_index"]); advantage = float(item["advantage"])
                if position < 0 or position >= logits.shape[1] or amino < 0 or amino >= logits.shape[2]:
                    raise RuntimeError("Reward-aware sparse action index differs")
                target[index, position, amino] = advantage
            value = target[index]
        else:
            value = torch.as_tensor(raw, dtype=logits.dtype, device=device)
            if value.shape != logits[index].shape:
                raise RuntimeError("Reward-aware Policy advantage shape differs")
            target[index] = value
        if not torch.isfinite(value).all():
            raise RuntimeError("Reward-aware Policy advantage values differ")
        valid = value != 0
        if valid.any():
            target[index][valid] = value[valid] - value[valid].mean()
            state_mask[index] = True
    return target, state_mask


def reward_aware_policy_terms(
    *, output: dict[str, torch.Tensor], teacher_output: dict[str, torch.Tensor],
    visit_target: torch.Tensor, visit_mask: torch.Tensor, rows: list[dict],
    device: torch.device, advantage_weight: float = 0.35, kl_weight: float = 0.50,
) -> RewardAwarePolicyTerms:
    logits = output["policy_logits"]
    teacher_logits = teacher_output["policy_logits"].detach()
    if logits.shape != visit_target.shape or visit_mask.shape != (len(rows),):
        raise RuntimeError("V3 Policy supervision shape differs")
    log_probability = F.log_softmax(logits.reshape(len(rows), -1), dim=-1)
    teacher_probability = F.softmax(teacher_logits.reshape(len(rows), -1), dim=-1)
    visit = visit_target.reshape(len(rows), -1)
    visit_ce_per_state = -(visit * log_probability).sum(-1)
    visit_ce = visit_ce_per_state[visit_mask].mean() if visit_mask.any() else logits.sum() * 0
    advantage, reward_mask = _advantage(rows, logits, device)
    advantage_flat = advantage.reshape(len(rows), -1)
    reward_per_state = -(advantage_flat * log_probability).sum(-1)
    reward_loss = reward_per_state[reward_mask].mean() if reward_mask.any() else logits.sum() * 0
    probability = log_probability.exp()
    kl_per_state = (probability * (log_probability - teacher_probability.clamp_min(1e-12).log())).sum(-1)
    union = visit_mask | reward_mask
    kl = kl_per_state[union].mean() if union.any() else logits.sum() * 0
    total = visit_ce + advantage_weight * reward_loss + kl_weight * kl
    return RewardAwarePolicyTerms(total, visit_ce, reward_loss, kl, int(reward_mask.sum()))

