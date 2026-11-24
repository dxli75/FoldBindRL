"""Strict loader for a value-warm-start checkpoint with a fixed opportunity policy."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import torch

from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.value_warm_start import (
    ValueWarmStartError,
    policy_residuals_are_exactly_zero,
    zero_and_freeze_policy_residuals,
)


VALUE_WARM_START_CHECKPOINT_CONTRACT = "packing-aware-value-warm-start-checkpoint-v1"
BOOTSTRAP_VALUE_PROVIDER_ID = "value-warm-start-fixed-opportunity-bootstrap-provider-v1"


def model_state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode())
        digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def _read_metadata(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueWarmStartError(f"cannot read checkpoint metadata: {error}") from error
    if not isinstance(value, dict):
        raise ValueWarmStartError("checkpoint metadata must be an object")
    return value


@dataclass(slots=True)
class BootstrapValueProvider:
    """Inference-only value model; policy remains the immutable opportunity prior."""

    model: PackingAwarePolicyValueNetwork
    metadata: dict[str, Any]
    checkpoint_path: Path
    device: torch.device

    provider_id = BOOTSTRAP_VALUE_PROVIDER_ID

    @classmethod
    def load(
        cls,
        checkpoint: str | Path,
        *,
        metadata: str | Path | None = None,
        device: str | torch.device = "cpu",
    ) -> "BootstrapValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise ValueWarmStartError("value checkpoint must be an existing .pt file")
        digest = sha256_file(checkpoint_path)
        if checkpoint_path.stem != digest:
            raise ValueWarmStartError("checkpoint filename and content SHA256 differ")
        metadata_path = Path(metadata).resolve() if metadata else checkpoint_path.with_suffix(".json")
        if metadata_path.parent != checkpoint_path.parent or metadata_path.stem != digest:
            raise ValueWarmStartError("checkpoint metadata is not hash-bound to checkpoint")
        external = _read_metadata(metadata_path)
        if external.get("contract") != VALUE_WARM_START_CHECKPOINT_CONTRACT \
                or external.get("checkpoint_sha256") != digest:
            raise ValueWarmStartError("checkpoint metadata contract or SHA256 differs")
        if external.get("value_weights_trained") is not True \
                or external.get("policy_weights_trained") is not False \
                or external.get("policy_source") != "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR" \
                or int(external.get("rl_replay_record_count", -1)) != 0:
            raise ValueWarmStartError("checkpoint readiness semantics differ from value warm start")

        try:
            payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        except (OSError, RuntimeError, TypeError, ValueError) as error:
            raise ValueWarmStartError(f"cannot load value checkpoint: {error}") from error
        if not isinstance(payload, dict) or set(payload) != {"metadata", "model_state_dict"}:
            raise ValueWarmStartError("checkpoint payload keys differ from contract")
        internal = payload["metadata"]
        if not isinstance(internal, dict) or internal != {
            key: value for key, value in external.items() if key != "checkpoint_sha256"
        }:
            raise ValueWarmStartError("internal and external checkpoint metadata differ")
        if not isinstance(payload["model_state_dict"], dict):
            raise ValueWarmStartError("checkpoint model state is invalid")

        model = PackingAwarePolicyValueNetwork()
        zero_and_freeze_policy_residuals(model)
        try:
            model.load_state_dict(payload["model_state_dict"], strict=True)
        except RuntimeError as error:
            raise ValueWarmStartError(f"checkpoint architecture differs: {error}") from error
        if not policy_residuals_are_exactly_zero(model):
            raise ValueWarmStartError("loaded policy residual is not exactly zero and frozen")
        observed = model_state_fingerprint(model)
        if observed != external.get("model_state_fingerprint"):
            raise ValueWarmStartError("loaded model-state fingerprint differs")
        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(model=model, metadata=external, checkpoint_path=checkpoint_path, device=resolved_device)

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "value_weights_trained": True,
            "policy_weights_trained": False,
            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",
            "bootstrap_puct_value_ready": True,
            "native_terminal_backup_ready": False,
            "rl_experience_eligible": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))
