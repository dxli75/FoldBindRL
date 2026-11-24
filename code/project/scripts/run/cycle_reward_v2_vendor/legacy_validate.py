#!/usr/bin/env python3
import argparse, hashlib, json, math
from pathlib import Path

import torch

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.mcts_joint_training import model_state_fingerprint
from run_reward_v2_training_canary import eval_model, setup


def load(path):
    return json.loads(Path(path).read_text())


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--result", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    recovered = load("/tmp/a_x/121R3G_B_B_R70_R9_FORMAL_TRAINING.json")
    if recovered.get("status") != "PASS" or not recovered.get("candidate_quarantined"):
        raise RuntimeError("R70 R9 formal candidate gate is not PASS")
    candidate_path = Path(recovered["candidate_checkpoint"])
    candidate_sha = recovered["candidate_checkpoint_sha256"]
    if candidate_path.stem != candidate_sha or sha(candidate_path) != candidate_sha:
        raise RuntimeError("formal candidate content identity differs")
    sidecar = load(candidate_path.with_suffix(".json"))
    payload = torch.load(candidate_path, map_location="cpu", weights_only=False)
    if sidecar.get("contract") != "generation4-reward-v2-weighted-formal-training-checkpoint-v1":
        raise RuntimeError("formal candidate sidecar contract differs")
    if payload.get("metadata") != {k: v for k, v in sidecar.items() if k != "checkpoint_sha256"}:
        raise RuntimeError("formal candidate internal and external metadata differ")
    preflight = load("/tmp/a_x/121R3G_B_B_R70_R6_WEIGHTED_TRAINING_PREFLIGHT.json")
    parent_path = Path(preflight["parent_checkpoint"])
    if parent_path.stem != sidecar["parent_checkpoint_sha256"] or sha(parent_path) != parent_path.stem:
        raise RuntimeError("parent checkpoint identity differs")
    parent = load_production_policy_value_provider(parent_path, device="cpu").model
    candidate = PackingAwarePolicyValueNetwork()
    candidate.load_state_dict(payload["model_state_dict"], strict=True)
    candidate.eval()
    if model_state_fingerprint(parent) != sidecar["parent_model_state_fingerprint"]:
        raise RuntimeError("parent model-state fingerprint differs")
    if model_state_fingerprint(candidate) != sidecar["model_state_fingerprint"]:
        raise RuntimeError("candidate model-state fingerprint differs")
    trainable = set(sidecar["trainable_parameter_names"])
    parent_state, candidate_state = parent.state_dict(), candidate.state_dict()
    changed = [k for k in parent_state if not torch.equal(parent_state[k], candidate_state[k])]
    frozen_changed = [k for k in changed if k not in trainable]
    policy_prefixes = ("geometry_network.policy_delta.", "packing_action_encoder.", "packing_action_head.")
    value_prefixes = ("geometry_network.value_head.", "packing_state_encoder.", "packing_value_head.")
    policy_changed = [k for k in changed if k.startswith(policy_prefixes)]
    value_changed = [k for k in changed if k.startswith(value_prefixes)]
    if not changed or frozen_changed or not policy_changed or not value_changed:
        raise RuntimeError("formal candidate parameter boundary failed")
    data, samples, binding, tensor_result, manifest = setup(project)
    if manifest["dataset_sha256"] != sidecar["training_dataset_sha256"]:
        raise RuntimeError("training dataset authority differs")
    if tensor_result["tensor_authority_sha256"] != sidecar["tensor_authority_sha256"]:
        raise RuntimeError("tensor authority differs")
    validation = [row for row in data["records"] if row["split"] == "VALIDATION"]
    metrics = eval_model(candidate, validation, samples, binding, torch.device("cpu"))
    declared = sidecar["validation_best"]
    reproducibility_delta = {k: abs(float(metrics[k]) - float(declared[k])) for k in metrics}
    maximum_delta = max(reproducibility_delta.values())
    if maximum_delta > 1e-6:
        raise RuntimeError("formal validation metrics are not independently reproducible")
    before = sidecar["validation_before"]
    total_delta = float(metrics["loss"]) - float(before["loss"])
    policy_delta = float(metrics["policy_loss"]) - float(before["policy_loss"])
    value_delta = float(metrics["value_loss"]) - float(before["value_loss"])
    finite = all(math.isfinite(float(value)) for value in metrics.values())
    eligible = finite and total_delta < 0 and policy_delta < 0 and value_delta <= 0 and maximum_delta <= 1e-6
    if not eligible:
        raise RuntimeError("formal checkpoint promotion thresholds failed")
    output = {
        "contract": "stage-r71-independent-formal-checkpoint-validation-and-atomic-promotion-preflight-v1",
        "status": "PASS",
        "read_only": True,
        "candidate_checkpoint": str(candidate_path),
        "candidate_checkpoint_sha256": candidate_sha,
        "parent_checkpoint": str(parent_path),
        "parent_checkpoint_sha256": parent_path.stem,
        "training_dataset_sha256": manifest["dataset_sha256"],
        "tensor_authority_sha256": tensor_result["tensor_authority_sha256"],
        "changed_parameter_count": len(changed),
        "changed_policy_parameter_count": len(policy_changed),
        "changed_value_parameter_count": len(value_changed),
        "frozen_parameter_changed_count": len(frozen_changed),
        "validation_metrics_reproduced": True,
        "validation_metric_maximum_absolute_delta": maximum_delta,
        "validation_total_loss_delta": total_delta,
        "validation_policy_loss_delta": policy_delta,
        "validation_value_loss_delta": value_delta,
        "promotion_preflight_eligible": True,
        "promotion_executed": False,
        "production_binding_changed": False,
        "wave5_started": False,
        "next_stage": "R72_ATOMIC_PROMOTE_FORMAL_CHECKPOINT_AND_PREFLIGHT_WAVE5",
    }
    args.result.write_text(json.dumps(output, sort_keys=True) + "\n")
    print(json.dumps(output, sort_keys=True))


if __name__ == "__main__":
    main()
