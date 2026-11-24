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


def load_module(path: Path):
    spec = importlib.util.spec_from_file_location("v4_original_trainer", path)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


def sha(path: Path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def targets(module, rows, output, device):
    policy = torch.zeros_like(output["policy_probability"])
    for index, row in enumerate(rows):
        for item in row["policy_target"]:
            policy[index, int(item["position"]), int(item["amino_acid_index"])] = float(item["visit_probability"])
    if torch.count_nonzero(policy.masked_select(~output["effective_action_mask"])):
        raise RuntimeError("policy target assigns mass to masked action")
    value = torch.tensor([float(row["value_target"]) for row in rows], device=device)
    value_weight = torch.tensor([float(row["value_sample_weight"]) for row in rows], device=device)
    policy_weight = torch.tensor([
        1.0 if row.get("policy_supervision") == "POLICY_AND_VALUE" else 0.0 for row in rows
    ], device=device)
    return policy, value, value_weight, policy_weight


def loss_fn(output, policy, value, value_weight, policy_supervision, value_loss_weight):
    eps = torch.finfo(value_weight.dtype).eps
    uniform = torch.ones_like(value_weight)
    policy_weight = uniform * policy_supervision
    logp = torch.log_softmax(output["policy_logits"].flatten(1), dim=-1)
    policy_per = -(policy.flatten(1) * logp).sum(dim=-1)
    policy_loss = (policy_per * policy_weight).sum() / policy_weight.sum().clamp_min(eps)
    value_per = (output["value"] - value).square()
    value_loss = (value_per * value_weight).sum() / value_weight.sum().clamp_min(eps)
    total = policy_loss + float(value_loss_weight) * value_loss
    return total, policy_loss, value_loss


def correlation(module, prediction, truth, ranked=False):
    return module.correlation(prediction, truth, ranked=ranked)


def evaluate(module, model, rows, samples, device, value_loss_weight, batch_size):
    model.eval()
    predictions = []
    targets_all = []
    policy_numerator = 0.0
    policy_denominator = 0
    value_numerator = 0.0
    value_denominator = 0.0
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            part = rows[start:start + batch_size]
            batch = module.collate_packing_policy_value_inputs([
                samples[str(row["training_sample_id"])] for row in part
            ]).to(device)
            output = model(batch)
            policy, value, value_weight, policy_supervision = targets(module, part, output, device)
            _, policy_loss, value_loss = loss_fn(
                output, policy, value, value_weight, policy_supervision, value_loss_weight,
            )
            supervised = int(policy_supervision.sum().item())
            policy_numerator += float(policy_loss) * supervised
            policy_denominator += supervised
            value_weight_sum = float(value_weight.sum())
            value_numerator += float(value_loss) * value_weight_sum
            value_denominator += value_weight_sum
            predictions.extend(float(x) for x in output["value"].detach().reshape(-1).cpu())
            targets_all.extend(float(row["value_target"]) for row in part)
    prediction = np.asarray(predictions, dtype=np.float64)
    truth = np.asarray(targets_all, dtype=np.float64)
    policy_loss = policy_numerator / max(1, policy_denominator)
    value_loss = value_numerator / max(np.finfo(np.float64).eps, value_denominator)
    return {
        "loss": policy_loss + value_loss_weight * value_loss,
        "policy_loss": policy_loss,
        "value_loss": value_loss,
        "pair_count": len(rows),
        "prediction_mean": float(prediction.mean()),
        "prediction_std": float(prediction.std()),
        "target_mean": float(truth.mean()),
        "target_std": float(truth.std()),
        "mae": float(np.mean(np.abs(prediction - truth))),
        "rmse": float(np.sqrt(np.mean((prediction - truth) ** 2))),
        "pearson": correlation(module, prediction, truth),
        "spearman": correlation(module, prediction, truth, ranked=True),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, required=True)
    parser.add_argument("--tensor-authority", type=Path, required=True)
    parser.add_argument("--parent-checkpoint", type=Path, required=True)
    parser.add_argument("--gpu", default="0")
    parser.add_argument("--epochs", type=int, default=24)
    parser.add_argument("--batch-size", type=int, default=32)
    parser.add_argument("--learning-rate", type=float, default=2e-5)
    parser.add_argument("--value-loss-weight", type=float, default=2.0)
    parser.add_argument("--gradient-clip", type=float, default=1.0)
    parser.add_argument("--result", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    original_path = project / "scripts/run/train_generation4_reward_v4_no_anchor_full_network.py"
    module = load_module(original_path)
    if sha(args.dataset) != args.dataset.stem or sha(args.tensor_authority) != args.tensor_authority.stem:
        raise RuntimeError("semantic artifacts are not content addressed")
    if sha(args.parent_checkpoint) != args.parent_checkpoint.stem:
        raise RuntimeError("parent checkpoint is not content addressed")
    dataset, authority, samples, digests, conflicts = module.prepare(args.dataset, args.tensor_authority)
    rows, samples = module.collapse_model_input_equivalence(dataset["records"], samples, digests)
    if len(rows) != 348 or len(rows) != len(samples) or conflicts:
        raise RuntimeError("audited semantic training population differs")
    failure_count = sum(float(row["value_target"]) == -1.0 for row in rows)
    pass_count = len(rows) - failure_count
    if (failure_count, pass_count) != (128, 220):
        raise RuntimeError("audited terminal class population differs")
    for row in rows:
        failed = float(row["value_target"]) == -1.0
        row["value_sample_weight"] = 0.5 / (failure_count if failed else pass_count)
        row["split"] = "TRAIN_ALL_AUDITED_SEMANTIC_STATES"
    diagnostic_rows = [row for row in rows if int(
        hashlib.sha256(str(row["scaffold_id"]).encode()).hexdigest()[:8], 16
    ) % 5 == 0]
    device = torch.device("cuda:" + args.gpu)
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA unavailable")
    seed = 20260830
    torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
    model = module.load_production_policy_value_provider(args.parent_checkpoint, device=device).model
    parent_fingerprint = module.model_state_fingerprint(model)
    for parameter in model.parameters():
        parameter.requires_grad = True
    before = evaluate(module, model, rows, samples, device, args.value_loss_weight, args.batch_size)
    diagnostic_before = evaluate(
        module, model, diagnostic_rows, samples, device, args.value_loss_weight, args.batch_size,
    )
    optimizer = torch.optim.AdamW(
        model.parameters(), lr=args.learning_rate, weight_decay=1e-4,
    )
    history = []
    optimizer_steps = 0
    for epoch in range(1, args.epochs + 1):
        order = list(range(len(rows)))
        random.Random(seed + epoch).shuffle(order)
        total_loss = policy_loss = value_loss = 0.0
        preclip_norms = []
        batch_count = 0
        for start in range(0, len(order), args.batch_size):
            part = [rows[index] for index in order[start:start + args.batch_size]]
            model.train(); optimizer.zero_grad(set_to_none=True)
            batch = module.collate_packing_policy_value_inputs([
                samples[str(row["training_sample_id"])] for row in part
            ]).to(device)
            output = model(batch)
            policy, value, value_weight, policy_supervision = targets(module, part, output, device)
            loss, policy_component, value_component = loss_fn(
                output, policy, value, value_weight, policy_supervision, args.value_loss_weight,
            )
            loss.backward()
            norm = float(torch.nn.utils.clip_grad_norm_(model.parameters(), args.gradient_clip))
            if not np.isfinite(norm):
                raise RuntimeError("nonfinite gradient")
            optimizer.step(); optimizer_steps += 1; batch_count += 1
            total_loss += float(loss.detach())
            policy_loss += float(policy_component.detach())
            value_loss += float(value_component.detach())
            preclip_norms.append(norm)
        metrics = evaluate(module, model, rows, samples, device, args.value_loss_weight, args.batch_size)
        history.append({
            "epoch": epoch,
            "optimizer_step_count": optimizer_steps,
            "batch_count": batch_count,
            "training_loss_mean": total_loss / batch_count,
            "policy_loss_mean": policy_loss / batch_count,
            "value_loss_mean": value_loss / batch_count,
            "gradient_norm_preclip_mean": float(np.mean(preclip_norms)),
            "gradient_norm_preclip_maximum": float(np.max(preclip_norms)),
            "prediction_mean": metrics["prediction_mean"],
            "prediction_std": metrics["prediction_std"],
            "rmse": metrics["rmse"],
            "spearman": metrics["spearman"],
        })
    after = evaluate(module, model, rows, samples, device, args.value_loss_weight, args.batch_size)
    diagnostic_after = evaluate(
        module, model, diagnostic_rows, samples, device, args.value_loss_weight, args.batch_size,
    )
    fingerprint = module.model_state_fingerprint(model)
    if fingerprint == parent_fingerprint:
        raise RuntimeError("model parameters unchanged")
    parent_payload = torch.load(args.parent_checkpoint, map_location="cpu", weights_only=False)
    parent_metadata = parent_payload.get("metadata") or {}
    parent_generation = int(parent_metadata.get("generation", parent_metadata.get("fresh_parent_generation", 0)))
    metadata = {
        "contract": "generation4-reward-v4-no-anchor-balanced-minibatch-candidate-v2",
        "reward_version": dataset["reward_version"],
        "fresh_parent_generation": parent_generation,
        "parent_checkpoint_sha256": args.parent_checkpoint.stem,
        "dataset_sha256": args.dataset.stem,
        "tensor_authority_sha256": args.tensor_authority.stem,
        "semantic_state_count": len(dataset["records"]),
        "unique_model_input_count": len(rows),
        "training_record_count": len(rows),
        "failure_record_count": failure_count,
        "reward_ready_record_count": pass_count,
        "epochs": args.epochs,
        "batch_size": args.batch_size,
        "optimizer_step_count": optimizer_steps,
        "learning_rate": args.learning_rate,
        "weight_decay": 1e-4,
        "value_loss_weight": args.value_loss_weight,
        "gradient_clip_norm": args.gradient_clip,
        "value_sampling": "EQUAL_TOTAL_WEIGHT_FAILURE_AND_REWARD_READY",
        "training_split": "ALL_AUDITED_SEMANTIC_STATES_NO_PROMOTION_VALIDATION",
        "model_state_fingerprint": fingerprint,
        "promotion_eligible": False,
    }
    checkpoint_root = project / "cache/generation4_reward_v4_no_anchor_quarantined_training_candidates"
    checkpoint_root.mkdir(parents=True, exist_ok=True)
    temporary = checkpoint_root / ("tmp." + str(os.getpid()) + ".pt")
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
        "contract": "r73-r89-r44-balanced-minibatch-value-retrain-v1",
        "status": "PASS",
        **metadata,
        "history": history,
        "train_all_before": before,
        "train_all_after": after,
        "legacy_hash_diagnostic_before": diagnostic_before,
        "legacy_hash_diagnostic_after": diagnostic_after,
        "legacy_hash_diagnostic_is_not_promotion_gate": True,
        "candidate_checkpoint": str(checkpoint),
        "candidate_checkpoint_sha256": checkpoint_sha,
        "candidate_quarantined": True,
        "promotion_executed": False,
        "production_binding_changed": False,
        "legacy_datasets_mutated": False,
        "legacy_checkpoints_mutated": False,
        "next_stage": "AUDIT_R44_VALUE_DISPERSION_RANKING_AND_POLICY_RETENTION",
    }
    args.result.write_text(json.dumps(result, sort_keys=True) + "\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
