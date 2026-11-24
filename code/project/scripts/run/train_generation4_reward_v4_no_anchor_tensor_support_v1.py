#!/usr/bin/env python3
import argparse, hashlib, json, os, random
from pathlib import Path

import numpy as np
import torch

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueSample,
    collate_packing_policy_value_inputs,
)
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInput
from foldbindrl.training.mcts_joint_training import model_state_fingerprint
from foldbindrl.training.normalized_weighted_policy_value import normalized_weighted_loss

BASE = (
    "binder_features", "binder_coordinates", "target_anchor_features",
    "target_anchor_coordinates", "interaction_opportunity", "legal_action_mask",
    "state_action_mask", "pose_features", "state_features", "binder_valid_mask",
    "target_anchor_valid_mask",
)


def load(path):
    return json.loads(Path(path).read_text())


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def tensor_digest(archive, tensor_id):
    h = hashlib.sha256()
    for key in BASE + (
        "packing_action_mask", "packing_action_features", "packing_state_features",
        "proposal_action_mask", "packing_features_current",
    ):
        value = np.ascontiguousarray(archive[tensor_id + "__" + key])
        h.update(key.encode())
        h.update(str(value.dtype).encode())
        h.update(str(value.shape).encode())
        h.update(value.tobytes())
    return h.hexdigest()


def prepare(dataset_path, authority_path):
    dataset = load(dataset_path)
    authority = load(authority_path)
    if dataset.get("contract") != "generation4-single-iteration-corrected-semantic-state-replay-v4":
        raise RuntimeError("corrected semantic dataset contract differs")
    if authority.get("contract") != "generation4-corrected-semantic-state-tensor-authority-v4":
        raise RuntimeError("corrected semantic tensor authority contract differs")
    if authority.get("dataset_sha256") != dataset_path.stem:
        raise RuntimeError("dataset/tensor content address differs")
    archive_path = Path(authority["tensor_archive"])
    if sha(archive_path) != authority["tensor_archive_sha256"]:
        raise RuntimeError("tensor archive content address differs")
    archive = np.load(archive_path, allow_pickle=False)
    records = {str(x["training_sample_id"]): x for x in authority["records"]}
    bindings = {str(x["training_sample_id"]): str(x["tensor_root_id"]) for x in authority["state_bindings"]}
    samples = {}
    digests = {}
    for sample_id, tensor_id in bindings.items():
        row = records[sample_id]
        base = PolicyValueInput(
            **{key: archive[tensor_id + "__" + key] for key in BASE},
            input_fingerprint=row["input_fingerprint"],
        )
        samples[sample_id] = PackingAwarePolicyValueSample(
            PolicyValueSample(tensor_id, row["source_context_id"], tensor_id, tensor_id, base),
            archive[tensor_id + "__packing_action_mask"],
            archive[tensor_id + "__packing_action_features"],
            archive[tensor_id + "__packing_state_features"],
            row["packing_feature_fingerprint"],
            archive[tensor_id + "__proposal_action_mask"],
            bool(archive[tensor_id + "__packing_features_current"][0]),
            "MATERIALIZED",
        )
        digests[sample_id] = tensor_digest(archive, tensor_id)
    rows = dataset["records"]
    if len(rows) != len(samples):
        raise RuntimeError("corrected semantic record/tensor cardinality differs")
    by_digest = {}
    for row in rows:
        by_digest.setdefault(digests[str(row["training_sample_id"])], []).append(float(row["value_target"]))
    conflicts = {key: values for key, values in by_digest.items() if max(values) - min(values) > 1e-12}
    return dataset, authority, samples, digests, conflicts


