"""Strict inference provider for promoted multi-generation policy/value checkpoints."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.model.three_class_conditional_policy_value import ThreeClassConditionalPolicyValueNetwork
from foldbindrl.training.checkpoint_promotion import (
    ACTIVE_MCTS_MODEL_POINTER_CONTRACT,
    PROMOTED_MCTS_MODEL_CONTRACT,
)
from foldbindrl.training.mcts_joint_training import (
    FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT,
    MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
    model_state_fingerprint,
)


ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT = "active-policy-value-provider-audit-v1"
ACTIVE_POLICY_VALUE_PROVIDER_ID = "promoted-mcts-policy-value-provider-v1"
VALUE_WARM_START_CHECKPOINT_CONTRACT = "packing-aware-value-warm-start-checkpoint-v1"
V4_NO_ANCHOR_CHECKPOINT_CONTRACT = "generation4-reward-v4-no-anchor-full-network-candidate-checkpoint-v1"
V4_NO_ANCHOR_REWARD_VERSION = "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
V4_JOINT_POLICY_VALUE_V2_CHECKPOINT_CONTRACT = "generation4-reward-v4-no-anchor-joint-policy-value-v2-checkpoint-v1"


class ActivePolicyValueProviderError(ValueError):
    pass


def _read_object(path: Path, label: str) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ActivePolicyValueProviderError(f"cannot read {label}: {error}") from error
    if not isinstance(value, dict):
        raise ActivePolicyValueProviderError(f"{label} must be a JSON object")
    return value


def _validate_checkpoint_metadata(external: dict[str, Any], digest: str) -> None:
    fresh = external.get("contract") == FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT
    promoted = external.get("contract") == MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT
    v4_no_anchor = external.get("contract") == V4_NO_ANCHOR_CHECKPOINT_CONTRACT
    v2 = external.get("contract") == V4_JOINT_POLICY_VALUE_V2_CHECKPOINT_CONTRACT
    if not (fresh or promoted or v4_no_anchor or v2) \
            or external.get("checkpoint_sha256") != digest:
        raise ActivePolicyValueProviderError("active checkpoint metadata contract or hash differs")
    fresh_ok = fresh and int(external.get("generation", -1)) == 0 \
        and external.get("policy_weights_trained") is False \
        and external.get("value_weights_trained") is False \
        and external.get("geometry_trunk_frozen") is False \
        and int(external.get("rl_replay_record_count", -1)) == 0
    promoted_ok = promoted and external.get("policy_weights_trained") is True \
        and external.get("value_weights_trained") is True \
        and external.get("geometry_trunk_frozen") is False \
        and int(external.get("rl_replay_record_count", 0)) >= 1
    v4_ok = v4_no_anchor and external.get("reward_version") == V4_NO_ANCHOR_REWARD_VERSION \
        and external.get("full_network_training") is True \
        and int(external.get("semantic_state_count", 0)) >= 1 \
        and int(external.get("unique_model_input_count", 0)) >= 1 \
        and external.get("model_state_fingerprint")
    v2_ok = v2 and external.get("reward_version") == V4_NO_ANCHOR_REWARD_VERSION \
        and external.get("architecture") == ThreeClassConditionalPolicyValueNetwork.architecture \
        and external.get("failure_stage_classes") == list(ThreeClassConditionalPolicyValueNetwork.failure_stage_classes) \
        and external.get("failure_stage_supervision") is True \
        and external.get("policy_weights_trained") is True \
        and external.get("value_weights_trained") is True \
        and int(external.get("rl_replay_record_count", 0)) >= 1 \
        and external.get("model_state_fingerprint")
    if not (fresh_ok or promoted_ok or v4_ok or v2_ok):
        raise ActivePolicyValueProviderError("active checkpoint training semantics are incomplete")


@dataclass(slots=True)
class ActivePolicyValueProvider:
    model: torch.nn.Module
    metadata: dict[str, Any]
    checkpoint_path: Path
    device: torch.device
    promotion_manifest: dict[str, Any] | None = None

    provider_id = ACTIVE_POLICY_VALUE_PROVIDER_ID

    @classmethod
    def load_checkpoint(
        cls,
        checkpoint: str | Path,
        *,
        device: str | torch.device = "cpu",
        promotion_manifest: dict[str, Any] | None = None,
    ) -> "ActivePolicyValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise ActivePolicyValueProviderError("active checkpoint must be an existing .pt file")
        digest = sha256_file(checkpoint_path)
        if checkpoint_path.stem != digest:
            raise ActivePolicyValueProviderError("active checkpoint filename and content hash differ")
        sidecar = checkpoint_path.with_suffix(".json")
        if sidecar.parent != checkpoint_path.parent or sidecar.stem != digest or not sidecar.is_file():
            raise ActivePolicyValueProviderError("active checkpoint sidecar is missing or unbound")
        external = _read_object(sidecar, "active checkpoint metadata")
        _validate_checkpoint_metadata(external, digest)
        try:
            payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        except (OSError, RuntimeError, TypeError, ValueError) as error:
            raise ActivePolicyValueProviderError(f"cannot load active checkpoint: {error}") from error
        if not isinstance(payload, dict) or set(payload) != {"metadata", "model_state_dict"}:
            raise ActivePolicyValueProviderError("active checkpoint payload inventory differs")
        internal = payload["metadata"]
        if not isinstance(internal, dict) or internal != {
            key: value for key, value in external.items() if key != "checkpoint_sha256"
        }:
            raise ActivePolicyValueProviderError("active checkpoint internal and external metadata differ")
        if external.get("contract") == V4_JOINT_POLICY_VALUE_V2_CHECKPOINT_CONTRACT:
            model = ThreeClassConditionalPolicyValueNetwork()
        else:
            model = PackingAwarePolicyValueNetwork()
        try:
            model.load_state_dict(payload["model_state_dict"], strict=True)
        except RuntimeError as error:
            raise ActivePolicyValueProviderError(f"active checkpoint architecture differs: {error}") from error
        if model_state_fingerprint(model) != external.get("model_state_fingerprint"):
            raise ActivePolicyValueProviderError("active checkpoint model-state fingerprint differs")
        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(
            model=model,
            metadata=external,
            checkpoint_path=checkpoint_path,
            device=resolved_device,
            promotion_manifest=promotion_manifest,
        )

    @classmethod
    def load_active(
        cls,
        project_root: str | Path,
        target_id: str,
        *,
        device: str | torch.device = "cpu",
    ) -> "ActivePolicyValueProvider":
        project = Path(project_root).resolve()
        registry = project / "releases" / "model_registry" / target_id
        pointer_path = registry / "CURRENT.json"
        pointer = _read_object(pointer_path, "active-model pointer")
        if pointer.get("contract") != ACTIVE_MCTS_MODEL_POINTER_CONTRACT \
                or pointer.get("target_id") != target_id \
                or pointer.get("status") != "ACTIVE" \
                or int(pointer.get("generation", -1)) < 0:
            raise ActivePolicyValueProviderError("active-model pointer semantics differ")
        manifest_sha = str(pointer.get("promotion_manifest_sha256", ""))
        manifest_path = registry / f"{manifest_sha}.json"
        if len(manifest_sha) != 64 or not manifest_path.is_file() \
                or sha256_file(manifest_path) != manifest_sha:
            raise ActivePolicyValueProviderError("promotion manifest is missing or hash-mismatched")
        manifest = _read_object(manifest_path, "promotion manifest")
        if manifest.get("contract") != PROMOTED_MCTS_MODEL_CONTRACT \
                or manifest.get("target_id") != target_id \
                or manifest.get("generation") != pointer.get("generation") \
                or manifest.get("checkpoint_sha256") != pointer.get("checkpoint_sha256") \
                or manifest.get("model_state_fingerprint") != pointer.get("model_state_fingerprint") \
                or manifest.get("promotion_status") != "ACTIVE_FOR_NEXT_MCTS_CYCLE":
            raise ActivePolicyValueProviderError("pointer and promotion manifest differ")
        relative = Path(str(manifest.get("checkpoint_relative_path", "")))
        checkpoint = (project / relative).resolve()
        try:
            checkpoint.relative_to(project)
        except ValueError as error:
            raise ActivePolicyValueProviderError("active checkpoint escapes project root") from error
        if checkpoint.stem != manifest.get("checkpoint_sha256"):
            raise ActivePolicyValueProviderError("promotion manifest checkpoint identity differs")
        return cls.load_checkpoint(checkpoint, device=device, promotion_manifest=manifest)

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "policy_source": "LEARNED_POST_BACKUP_MCTS_VISIT_POLICY",
            "policy_weights_trained": True,
            "value_weights_trained": True,
            "learned_policy_ready": True,
            "native_terminal_value_ready": True,
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))


def load_production_policy_value_provider(
    checkpoint: str | Path,
    *,
    device: str | torch.device,
) -> ActivePolicyValueProvider | BootstrapValueProvider:
    path = Path(checkpoint).resolve()
    sidecar = _read_object(path.with_suffix(".json"), "checkpoint metadata")
    contract = sidecar.get("contract")
    if contract in (MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT, FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT, V4_NO_ANCHOR_CHECKPOINT_CONTRACT, V4_JOINT_POLICY_VALUE_V2_CHECKPOINT_CONTRACT):
        return ActivePolicyValueProvider.load_checkpoint(path, device=device)
    if contract == VALUE_WARM_START_CHECKPOINT_CONTRACT:
        return BootstrapValueProvider.load(path, device=device)
    raise ActivePolicyValueProviderError("checkpoint is neither promoted MCTS nor warm-start contract")
