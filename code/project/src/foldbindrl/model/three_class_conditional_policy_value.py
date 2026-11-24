"""Isolated three-class feasibility plus conditional-reward policy/value wrapper."""
from __future__ import annotations

import torch
from torch import nn

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueBatch, PackingAwarePolicyValueNetwork,
)


class ThreeClassConditionalPolicyValueNetwork(nn.Module):
    architecture = "packing-aware-three-class-conditional-value-v1"
    failure_stage_classes = ("MONOMER_FAIL", "COMPLEX_FAIL", "PASS")

    def __init__(self, base_network: PackingAwarePolicyValueNetwork | None = None) -> None:
        super().__init__()
        self.base_network = base_network or PackingAwarePolicyValueNetwork()
        # R85-selected representation: preserve exact residue position in 64
        # stable bins. Legacy summaries(165) plus 64 x 85 positional features.
        dimension = 165 + 64 * 85
        self.failure_stage_head = nn.Sequential(
            nn.LayerNorm(dimension), nn.Linear(dimension, 128), nn.GELU(), nn.Linear(128, 3),
        )
        self.conditional_reward_head = nn.Sequential(
            nn.LayerNorm(dimension), nn.Linear(dimension, 128), nn.GELU(), nn.Linear(128, 1),
        )

    @staticmethod
    def _mean(features: torch.Tensor, mask: torch.Tensor) -> torch.Tensor:
        weight = mask.unsqueeze(-1).to(features.dtype)
        return (features * weight).sum(1) / weight.sum(1).clamp_min(1.0)

    def _state_summary(self, batch: PackingAwarePolicyValueBatch, base: dict[str, torch.Tensor]) -> torch.Tensor:
        b = batch.base; features = b.binder_features; valid = b.binder_valid_mask.bool()
        mutated = (features[:, :, 46] > 0.5) & valid
        active = b.state_action_mask.bool().any(-1) & valid
        legacy = torch.cat((
            self._mean(features, valid), self._mean(features, mutated), self._mean(features, active),
            batch.packing_state_features,
            b.pose_features[:, 12:16], b.state_features,
            base["value"].unsqueeze(-1), base["packing_value_delta"].unsqueeze(-1),
        ), dim=-1)
        position = (features[:, :, 45].clamp(0, 1) * 63).round().long()
        one_hot = torch.nn.functional.one_hot(position, num_classes=64).to(features.dtype)
        one_hot = one_hot * valid.unsqueeze(-1)
        mutation_position = one_hot * mutated.unsqueeze(-1)
        transition = torch.einsum("blp,bla->bpa", mutation_position, features[:, :, :40])
        role = torch.einsum("blp,bla->bpa", one_hot, features[:, :, 40:45])
        legal = torch.einsum("blp,bla->bpa", one_hot, b.state_action_mask.float())
        opportunity = torch.einsum(
            "blp,bla->bpa", one_hot,
            torch.log1p(b.interaction_opportunity.float().clamp_min(0)),
        )
        positional = torch.cat((transition, role, legal, opportunity), dim=-1).flatten(1)
        return torch.cat((legacy, positional), dim=-1)

    def forward(self, batch: PackingAwarePolicyValueBatch) -> dict[str, torch.Tensor]:
        base = self.base_network(batch)
        summary = self._state_summary(batch, base)
        logits = self.failure_stage_head(summary)
        probability = torch.softmax(logits, dim=-1)
        pass_probability = probability[:, 2]
        # Failure-stage classification is auxiliary and must not compress the
        # online scalar through an unstable probability product.
        raw_value = self.conditional_reward_head(summary).squeeze(-1)
        value = raw_value.clamp(-1.0, 1.0)
        return {
            **base,
            "legacy_value": base["value"],
            "value": value,
            "failure_stage_logits": logits,
            "failure_stage_probability": probability,
            "pass_probability": pass_probability,
            "conditional_reward": value,
            "direct_value": value,
            "raw_value": raw_value,
        }

    def load_base_state_dict_strict(self, state_dict: dict[str, torch.Tensor]) -> None:
        self.base_network.load_state_dict(state_dict, strict=True)