def collapse_model_input_equivalence(rows, samples, digests):
    groups = {}
    for row in rows:
        groups.setdefault(digests[str(row["training_sample_id"])], []).append(row)
    collapsed = []
    collapsed_samples = {}
    for input_digest, members in sorted(groups.items()):
        representative = sorted(members, key=lambda x: str(x["training_sample_id"]))[0]
        representative_id = str(representative["training_sample_id"])
        policy = {}
        for row in members:
            for item in row["policy_target"]:
                key = (int(item["position"]), int(item["amino_acid_index"]))
                policy[key] = policy.get(key, 0.0) + float(item["visit_probability"]) / len(members)
        total = sum(policy.values())
        split_bucket = int(hashlib.sha256(str(representative["scaffold_id"]).encode()).hexdigest()[:8], 16) % 5
        row = dict(representative)
        row.update({
            "training_sample_id": input_digest,
            "model_input_equivalence_id": input_digest,
            "source_semantic_state_ids": sorted(str(x["training_sample_id"]) for x in members),
            "source_semantic_state_count": len(members),
            "value_target": sum(float(x["value_target"]) for x in members) / len(members),
            "value_target_aggregation": "ARITHMETIC_MEAN_PER_IDENTICAL_MODEL_INPUT",
            "policy_target": [
                {"position": key[0], "amino_acid_index": key[1], "visit_probability": value / total}
                for key, value in sorted(policy.items())
            ] if total > 0 else [],
            "policy_supervision": "POLICY_AND_VALUE" if total > 0 else "VALUE_ONLY_TERMINAL_STATE",
            "policy_target_aggregation": "MEAN_THEN_NORMALIZE_PER_IDENTICAL_MODEL_INPUT",
            "split": "VALIDATION" if split_bucket == 0 else "TRAIN",
        })
        collapsed.append(row)
        collapsed_samples[input_digest] = samples[representative_id]
    train = [x for x in collapsed if x["split"] == "TRAIN"]
    validation = [x for x in collapsed if x["split"] == "VALIDATION"]
    if not train or len(validation) < 2:
        ordered = sorted(collapsed, key=lambda x: x["model_input_equivalence_id"])
        for row in ordered:
            row["split"] = "TRAIN"
        for row in ordered[:max(2, len(ordered) // 5)]:
            row["split"] = "VALIDATION"
    for row in collapsed:
        row["sample_weight"] = 1.0 / len(collapsed)
    return collapsed, collapsed_samples


def targets(rows, output, device):
    policy = torch.zeros_like(output["policy_probability"])
    for i, row in enumerate(rows):
        for item in row["policy_target"]:
            policy[i, int(item["position"]), int(item["amino_acid_index"])] = float(item["visit_probability"])
    if torch.count_nonzero(policy.masked_select(~output["effective_action_mask"])):
        raise RuntimeError("policy target assigns mass to masked action")
    value = torch.tensor([float(x["value_target"]) for x in rows], device=device)
    weight = torch.tensor([float(x["sample_weight"]) for x in rows], device=device)
    policy_weight = torch.tensor([1.0 if x.get("policy_supervision") == "POLICY_AND_VALUE" else 0.0 for x in rows], device=device)
    return policy, value, weight, policy_weight


def supervised_loss(output, policy, value, weight, policy_supervision):
    denominator = weight.sum().clamp_min(torch.finfo(weight.dtype).eps)
    policy_weight = weight * policy_supervision
    policy_denominator = policy_weight.sum().clamp_min(torch.finfo(weight.dtype).eps)
    logp = torch.log_softmax(output["policy_logits"].flatten(1), dim=-1)
    policy_per = -(policy.flatten(1) * logp).sum(dim=-1)
    value_per = (output["value"] - value).square()
    policy_loss = (policy_per * policy_weight).sum() / policy_denominator
    value_loss = (value_per * weight).sum() / denominator
    return {"loss": policy_loss + value_loss, "policy_loss": policy_loss, "value_loss": value_loss, "weight_denominator": denominator, "policy_weight_denominator": policy_denominator}


def rank(values):
    order = np.argsort(values, kind="mergesort")
    ranks = np.empty(len(values), dtype=np.float64)
    start = 0
    while start < len(values):
        end = start + 1
        while end < len(values) and values[order[end]] == values[order[start]]:
            end += 1
        ranks[order[start:end]] = (start + end - 1) / 2.0
        start = end
    return ranks


def correlation(a, b, ranked=False):
    a = np.asarray(a, dtype=np.float64); b = np.asarray(b, dtype=np.float64)
    if ranked:
        a, b = rank(a), rank(b)
    if len(a) < 2 or np.std(a) == 0 or np.std(b) == 0:
        return None
    return float(np.corrcoef(a, b)[0, 1])


def evaluate(model, rows, samples, device):
    model.eval()
    with torch.no_grad():
        batch = collate_packing_policy_value_inputs([samples[str(x["training_sample_id"])] for x in rows]).to(device)
        output = model(batch)
        policy, value, weight, policy_supervision = targets(rows, output, device)
        loss = supervised_loss(output, policy, value, weight, policy_supervision)
        prediction = output["value"].detach().reshape(-1).cpu().numpy()
    truth = np.asarray([float(x["value_target"]) for x in rows])
    return {
        "loss": float(loss["loss"]), "policy_loss": float(loss["policy_loss"]),
        "value_loss": float(loss["value_loss"]), "pair_count": len(rows),
        "prediction_mean": float(prediction.mean()), "prediction_std": float(prediction.std()),
        "target_mean": float(truth.mean()), "target_std": float(truth.std()),
        "mae": float(np.mean(np.abs(prediction - truth))),
        "rmse": float(np.sqrt(np.mean((prediction - truth) ** 2))),
        "pearson": correlation(prediction, truth),
        "spearman": correlation(prediction, truth, ranked=True),
        "predictions": [float(x) for x in prediction], "targets": [float(x) for x in truth],
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, required=True)
    parser.add_argument("--tensor-authority", type=Path, required=True)
    parser.add_argument("--parent-checkpoint", type=Path, required=True)
    parser.add_argument("--gpu", default="0")
    parser.add_argument("--epochs", type=int, default=12)
    parser.add_argument("--result", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    if sha(args.dataset) != args.dataset.stem or sha(args.tensor_authority) != args.tensor_authority.stem:
        raise RuntimeError("corrected semantic artifact content address invalid")
    if sha(args.parent_checkpoint) != args.parent_checkpoint.stem:
        raise RuntimeError("fresh parent checkpoint content address invalid")
    dataset, authority, samples, input_digests, input_conflicts = prepare(args.dataset, args.tensor_authority)
    if dataset.get("reward_version") != "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE" or authority.get("reward_version") != "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE":
        raise RuntimeError("non-V4-no-anchor artifact entered trainer")
    model_rows, samples = collapse_model_input_equivalence(dataset["records"], samples, input_digests)
    train = [x for x in model_rows if x["split"] == "TRAIN"]
    validation = [x for x in model_rows if x["split"] == "VALIDATION"]
    device = torch.device("cuda:" + args.gpu)
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA unavailable")
    seed = 20260830
    torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
    model = load_production_policy_value_provider(args.parent_checkpoint, device=device).model
    parent_fingerprint = model_state_fingerprint(model)
    for parameter in model.parameters():
        parameter.requires_grad = True
    before_train = evaluate(model, train, samples, device)
    before_validation = evaluate(model, validation, samples, device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=2e-5, weight_decay=1e-4)
    history = []
    for epoch in range(1, args.epochs + 1):
        order = list(range(len(train))); random.Random(seed + epoch).shuffle(order)
        rows = [train[i] for i in order]
        model.train(); optimizer.zero_grad(set_to_none=True)
        batch = collate_packing_policy_value_inputs([samples[str(x["training_sample_id"])] for x in rows]).to(device)
        output = model(batch); policy, value, weight, policy_supervision = targets(rows, output, device)
        loss = supervised_loss(output, policy, value, weight, policy_supervision)
        loss["loss"].backward()
        gradient_norm = float(torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0))
        if not np.isfinite(gradient_norm):
            raise RuntimeError("nonfinite gradient")
        optimizer.step()
        history.append({"epoch": epoch, "training_loss": float(loss["loss"].detach()), "gradient_norm": gradient_norm})
    after_train = evaluate(model, train, samples, device)
    after_validation = evaluate(model, validation, samples, device)
    candidate_fingerprint = model_state_fingerprint(model)
    if candidate_fingerprint == parent_fingerprint:
        raise RuntimeError("full-network canary parameters unchanged")
    parent_payload = torch.load(args.parent_checkpoint, map_location="cpu", weights_only=False)
    parent_metadata = parent_payload.get("metadata") or {}
    parent_generation = int(parent_metadata.get("generation", parent_metadata.get("fresh_parent_generation", 0)))
    metadata = {
        "contract": "generation4-reward-v4-no-anchor-full-network-candidate-checkpoint-v1",
        "reward_version": dataset["reward_version"], "fresh_parent_generation": parent_generation,
        "parent_checkpoint_sha256": args.parent_checkpoint.stem,
        "dataset_sha256": args.dataset.stem, "tensor_authority_sha256": args.tensor_authority.stem,
        "semantic_state_count": len(dataset["records"]), "unique_model_input_count": len(model_rows),
        "model_input_groups_with_preaggregation_target_conflicts": len(input_conflicts),
        "identical_input_conflicting_target_count_after_aggregation": 0, "full_network_training": True,
        "epochs": args.epochs, "learning_rate": 2e-5, "model_state_fingerprint": candidate_fingerprint,
        "promotion_eligible": False, "production_binding_changed": False,
    }
    root = project / "cache/generation4_reward_v4_no_anchor_quarantined_training_candidates"
    root.mkdir(parents=True, exist_ok=True)
    temporary = root / ("tmp." + str(os.getpid()) + ".pt")
    torch.save({"metadata": metadata, "model_state_dict": {k: v.detach().cpu() for k, v in model.state_dict().items()}}, temporary)
    checkpoint_sha = sha(temporary); checkpoint = root / (checkpoint_sha + ".pt"); os.replace(temporary, checkpoint)
    checkpoint.with_suffix(".json").write_text(json.dumps({**metadata, "checkpoint_sha256": checkpoint_sha}, sort_keys=True) + "\n")
    result = {
        "contract": "generation4-reward-v4-no-anchor-full-network-training-v1", "status": "PASS",
        "fresh_parent_checkpoint": str(args.parent_checkpoint), "fresh_parent_generation": parent_generation,
        "training_executed": True, "full_network_training": True,
        "training_record_count": len(train), "validation_record_count": len(validation),
        "semantic_state_count": len(dataset["records"]), "unique_model_input_count": len(model_rows),
        "collapsed_model_input_duplicate_count": len(dataset["records"]) - len(model_rows),
        "model_input_groups_with_preaggregation_target_conflicts": len(input_conflicts),
        "identical_input_conflicting_target_count_after_aggregation": 0, "history": history,
        "train_before": before_train, "train_after": after_train,
        "validation_before": before_validation, "validation_after": after_validation,
        "candidate_checkpoint": str(checkpoint), "candidate_checkpoint_sha256": checkpoint_sha,
        "candidate_quarantined": True, "validation_is_technical_only": True,
        "validation_limitation": "TRAIN_SCAFFOLD_INTERNAL_MONITOR_ONLY_NOT_A_PROMOTION_GATE",
        "promotion_executed": False, "production_binding_changed": False, "anchor_mutated": False,
        "legacy_datasets_mutated": False, "legacy_checkpoints_mutated": False,
        "next_stage": "R70_AUDIT_CORRECTED_VALUE_LEARNING_THEN_BUILD_LARGER_PROSPECTIVE_HELD_OUT_RETRAIN_PROTOCOL",
    }
    args.result.write_text(json.dumps(result, sort_keys=True) + "\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
