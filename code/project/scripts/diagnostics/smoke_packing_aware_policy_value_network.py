#!/usr/bin/env python3
"""Run a real-artifact untrained packing-aware forward and rigid-frame invariance smoke."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from dataclasses import replace
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.model.policy_value_input import PolicyValueInputError


def _state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, value in sorted(model.state_dict().items()):
        array = value.detach().cpu().contiguous().numpy()
        digest.update(name.encode())
        digest.update(str(array.dtype).encode())
        digest.update(str(tuple(array.shape)).encode())
        digest.update(array.tobytes())
    return digest.hexdigest()


def _write(project_root: Path, document: dict) -> tuple[str, Path, bool]:
    payload = canonical(document)
    artifact_sha256 = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "packing_policy_value_forward_smokes"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{artifact_sha256}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PolicyValueInputError("content-addressed packing-aware smoke collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return artifact_sha256, output, sha256_file(output) == artifact_sha256


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-seed-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=0)
    parser.add_argument("--device", choices=("auto", "cpu", "cuda"), default="auto")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        _, packing_feature_document = load_content_addressed(
            args.packing_feature_artifact, "packing-policy-value-feature-collection-v1",
        )
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_seed_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            sample_limit=args.sample_limit,
        )
        device_name = "cuda" if args.device == "auto" and torch.cuda.is_available() else args.device
        if device_name == "auto":
            device_name = "cpu"
        if device_name == "cuda" and not torch.cuda.is_available():
            raise PolicyValueInputError("CUDA was requested but is unavailable")
        device = torch.device(device_name)
        torch.manual_seed(20260810)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(20260810)
        batch = collate_packing_policy_value_inputs(samples).to(device)
        model = PackingAwarePolicyValueNetwork().to(device).eval()
        with torch.no_grad():
            output = model(batch)
            rotation = torch.tensor(
                [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
                dtype=batch.base.binder_coordinates.dtype, device=device,
            )
            translation = torch.tensor(
                [17.0, -11.0, 5.0], dtype=batch.base.binder_coordinates.dtype, device=device,
            )
            target_features = batch.base.target_anchor_features.clone()
            target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
            transformed_base = replace(
                batch.base,
                binder_coordinates=batch.base.binder_coordinates @ rotation.T + translation,
                target_anchor_coordinates=batch.base.target_anchor_coordinates @ rotation.T + translation,
                target_anchor_features=target_features,
            )
            transformed_output = model(replace(batch, base=transformed_base))
        probability_sum = output["policy_probability"].flatten(1).sum(dim=-1)
        effective = output["effective_action_mask"]
        if not torch.isfinite(output["policy_logits"]).all() or not torch.isfinite(output["value"]).all():
            raise PolicyValueInputError("packing-aware forward produced non-finite output")
        if not torch.allclose(probability_sum, torch.ones_like(probability_sum), atol=1e-6, rtol=1e-6):
            raise PolicyValueInputError("packing-aware global policy does not normalize to one")
        if torch.count_nonzero(output["policy_probability"].masked_select(~effective)):
            raise PolicyValueInputError("packing-masked actions received nonzero probability")
        policy_error = float((
            output["policy_probability"] - transformed_output["policy_probability"]
        ).abs().max().item())
        value_error = float((output["value"] - transformed_output["value"]).abs().max().item())
        if policy_error > 1e-4 or value_error > 1e-4:
            raise PolicyValueInputError("packing-aware rigid-frame invariance check failed")
        action_counts = effective.flatten(1).sum(dim=-1).detach().cpu().tolist()
        document = {
            "contract": "packing-aware-policy-value-forward-smoke-v1",
            "target_id": packing_feature_document["target_id"],
            "architecture": model.architecture,
            "source_context_artifact_sha256": args.context_artifact.stem,
            "source_verified_context_artifact_sha256": args.verified_context_artifact.stem,
            "source_packing_seed_root_artifact_sha256": args.packing_seed_root_artifact.stem,
            "source_packing_feature_artifact_sha256": args.packing_feature_artifact.stem,
            "source_interaction_field_artifact_sha256": args.field_artifact.stem,
            "sample_count": len(samples),
            "distinct_context_count": len({value.base.context_id for value in samples}),
            "distinct_scaffold_count": len({value.base.scaffold_id for value in samples}),
            "parameter_count": sum(value.numel() for value in model.parameters()),
            "untrained_weight_fingerprint": _state_fingerprint(model),
            "device": str(device),
            "torch_version": torch.__version__,
            "cuda_available": torch.cuda.is_available(),
            "packing_action_feature_shape": list(batch.packing_action_features.shape),
            "packing_state_feature_shape": list(batch.packing_state_features.shape),
            "policy_shape": list(output["policy_probability"].shape),
            "value_shape": list(output["value"].shape),
            "effective_action_count_minimum": min(action_counts),
            "effective_action_count_median": statistics.median(action_counts),
            "effective_action_count_maximum": max(action_counts),
            "policy_probability_sum_minimum": float(probability_sum.min().item()),
            "policy_probability_sum_maximum": float(probability_sum.max().item()),
            "rigid_frame_policy_maximum_absolute_error": policy_error,
            "rigid_frame_value_maximum_absolute_error": value_error,
            "packing_feature_network_fusion_status": "COMPLETE",
            "policy_value_network_called": True,
            "weights_trained": False,
            "training_labels_present": False,
            "production_terminal_evaluator_status": "PENDING",
            "terminal_evaluator_called": False,
            "rl_experience_eligible": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_sha = cache_path = roundtrip = None
        if args.write:
            artifact_sha, cache_path, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
