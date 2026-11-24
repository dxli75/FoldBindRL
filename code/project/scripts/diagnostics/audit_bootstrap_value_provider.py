#!/usr/bin/env python3
"""Audit checkpoint identity and reproduce validation inference on the requested GPU."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.value_warm_start import VALUE_WARM_START_DATASET_CONTRACT, ValueWarmStartError


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "bootstrap_value_provider_audits"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ValueWarmStartError("content-addressed bootstrap audit collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--sample-limit", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise ValueWarmStartError("exactly the requested physical GPU must be visible")
        device = torch.device("cuda:0")
        provider = BootstrapValueProvider.load(args.checkpoint, device=device)
        dataset_path, dataset = load_content_addressed(args.dataset, VALUE_WARM_START_DATASET_CONTRACT)
        if provider.metadata.get("source_dataset_sha256") != dataset_path.stem \
                or provider.metadata.get("target_id") != dataset.get("target_id"):
            raise ValueWarmStartError("checkpoint and value dataset provenance differ")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        rows = [value for value in dataset["records"] if value["split"] == "VALIDATION"]
        if args.sample_limit > 0:
            rows = rows[:args.sample_limit]
        if not rows or any(str(value["root_id"]) not in sample_by_root for value in rows):
            raise ValueWarmStartError("validation roots and tensorized samples differ")
        batch = collate_packing_policy_value_inputs(
            [sample_by_root[str(value["root_id"])] for value in rows]
        )
        output = provider.predict(batch)
        probability = output["policy_probability"]
        effective = output["effective_action_mask"]
        values = output["value"]
        if not torch.isfinite(probability).all() or not torch.isfinite(values).all():
            raise ValueWarmStartError("bootstrap provider produced non-finite output")
        sums = probability.flatten(1).sum(-1)
        if not torch.allclose(sums, torch.ones_like(sums), atol=1e-6, rtol=1e-6) \
                or torch.count_nonzero(probability.masked_select(~effective)):
            raise ValueWarmStartError("bootstrap policy normalization or mask audit failed")
        base = batch.to(device).base
        floor = provider.model.geometry_network.config.opportunity_prior_floor
        expected_logits = torch.log(base.interaction_opportunity.clamp_min(0.0) + floor)
        expected_logits = expected_logits.masked_fill(~effective, -1e9)
        expected = torch.softmax(expected_logits.flatten(1), dim=-1)
        expected = expected * effective.flatten(1).to(expected.dtype)
        expected = expected / expected.sum(-1, keepdim=True).clamp_min(1e-12)
        expected = expected.view_as(probability)
        prior_error = float((probability - expected).abs().max().item())
        if prior_error > 1e-7:
            raise ValueWarmStartError("policy differs from fixed target-conditioned opportunity prior")
        target = torch.tensor([float(value["value_target"]) for value in rows], device=device)
        validation_mae = float((values - target).abs().mean().item())
        if args.sample_limit == 0 and abs(validation_mae - float(provider.metadata["validation_mae"])) > 1e-6:
            raise ValueWarmStartError("reproduced validation MAE differs from checkpoint metadata")
        document = {
            "contract": "bootstrap-value-provider-audit-v1",
            "target_id": dataset["target_id"],
            "provider_id": provider.provider_id,
            "checkpoint_sha256": provider.checkpoint_path.stem,
            "source_dataset_sha256": dataset_path.stem,
            "model_state_fingerprint": provider.metadata["model_state_fingerprint"],
            "physical_gpu_id": args.physical_gpu_id,
            "device": str(device),
            "sample_count": len(rows),
            "value_minimum": float(values.min().item()),
            "value_maximum": float(values.max().item()),
            "validation_mae_reproduced": validation_mae,
            "policy_prior_maximum_absolute_error": prior_error,
            "policy_probability_sum_minimum": float(sums.min().item()),
            "policy_probability_sum_maximum": float(sums.max().item()),
            "checkpoint_hash_verified": True,
            "model_state_fingerprint_verified": True,
            "policy_residual_zero_verified": True,
            "fixed_opportunity_policy_verified": True,
            "bootstrap_puct_value_ready": True,
            "production_mcts_runner_status": "PENDING_SEARCH_PATH_INTEGRATION",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ValueWarmStartError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
