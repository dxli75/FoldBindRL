"""Value-only warm start while policy residuals remain exactly zero and frozen."""

from __future__ import annotations

import hashlib
from dataclasses import asdict, dataclass
from typing import Any

from torch import nn

from foldbindrl.context.generalized_multi_scaffold import canonical


VALUE_WARM_START_DATASET_CONTRACT = "packing-aware-value-warm-start-dataset-v1"


class ValueWarmStartError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class ValueWarmStartConfig:
    seed: int = 20260811
    validation_scaffold_fraction: float = 0.20
    learning_rate: float = 2e-4
    weight_decay: float = 1e-4
    batch_size: int = 8
    epoch_count: int = 50
    gradient_clip_norm: float = 1.0
    loss: str = "CLASS_BALANCED_SMOOTH_L1"
    policy_source: str = "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR"

    def validate(self) -> None:
        if self.seed < 0 or not 0.0 < self.validation_scaffold_fraction < 0.5 \
                or min(self.learning_rate, self.weight_decay, self.gradient_clip_norm) <= 0.0 \
                or min(self.batch_size, self.epoch_count) < 1:
            raise ValueWarmStartError("value warm-start configuration is invalid")
        if self.loss != "CLASS_BALANCED_SMOOTH_L1" \
                or self.policy_source != "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR":
            raise ValueWarmStartError("value warm-start semantics differ")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "value-warm-start-config-v1", **asdict(self),
        })).hexdigest()


def zero_and_freeze_policy_residuals(model: nn.Module) -> tuple[str, ...]:
    try:
        modules = (
            model.geometry_network.policy_delta,
            model.packing_action_encoder,
            model.packing_action_head,
        )
    except AttributeError as error:
        raise ValueWarmStartError("packing-aware network policy modules are missing") from error
    frozen = []
    for module in modules:
        for parameter in module.parameters():
            nn.init.zeros_(parameter)
            parameter.requires_grad_(False)
    for name, parameter in model.named_parameters():
        if not parameter.requires_grad:
            frozen.append(name)
    if not frozen or not any(parameter.requires_grad for parameter in model.parameters()):
        raise ValueWarmStartError("policy freeze left an invalid trainable parameter inventory")
    return tuple(sorted(frozen))


def policy_residuals_are_exactly_zero(model: nn.Module) -> bool:
    modules = (
        model.geometry_network.policy_delta,
        model.packing_action_encoder,
        model.packing_action_head,
    )
    return all(
        not parameter.requires_grad and bool((parameter.detach() == 0).all().item())
        for module in modules for parameter in module.parameters()
    )
