#!/usr/bin/env python3
import argparse
import hashlib
import importlib.util
import json
import os
import random
from pathlib import Path

import numpy as np
import torch


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


def sha(path: Path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def tensor_digest(parameters):
    digest = hashlib.sha256()
    for name, parameter in parameters:
        digest.update(name.encode())
        digest.update(parameter.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def value_parameter(name: str):
    return name.startswith("geometry_network.value_head.") or name.startswith("packing_value_head.")


def metrics(original, model, rows, samples, device, batch_size):
    model.eval()
    prediction = []
    truth = []
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            part = rows[start:start + batch_size]
            batch = original.collate_packing_policy_value_inputs([
                samples[str(row["training_sample_id"])] for row in part
            ]).to(device)
            output = model(batch)
            prediction.extend(float(x) for x in output["value"].reshape(-1).cpu())
            truth.extend(float(row["value_target"]) for row in part)
    prediction = np.asarray(prediction, dtype=np.float64)
    truth = np.asarray(truth, dtype=np.float64)
    failures = truth == -1.0
    passes = ~failures
    variance = float(np.var(prediction))
    slope = float(np.cov(prediction, truth, bias=True)[0, 1] / variance) if variance > 0 else None
    intercept = float(truth.mean() - slope * prediction.mean()) if slope is not None else None
    return {
        "pair_count": len(rows),
        "prediction_mean": float(prediction.mean()),
        "prediction_std": float(prediction.std()),
        "prediction_minimum": float(prediction.min()),
        "prediction_maximum": float(prediction.max()),
        "target_mean": float(truth.mean()),
        "target_std": float(truth.std()),
        "mae": float(np.mean(np.abs(prediction - truth))),
        "rmse": float(np.sqrt(np.mean((prediction - truth) ** 2))),
        "pearson": original.correlation(prediction, truth),
        "spearman": original.correlation(prediction, truth, ranked=True),
        "calibration_truth_on_prediction_slope": slope,
        "calibration_truth_on_prediction_intercept": intercept,
        "failure_prediction_mean": float(prediction[failures].mean()),
        "reward_ready_prediction_mean": float(prediction[passes].mean()),
        "class_mean_separation": float(prediction[passes].mean() - prediction[failures].mean()),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, required=True)
    parser.add_argument("--tensor-authority", type=Path, required=True)
    parser.add_argument("--parent-checkpoint", type=Path, required=True)
    parser.add_argument("--gpu", default="0")
    parser.add_argument("--epochs", type=int, default=40)
    parser.add_argument("--batch-size", type=int, default=32)
    parser.add_argument("--learning-rate", type=float, default=2e-4)
    parser.add_argument("--gradient-clip", type=float, default=5.0)
    parser.add_argument("--result", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    original = load_module(
        project / "scripts/run/train_generation4_reward_v4_no_anchor_full_network.py",
        "v4_original_trainer",
    )
    if sha(args.dataset) != args.dataset.stem or sha(args.tensor_authority) != args.tensor_authority.stem:
        raise RuntimeError("semantic artifacts are not content addressed")
    if sha(args.parent_checkpoint) != args.parent_checkpoint.stem:
        raise RuntimeError("R44 checkpoint is not content addressed")
    dataset, authority, samples, digests, conflicts = original.prepare(args.dataset, args.tensor_authority)
    rows, samples = original.collapse_model_input_equivalence(dataset["records"], samples, digests)
    if len(rows) != 348 or len(rows) != len(samples) or conflicts:
        raise RuntimeError("audited semantic population differs")
    failure_count = sum(float(row["value_target"]) == -1.0 for row in rows)
    pass_count = len(rows) - failure_count
    if (failure_count, pass_count) != (128, 220):
        raise RuntimeError("audited terminal class population differs")
    device = torch.device("cuda:" + args.gpu)
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA unavailable")
    seed = 20260830
    torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
    candidate_payload = torch.load(args.parent_checkpoint, map_location="cpu", weights_only=False)
    candidate_state = candidate_payload.get("model_state_dict")
    candidate_metadata = candidate_payload.get("metadata") or {}
    architecture_parent_sha = candidate_metadata.get("parent_checkpoint_sha256")
    architecture_parent = project / "checkpoints/mcts_policy_value" / (str(architecture_parent_sha) + ".pt")
    if not candidate_state or not architecture_parent.is_file() or sha(architecture_parent) != architecture_parent_sha:
        raise RuntimeError("R44 candidate architecture parent unresolved")
    model = original.load_production_policy_value_provider(architecture_parent, device=device).model
    incompatible = model.load_state_dict(candidate_state, strict=True)
    if incompatible.missing_keys or incompatible.unexpected_keys:
        raise RuntimeError("R44 candidate state is not architecture-exact")
    value_named = [(name, parameter) for name, parameter in model.named_parameters() if value_parameter(name)]
    frozen_named = [(name, parameter) for name, parameter in model.named_parameters() if not value_parameter(name)]
    if not value_named or not frozen_named:
        raise RuntimeError("Value/frozen parameter partition unresolved")
    for name, parameter in model.named_parameters():
        parameter.requires_grad = value_parameter(name)
    frozen_before = tensor_digest(frozen_named)
    value_before = tensor_digest(value_named)
    before = metrics(original, model, rows, samples, device, args.batch_size)
    optimizer = torch.optim.AdamW(
        [parameter for _, parameter in value_named],
        lr=args.learning_rate,
        weight_decay=1e-4,
    )
    history = []
    optimizer_steps = 0
    for epoch in range(1, args.epochs + 1):
        order = list(range(len(rows)))
        random.Random(seed + epoch).shuffle(order)
        losses = []
        gradients = []
        for start in range(0, len(order), args.batch_size):
            part = [rows[index] for index in order[start:start + args.batch_size]]
            model.train(); optimizer.zero_grad(set_to_none=True)
            batch = original.collate_packing_policy_value_inputs([
                samples[str(row["training_sample_id"])] for row in part
            ]).to(device)
            output = model(batch)
            target = torch.tensor([float(row["value_target"]) for row in part], device=device)
            loss = torch.mean((output["value"] - target).square())
            loss.backward()
            norm = float(torch.nn.utils.clip_grad_norm_([p for _, p in value_named], args.gradient_clip))
            if not np.isfinite(norm):
                raise RuntimeError("nonfinite Value gradient")
            optimizer.step(); optimizer_steps += 1
            losses.append(float(loss.detach())); gradients.append(norm)
        epoch_metrics = metrics(original, model, rows, samples, device, args.batch_size)
        history.append({
            "epoch": epoch,
            "optimizer_step_count": optimizer_steps,
            "natural_value_mse_mean": float(np.mean(losses)),
            "gradient_norm_preclip_mean": float(np.mean(gradients)),
            "gradient_norm_preclip_maximum": float(np.max(gradients)),
            "prediction_mean": epoch_metrics["prediction_mean"],
            "prediction_std": epoch_metrics["prediction_std"],
            "rmse": epoch_metrics["rmse"],
            "spearman": epoch_metrics["spearman"],
            "class_mean_separation": epoch_metrics["class_mean_separation"],
        })
    after = metrics(original, model, rows, samples, device, args.batch_size)
    frozen_after = tensor_digest(frozen_named)
    value_after = tensor_digest(value_named)
    if frozen_after != frozen_before:
        raise RuntimeError("frozen Policy/shared parameters changed")
    if value_after == value_before:
        raise RuntimeError("Value parameters unchanged")
    metadata = {
        "contract": "generation4-reward-v4-no-anchor-natural-value-head-calibration-v1",
        "reward_version": dataset["reward_version"],
        "parent_checkpoint_sha256": args.parent_checkpoint.stem,
        "architecture_parent_checkpoint_sha256": architecture_parent_sha,
        "dataset_sha256": args.dataset.stem,
        "tensor_authority_sha256": args.tensor_authority.stem,
        "training_record_count": len(rows),
        "failure_record_count": failure_count,
        "reward_ready_record_count": pass_count,
        "epochs": args.epochs,
        "batch_size": args.batch_size,
        "optimizer_step_count": optimizer_steps,
        "learning_rate": args.learning_rate,
        "weight_decay": 1e-4,
        "gradient_clip_norm": args.gradient_clip,
        "value_sampling": "NATURAL_EMPIRICAL_FREQUENCY_UNIFORM_RECORD_MSE",
        "trainable_parameter_names": [name for name, _ in value_named],
        "trainable_parameter_count": sum(p.numel() for _, p in value_named),
        "frozen_parameter_count": sum(p.numel() for _, p in frozen_named),
        "policy_and_shared_parameters_frozen": True,
        "promotion_eligible": False,
    }
    checkpoint_root = project / "cache/generation4_reward_v4_no_anchor_quarantined_training_candidates"
    checkpoint_root.mkdir(parents=True, exist_ok=True)
    temporary = checkpoint_root / ("tmp.r45." + str(os.getpid()) + ".pt")
    torch.save({
        "metadata": metadata,
        "model_state_dict": {key: value.detach().cpu() for key, value in model.state_dict().items()},
    }, temporary)
    checkpoint_sha = sha(temporary)
    checkpoint = checkpoint_root / (checkpoint_sha + ".pt")
    os.replace(temporary, checkpoint)
    checkpoint.with_suffix(".json").write_text(json.dumps({
        **metadata, "checkpoint_sha256": checkpoint_sha,
    }, sort_keys=True) + "\n")
    result = {
        "contract": "r73-r89-r45-natural-value-head-calibration-v1",
        "status": "PASS",
        **metadata,
        "before": before,
        "after": after,
        "history": history,
        "frozen_parameter_fingerprint_before": frozen_before,
        "frozen_parameter_fingerprint_after": frozen_after,
        "value_parameter_fingerprint_before": value_before,
        "value_parameter_fingerprint_after": value_after,
        "candidate_checkpoint": str(checkpoint),
        "candidate_checkpoint_sha256": checkpoint_sha,
        "candidate_quarantined": True,
        "promotion_executed": False,
        "production_binding_changed": False,
        "next_stage": "AUDIT_R45_VALUE_SCALE_CALIBRATION_AND_POLICY_IMMUTABILITY",
    }
    args.result.write_text(json.dumps(result, sort_keys=True) + "\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
