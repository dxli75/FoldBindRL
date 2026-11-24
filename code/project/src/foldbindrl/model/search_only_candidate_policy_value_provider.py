from __future__ import annotations

from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
from typing import Any

import torch

from .packing_aware_policy_value import PackingAwarePolicyValueNetwork


SEARCH_ONLY_CANDIDATE_PROVIDER_ID = "validated-search-only-candidate-policy-value-provider-v1"
SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT = "validated-search-only-candidate-authority-v1"
PACKING_ACTION_WARMUP_CANDIDATE_CONTRACT = "packing-action-geometry-sgd-warmup-candidate-v1"


class SearchOnlyCandidateProviderError(RuntimeError):
    pass


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _canonical_bytes(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        + "\n"
    ).encode("utf-8")


def candidate_model_state_fingerprint(state: dict[str, torch.Tensor]) -> str:
    h = hashlib.sha256()
    for name in sorted(state):
        tensor = state[name]
        if not torch.is_tensor(tensor):
            raise SearchOnlyCandidateProviderError(
                f"candidate state entry is not a tensor: {name}"
            )
        tensor = tensor.detach().cpu().contiguous()
        h.update(name.encode("utf-8")); h.update(b"\0")
        h.update(str(tensor.dtype).encode("utf-8")); h.update(b"\0")
        h.update(json.dumps(list(tensor.shape)).encode("utf-8")); h.update(b"\0")
        h.update(tensor.numpy().tobytes(order="C")); h.update(b"\0")
    return h.hexdigest()


def _read_authority(path: Path) -> dict[str, Any]:
    if not path.is_file() or path.suffix != ".json":
        raise SearchOnlyCandidateProviderError(
            "candidate authority must be an existing .json file"
        )
    authority = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(authority, dict):
        raise SearchOnlyCandidateProviderError(
            "candidate authority is not a JSON object"
        )
    observed = hashlib.sha256(_canonical_bytes(authority)).hexdigest()
    if path.stem != observed:
        raise SearchOnlyCandidateProviderError(
            "candidate authority filename and canonical content SHA256 differ"
        )
    return authority


@dataclass(slots=True)
class SearchOnlyCandidatePolicyValueProvider:
    model: PackingAwarePolicyValueNetwork
    authority: dict[str, Any]
    checkpoint_path: Path
    authority_path: Path
    device: torch.device

    provider_id = SEARCH_ONLY_CANDIDATE_PROVIDER_ID

    @classmethod
    def load(
        cls,
        checkpoint: str | Path,
        *,
        authority: str | Path,
        device: str | torch.device = "cpu",
    ) -> "SearchOnlyCandidatePolicyValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        authority_path = Path(authority).resolve()

        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint must be an existing .pt file"
            )
        checkpoint_sha = _sha256_file(checkpoint_path)
        if checkpoint_path.stem != checkpoint_sha:
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint filename and content SHA256 differ"
            )

        authority_object = _read_authority(authority_path)
        if (
            authority_object.get("contract") != SEARCH_ONLY_CANDIDATE_AUTHORITY_CONTRACT
            or authority_object.get("candidate_checkpoint_sha256") != checkpoint_sha
            or authority_object.get("search_only") is not True
            or authority_object.get("production_mcts_eligible") is not False
            or authority_object.get("production_rl_training_eligible") is not False
            or authority_object.get("promotion_eligible") is not False
        ):
            raise SearchOnlyCandidateProviderError(
                "candidate search-only authority semantics differ"
            )

        payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        if not isinstance(payload, dict):
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint payload is not a dictionary"
            )
        if payload.get("contract") != PACKING_ACTION_WARMUP_CANDIDATE_CONTRACT:
            raise SearchOnlyCandidateProviderError(
                "candidate checkpoint contract differs"
            )
        if (
            payload.get("parent_checkpoint_sha256")
            != authority_object.get("parent_active_checkpoint_sha256")
        ):
            raise SearchOnlyCandidateProviderError(
                "candidate parent checkpoint and authority differ"
            )

        state = payload.get("model_state_dict")
        if not isinstance(state, dict):
            raise SearchOnlyCandidateProviderError("candidate model state is missing")
        observed_fp = candidate_model_state_fingerprint(state)
        if observed_fp != authority_object.get("candidate_model_state_fingerprint"):
            raise SearchOnlyCandidateProviderError(
                "candidate model-state fingerprint and authority differ"
            )

        model = PackingAwarePolicyValueNetwork()
        model.load_state_dict(state, strict=True)
        loaded_fp = candidate_model_state_fingerprint(model.state_dict())
        if loaded_fp != observed_fp:
            raise SearchOnlyCandidateProviderError(
                "loaded candidate model-state fingerprint differs"
            )

        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(
            model=model,
            authority=authority_object,
            checkpoint_path=checkpoint_path,
            authority_path=authority_path,
            device=resolved_device,
        )

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "learned_policy_ready": True,
            "search_only_candidate": True,
            "search_only_mcts_closure_eligible": True,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "promotion_eligible": False,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))


def load_search_only_candidate_policy_value_provider(
    checkpoint: str | Path,
    *,
    authority: str | Path,
    device: str | torch.device = "cpu",
) -> SearchOnlyCandidatePolicyValueProvider:
    return SearchOnlyCandidatePolicyValueProvider.load(
        checkpoint,
        authority=authority,
        device=device,
    )
