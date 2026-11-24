#!/usr/bin/env python3
"""GPU value-only warm start; neural policy residuals remain zero and frozen."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork, collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.value_warm_start import (
    VALUE_WARM_START_DATASET_CONTRACT, ValueWarmStartError,
    policy_residuals_are_exactly_zero, zero_and_freeze_policy_residuals,
)


def _state_fingerprint(model):
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode()); digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--epochs", type=int, default=50)
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise ValueWarmStartError("exactly one requested physical GPU must be visible")
        dataset_path, dataset = load_content_addressed(args.dataset, VALUE_WARM_START_DATASET_CONTRACT)
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        if set(sample_by_root) != {str(value["root_id"]) for value in dataset["records"]}:
            raise ValueWarmStartError("tensorized samples and value labels differ")
        seed = int(dataset["config"]["seed"]); random.seed(seed); torch.manual_seed(seed)
        torch.cuda.manual_seed_all(seed); device = torch.device("cuda:0")
        model = PackingAwarePolicyValueNetwork().to(device)
        frozen = zero_and_freeze_policy_residuals(model)
        trainable = [value for value in model.parameters() if value.requires_grad]
        optimizer = torch.optim.AdamW(
            trainable, lr=float(dataset["config"]["learning_rate"]),
            weight_decay=float(dataset["config"]["weight_decay"]),
        )
        records_by_split = {
            split: [value for value in dataset["records"] if value["split"] == split]
            for split in ("TRAIN", "VALIDATION")
        }
        negative = sum(value["value_target"] == -1.0 for value in records_by_split["TRAIN"])
        positive = len(records_by_split["TRAIN"]) - negative
        weights = {-1.0: len(records_by_split["TRAIN"]) / max(1, 2 * negative),
                   1.0: len(records_by_split["TRAIN"]) / max(1, 2 * positive)}
        batch_size = args.batch_size; history = []
        for epoch in range(args.epochs):
            model.train(); rows = list(records_by_split["TRAIN"])
            random.Random(seed + epoch).shuffle(rows); losses = []
            for start in range(0, len(rows), batch_size):
                batch_rows = rows[start:start + batch_size]
                batch = collate_packing_policy_value_inputs(
                    [sample_by_root[value["root_id"]] for value in batch_rows]
                ).to(device)
                target = torch.tensor([value["value_target"] for value in batch_rows], device=device)
                sample_weight = torch.tensor([
                    weights[-1.0] if value["value_target"] == -1.0 else weights[1.0]
                    for value in batch_rows
                ], device=device)
                prediction = model(batch)["value"]
                loss = (F.smooth_l1_loss(prediction, target, reduction="none") * sample_weight).mean()
                optimizer.zero_grad(set_to_none=True); loss.backward()
                torch.nn.utils.clip_grad_norm_(trainable, 1.0); optimizer.step()
                losses.append(float(loss.detach().cpu()))
            history.append(sum(losses) / len(losses))
        model.eval(); validation_errors = []
        with torch.no_grad():
            for start in range(0, len(records_by_split["VALIDATION"]), batch_size):
                rows = records_by_split["VALIDATION"][start:start + batch_size]
                batch = collate_packing_policy_value_inputs(
                    [sample_by_root[value["root_id"]] for value in rows]
                ).to(device)
                prediction = model(batch)["value"].cpu().tolist()
                validation_errors.extend(abs(float(pred) - float(row["value_target"])) for pred, row in zip(prediction, rows, strict=True))
        if not policy_residuals_are_exactly_zero(model):
            raise ValueWarmStartError("policy residual changed during value-only training")
        metadata = {
            "contract": "packing-aware-value-warm-start-checkpoint-v1",
            "target_id": dataset["target_id"], "source_dataset_sha256": dataset_path.stem,
            "physical_gpu_id": args.physical_gpu_id, "epoch_count": args.epochs,
            "batch_size": batch_size, "seed": seed,
            "initial_training_loss": history[0], "final_training_loss": history[-1],
            "validation_mae": sum(validation_errors) / len(validation_errors),
            "model_state_fingerprint": _state_fingerprint(model),
            "frozen_policy_parameter_names": list(frozen),
            "value_weights_trained": True, "policy_weights_trained": False,
            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",
            "rl_replay_record_count": 0, "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        checkpoint_path = metadata_path = None
        if args.write:
            root = args.project_root.resolve() / "checkpoints" / "value_warm_start"
            root.mkdir(parents=True, exist_ok=True)
            temporary = root / f"checkpoint.tmp.{os.getpid()}.pt"
            torch.save({"metadata": metadata, "model_state_dict": {k: v.detach().cpu() for k, v in model.state_dict().items()}}, temporary)
            digest = sha256_file(temporary); checkpoint_path = root / f"{digest}.pt"
            if checkpoint_path.exists(): temporary.unlink()
            else: os.replace(temporary, checkpoint_path)
            metadata = {**metadata, "checkpoint_sha256": digest}
            payload = canonical(metadata); metadata_path = root / f"{digest}.json"
            if not metadata_path.exists(): metadata_path.write_bytes(payload)
        print(json.dumps({"status": "PASS", **metadata,
            "checkpoint_path": str(checkpoint_path) if checkpoint_path else None,
            "metadata_path": str(metadata_path) if metadata_path else None,
            "policy_residual_zero_verified": True,
        }, sort_keys=True)); return 0
    except (ValueWarmStartError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
