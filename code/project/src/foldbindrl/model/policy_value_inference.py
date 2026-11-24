"""Strict neural inference boundary: untrained outputs are observable but never actionable."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from typing import Sequence

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.geometry_policy_value import GeometryAwarePolicyValueNetwork
from foldbindrl.model.policy_value_batch import (
    PolicyValueSample, collate_policy_value_inputs,
)
from foldbindrl.model.policy_value_input import (
    AMINO_ACID_ORDER, PolicyValueInput, PolicyValueInputError,
)


def _array_digest(value: np.ndarray) -> str:
    contiguous = np.ascontiguousarray(value)
    header = canonical({"dtype": contiguous.dtype.str, "shape": list(contiguous.shape)})
    return hashlib.sha256(header + contiguous.tobytes(order="C")).hexdigest()


def model_state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, value in sorted(model.state_dict().items()):
        array = value.detach().cpu().contiguous().numpy()
        digest.update(name.encode())
        digest.update(str(array.dtype).encode())
        digest.update(str(tuple(array.shape)).encode())
        digest.update(array.tobytes())
    return digest.hexdigest()


def restate_policy_value_input(
    base: PolicyValueInput, *, sequence: str, mutation_history: Sequence[object],
    remaining_budget: int, initial_budget: int,
) -> PolicyValueInput:
    length = base.binder_features.shape[0]
    if len(sequence) != length or any(value not in AMINO_ACID_ORDER for value in sequence):
        raise PolicyValueInputError("dynamic MCTS sequence is non-canonical or length-mismatched")
    if initial_budget < 1 or remaining_budget < 0 or remaining_budget > initial_budget:
        raise PolicyValueInputError("dynamic MCTS budget is invalid")
    binder = base.binder_features.copy()
    parent_block = binder[:, 20:40]
    if not np.allclose(parent_block.sum(axis=1), 1.0):
        raise PolicyValueInputError("parent one-hot block is invalid")
    parent_columns = parent_block.argmax(axis=1)
    binder[:, :20] = 0.0
    actions = base.legal_action_mask.copy()
    for index, amino_acid in enumerate(sequence):
        column = AMINO_ACID_ORDER.index(amino_acid)
        if not actions[index, column]:
            raise PolicyValueInputError("dynamic sequence violates the hard legal mask")
        binder[index, column] = 1.0
        binder[index, 46] = float(column != int(parent_columns[index]))
        actions[index, column] = False
    state = np.asarray([
        remaining_budget / initial_budget,
        min(1.0, len(mutation_history) / initial_budget),
    ], dtype=np.float32)
    arrays = {
        "binder_features": binder,
        "binder_coordinates": base.binder_coordinates,
        "target_anchor_features": base.target_anchor_features,
        "target_anchor_coordinates": base.target_anchor_coordinates,
        "interaction_opportunity": base.interaction_opportunity,
        "legal_action_mask": base.legal_action_mask,
        "state_action_mask": actions,
        "pose_features": base.pose_features,
        "state_features": state,
        "binder_valid_mask": base.binder_valid_mask,
        "target_anchor_valid_mask": base.target_anchor_valid_mask,
    }
    identity = {
        "contract": "dynamic-policy-value-input-v1",
        "base_input_fingerprint": base.input_fingerprint,
        "array_digests": {name: _array_digest(value) for name, value in arrays.items()},
    }
    fingerprint = hashlib.sha256(canonical(identity)).hexdigest()
    return PolicyValueInput(**arrays, input_fingerprint=fingerprint)


@dataclass(frozen=True, slots=True)
class ShadowInferenceResult:
    policy_probability: np.ndarray
    value: np.ndarray
    dynamic_input_fingerprints: tuple[str, ...]
    model_state_fingerprint: str
    provider_readiness: str
    usable_for_puct_selection: bool
    usable_for_value_backup: bool
    usable_for_rl_replay: bool


class UntrainedShadowPolicyValueProvider:
    """Runs real batched inference while structurally forbidding search/training use."""

    provider_id = "untrained-policy-value-shadow-provider-v1"
    provider_readiness = "UNTRAINED_SHADOW_ONLY"
    usable_for_puct_selection = False
    usable_for_value_backup = False
    usable_for_rl_replay = False

    def __init__(self, model: GeometryAwarePolicyValueNetwork, device: torch.device | str) -> None:
        self.model = model.to(device).eval()
        self.device = torch.device(device)
        if any(parameter.requires_grad is False for parameter in self.model.parameters()):
            raise PolicyValueInputError("shadow model unexpectedly contains frozen trainable parameters")

    def evaluate(self, samples: Sequence[PolicyValueSample]) -> ShadowInferenceResult:
        if not samples:
            raise PolicyValueInputError("shadow inference batch is empty")
        batch = collate_policy_value_inputs(samples).to(self.device)
        with torch.no_grad():
            output = self.model(batch)
        probability = output["policy_probability"].detach().cpu().numpy()
        value = output["value"].detach().cpu().numpy()
        if not np.isfinite(probability).all() or not np.isfinite(value).all():
            raise PolicyValueInputError("shadow inference produced non-finite output")
        if not np.allclose(probability.reshape(len(samples), -1).sum(axis=1), 1.0, atol=1e-6):
            raise PolicyValueInputError("shadow policy does not normalize globally")
        return ShadowInferenceResult(
            probability, value,
            tuple(sample.encoded.input_fingerprint for sample in samples),
            model_state_fingerprint(self.model), self.provider_readiness,
            self.usable_for_puct_selection, self.usable_for_value_backup,
            self.usable_for_rl_replay,
        )

    @classmethod
    def readiness_document(cls) -> dict[str, object]:
        return {
            "provider_id": cls.provider_id,
            "provider_readiness": cls.provider_readiness,
            "weights_trained": False,
            "checkpoint_loaded": False,
            "usable_for_puct_selection": cls.usable_for_puct_selection,
            "usable_for_value_backup": cls.usable_for_value_backup,
            "usable_for_rl_replay": cls.usable_for_rl_replay,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
