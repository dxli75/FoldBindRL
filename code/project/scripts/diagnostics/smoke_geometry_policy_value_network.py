#!/usr/bin/env python3
"""Run an untrained real-data forward/invariance smoke; never emit RL experience."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from dataclasses import replace
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.geometry_policy_value import (
    GeometryAwarePolicyValueNetwork, GeometryPolicyValueConfig,
)
from foldbindrl.model.policy_value_batch import (
    collate_policy_value_inputs, load_real_policy_value_samples,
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
    root = project_root.resolve() / "cache" / "policy_value_forward_smokes"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{artifact_sha256}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PolicyValueInputError("content-addressed forward-smoke collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return artifact_sha256, output, sha256_file(output) == artifact_sha256


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--input-manifest", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=32)
    parser.add_argument("--device", choices=("auto", "cpu", "cuda"), default="auto")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        manifest_path, input_manifest = load_content_addressed(
            args.input_manifest, "policy-value-input-manifest-v1",
        )
        if input_manifest.get("source_context_artifact_sha256") != args.context_artifact.stem \
                or input_manifest.get("source_seed_root_artifact_sha256") != args.seed_root_artifact.stem \
                or input_manifest.get("source_interaction_field_artifact_sha256") != args.field_artifact.stem:
            raise PolicyValueInputError("Stage 9N input manifest provenance differs from supplied artifacts")
        samples = load_real_policy_value_samples(
            context_artifact=args.context_artifact, seed_root_artifact=args.seed_root_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            sample_limit=args.sample_limit,
        )
        expected = [
            (str(item["root_id"]), str(item["context_id"]), str(item["input_fingerprint"]))
            for item in input_manifest["samples"][:len(samples)]
        ]
        observed = [(item.root_id, item.context_id, item.encoded.input_fingerprint) for item in samples]
        if observed != expected:
            raise PolicyValueInputError("reconstructed real samples differ from Stage 9N manifest")
        device_name = "cuda" if args.device == "auto" and torch.cuda.is_available() else args.device
        if device_name == "auto":
            device_name = "cpu"
        if device_name == "cuda" and not torch.cuda.is_available():
            raise PolicyValueInputError("CUDA was requested but is unavailable")
        device = torch.device(device_name)
        torch.manual_seed(20260810)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(20260810)
        batch = collate_policy_value_inputs(samples).to(device)
        config = GeometryPolicyValueConfig()
        model = GeometryAwarePolicyValueNetwork(config).to(device).eval()
        with torch.no_grad():
            output = model(batch)
            rotation = torch.tensor(
                [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
                dtype=batch.binder_coordinates.dtype, device=device,
            )
            translation = torch.tensor([17.0, -11.0, 5.0], dtype=batch.binder_coordinates.dtype, device=device)
            target_features = batch.target_anchor_features.clone()
            target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
            transformed_batch = replace(
                batch,
                binder_coordinates=batch.binder_coordinates @ rotation.T + translation,
                target_anchor_coordinates=batch.target_anchor_coordinates @ rotation.T + translation,
                target_anchor_features=target_features,
            )
            transformed_output = model(transformed_batch)
        policy_sum = output["policy_probability"].flatten(1).sum(dim=-1)
        if not torch.isfinite(output["policy_logits"]).all() or not torch.isfinite(output["value"]).all():
            raise PolicyValueInputError("policy-value forward produced non-finite output")
        if not torch.allclose(policy_sum, torch.ones_like(policy_sum), atol=1e-6, rtol=1e-6):
            raise PolicyValueInputError("global Lx20 policy does not normalize to one")
        if torch.count_nonzero(output["policy_probability"].masked_select(~batch.state_action_mask)):
            raise PolicyValueInputError("masked policy actions received nonzero probability")
        policy_invariance_error = float((
            output["policy_probability"] - transformed_output["policy_probability"]
        ).abs().max().item())
        value_invariance_error = float((output["value"] - transformed_output["value"]).abs().max().item())
        if policy_invariance_error > 1e-4 or value_invariance_error > 1e-4:
            raise PolicyValueInputError("shared rigid-frame invariance check failed")
        document = {
            "contract": "geometry-aware-policy-value-forward-smoke-v1",
            "target_id": input_manifest["target_id"],
            "architecture": model.architecture,
            "source_input_manifest_sha256": manifest_path.stem,
            "sample_count": len(samples),
            "model_config": {
                "model_dimension": config.model_dimension,
                "attention_heads": config.attention_heads,
                "layer_count": config.layer_count,
                "radial_basis_count": config.radial_basis_count,
                "maximum_distance": config.maximum_distance,
            },
            "parameter_count": sum(value.numel() for value in model.parameters()),
            "untrained_weight_fingerprint": _state_fingerprint(model),
            "device": str(device), "torch_version": torch.__version__,
            "cuda_available": torch.cuda.is_available(),
            "binder_shape": list(batch.binder_features.shape),
            "target_anchor_shape": list(batch.target_anchor_features.shape),
            "policy_shape": list(output["policy_probability"].shape),
            "value_shape": list(output["value"].shape),
            "policy_probability_sum_minimum": float(policy_sum.min().item()),
            "policy_probability_sum_maximum": float(policy_sum.max().item()),
            "value_minimum": float(output["value"].min().item()),
            "value_maximum": float(output["value"].max().item()),
            "rigid_frame_policy_maximum_absolute_error": policy_invariance_error,
            "rigid_frame_value_maximum_absolute_error": value_invariance_error,
            "policy_semantics": "GLOBAL_MASKED_DISTRIBUTION_OVER_Lx20_ACTIONS",
            "value_semantics": "UNTRAINED_SCALAR_FORWARD_ONLY",
            "weights_trained": False, "training_labels_present": False,
            "terminal_evaluator_called": False, "rl_experience_eligible": False,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
