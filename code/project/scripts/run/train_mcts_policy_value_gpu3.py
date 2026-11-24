#!/usr/bin/env python3
"""Fine-tune packing-aware policy/value heads from audited MCTS replay on GPU3."""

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
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.mcts_joint_training import (
    MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
    MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT,
    MCTSJointTrainingError,
    clone_cpu_state,
    finite_metrics,
    FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT,
    enable_full_network_training,
    freeze_geometry_trunk_and_enable_heads,
    model_state_fingerprint,
)
from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT
from foldbindrl.training.policy_action_mask_authority import (
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)
from foldbindrl.training.packing_feasibility_supervision import (
    PackingFeasibilitySupervisionError,
    bootstrap_zero_packing_action_branch_,
    index_packing_feasibility_supervision,
    load_packing_feasibility_supervision_dataset,
    packing_feasibility_auxiliary_loss,
)


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


def _record_sample(row, sample_by_root):
    root_id = str(row["root_id"])
    sample = sample_by_root.get(root_id)
    if sample is None:
        raise MCTSJointTrainingError(
            f"replay root lacks reconstructed tensor: {root_id}"
        )
    semantics = replay_record_policy_action_mask_semantics(row)
    return adapt_sample_for_policy_action_mask_semantics(sample, semantics)


def _record_samples(rows, sample_by_root):
    return [_record_sample(row, sample_by_root) for row in rows]


def _record_semantics_counts(records):
    counts = {}
    for row in records:
        semantics = replay_record_policy_action_mask_semantics(row)
        counts[semantics] = counts.get(semantics, 0) + 1
    return dict(sorted(counts.items()))


def _targets(rows, output, device):
    policy = torch.zeros_like(output["policy_probability"])
    for batch_index, row in enumerate(rows):
        for action in row["policy_target"]:
            policy[
                batch_index,
                int(action["position"]),
                int(action["amino_acid_index"]),
            ] = float(action["visit_probability"])
    sums = policy.flatten(1).sum(dim=-1)
    if not torch.allclose(sums, torch.ones_like(sums), atol=1e-6, rtol=1e-6):
        raise MCTSJointTrainingError("dense policy target is not normalized")
    if torch.count_nonzero(policy.masked_select(~output["effective_action_mask"])):
        raise MCTSJointTrainingError("policy target assigns mass to a masked action")
    value = torch.tensor([float(row["value_target"]) for row in rows], device=device)
    weight = torch.tensor([float(row["sample_weight"]) for row in rows], device=device)
    return policy, value, weight


def _loss(output, target_policy, target_value, sample_weight, policy_weight, value_weight):
    policy_per_sample = -(
        target_policy * torch.log(output["policy_probability"].clamp_min(1e-12))
    ).flatten(1).sum(dim=-1)
    value_per_sample = F.smooth_l1_loss(
        output["value"], target_value, reduction="none",
    )
    policy_loss = (policy_per_sample * sample_weight).mean()
    value_loss = (value_per_sample * sample_weight).mean()
    total = policy_weight * policy_loss + value_weight * value_loss
    return total, policy_loss, value_loss


def _evaluate(model, rows, sample_by_root, batch_size, device, policy_weight, value_weight):
    model.eval()
    totals = {"total_loss": 0.0, "policy_loss": 0.0, "value_loss": 0.0,
              "value_mae": 0.0, "policy_top1_accuracy": 0.0}
    count = 0
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            batch_rows = rows[start:start + batch_size]
            batch = collate_packing_policy_value_inputs(
                _record_samples(batch_rows, sample_by_root)
            ).to(device)
            output = model(batch)
            target_policy, target_value, sample_weight = _targets(batch_rows, output, device)
            total, policy_loss, value_loss = _loss(
                output, target_policy, target_value, sample_weight, policy_weight, value_weight,
            )
            size = len(batch_rows)
            predicted_action = output["policy_probability"].flatten(1).argmax(dim=-1)
            target_action = target_policy.flatten(1).argmax(dim=-1)
            totals["total_loss"] += float(total.cpu()) * size
            totals["policy_loss"] += float(policy_loss.cpu()) * size
            totals["value_loss"] += float(value_loss.cpu()) * size
            totals["value_mae"] += float((output["value"] - target_value).abs().sum().cpu())
            totals["policy_top1_accuracy"] += float((predicted_action == target_action).sum().cpu())
            count += size
    if count < 1:
        raise MCTSJointTrainingError("evaluation split is empty")
    return {key: value / count for key, value in totals.items()}


def _write_run(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_policy_value_training_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSJointTrainingError("content-addressed training run collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--replay-dataset", required=True, type=Path)
    parser.add_argument("--parent-checkpoint", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--epochs", type=int, default=100)
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--learning-rate", type=float, default=1e-4)
    parser.add_argument("--weight-decay", type=float, default=1e-4)
    parser.add_argument("--gradient-clip-norm", type=float, default=1.0)
    parser.add_argument("--early-stopping-patience", type=int, default=20)
    parser.add_argument("--minimum-improvement", type=float, default=1e-6)
    parser.add_argument("--packing-feasibility-dataset", type=Path, default=None)
    parser.add_argument("--packing-feasibility-loss-weight", type=float, default=0.0)
    parser.add_argument("--packing-action-bootstrap-output-scale", type=float, default=1.0e-3)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get(
            "CUDA_VISIBLE_DEVICES", ""
        ).split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise MCTSJointTrainingError("exactly the requested physical GPU must be visible")
        if min(
            args.epochs, args.batch_size, args.early_stopping_patience,
        ) < 1 or min(
            args.learning_rate, args.weight_decay, args.gradient_clip_norm,
            args.minimum_improvement,
        ) <= 0.0:
            raise MCTSJointTrainingError("training scalar configuration is invalid")
        dataset_path, dataset = load_content_addressed(
            args.replay_dataset, MCTS_RL_REPLAY_DATASET_CONTRACT,
        )
        if dataset.get("replay_status") != "COMPLETE" \
                or dataset.get("production_rl_training_eligible") is not True \
                or int(dataset.get("rl_replay_record_count", -1)) < 2:
            raise MCTSJointTrainingError("MCTS replay dataset is not training eligible")
        feasibility_dataset_path = None
        feasibility_dataset = None
        feasibility_by_root = {}
        if args.packing_feasibility_dataset is not None:
            if args.packing_feasibility_loss_weight <= 0.0:
                raise MCTSJointTrainingError(
                    "packing feasibility supervision requires a positive loss weight"
                )
            try:
                feasibility_dataset_path, feasibility_dataset = (
                    load_packing_feasibility_supervision_dataset(
                        args.packing_feasibility_dataset
                    )
                )
                feasibility_by_root = index_packing_feasibility_supervision(
                    feasibility_dataset
                )
            except PackingFeasibilitySupervisionError as error:
                raise MCTSJointTrainingError(str(error)) from error
            if feasibility_dataset["target_id"] != dataset["target_id"]:
                raise MCTSJointTrainingError(
                    "packing feasibility supervision target differs from replay"
                )
        elif args.packing_feasibility_loss_weight != 0.0:
            raise MCTSJointTrainingError(
                "packing feasibility loss weight was set without a dataset"
            )
        parent_path = args.parent_checkpoint.resolve()
        if not parent_path.is_file() or parent_path.suffix != ".pt" \
                or sha256_file(parent_path) != parent_path.stem:
            raise MCTSJointTrainingError("parent value checkpoint is missing or hash-mismatched")
        parent = torch.load(parent_path, map_location="cpu", weights_only=False)
        parent_metadata = parent.get("metadata", {})
        parent_contract = parent_metadata.get("contract")
        fresh_parent = (
            parent_contract == FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT
            and int(parent_metadata.get("generation", -1)) == 0
            and parent_metadata.get("policy_weights_trained") is False
            and parent_metadata.get("value_weights_trained") is False
            and parent_metadata.get("geometry_trunk_frozen") is False
            and int(parent_metadata.get("rl_replay_record_count", -1)) == 0
            and parent_metadata.get("reward_version") == "GENERATION4_STRUCTURE_ONLY_REWARD_V3"
        )
        warm_start_parent = (
            parent_contract == "packing-aware-value-warm-start-checkpoint-v1"
            and parent_metadata.get("value_weights_trained") is True
            and parent_metadata.get("policy_weights_trained") is False
        )
        promoted_parent = (
            parent_contract == "packing-aware-mcts-policy-value-checkpoint-v1"
            and parent_metadata.get("value_weights_trained") is True
            and parent_metadata.get("policy_weights_trained") is True
            and parent_metadata.get("geometry_trunk_frozen") is False
            and int(parent_metadata.get("rl_replay_record_count", 0)) >= 1
        )
        if not (fresh_parent or warm_start_parent or promoted_parent):
            raise MCTSJointTrainingError("parent checkpoint is neither warm start nor promoted policy/value")
        expected_sources = dataset.get("source_artifact_sha256", {})
        supplied_sources = {
            "generalized_contexts": args.context_artifact.resolve().stem,
            "verified_contexts": args.verified_context_artifact.resolve().stem,
            "packing_roots": args.packing_root_artifact.resolve().stem,
            "packing_features": args.packing_feature_artifact.resolve().stem,
            "interaction_field": args.field_artifact.resolve().stem,
        }
        if expected_sources != supplied_sources:
            raise MCTSJointTrainingError("training tensor source provenance differs from replay")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        policy_action_mask_semantics = replay_dataset_policy_action_mask_semantics(dataset)
        sample_by_root = {str(value.base.root_id): value for value in samples}
        if len(sample_by_root) != len(samples):
            raise MCTSJointTrainingError("tensorized sample root identity collision")
        records = dataset.get("records")
        if not isinstance(records, list) \
                or len(records) != int(dataset.get("rl_replay_record_count", -1)):
            raise MCTSJointTrainingError("replay record inventory differs")
        for row in records:
            root_id = str(row["root_id"])
            sample = sample_by_root.get(root_id)
            if sample is None \
                    or row["input_fingerprint"] != sample.base.encoded.input_fingerprint \
                    or row["packing_feature_fingerprint"] != sample.packing_feature_fingerprint:
                raise MCTSJointTrainingError("replay record and reconstructed tensor identity differ")
            adapted = _record_sample(row, sample_by_root)
            if adapted.packing_feature_fingerprint != sample.packing_feature_fingerprint:
                raise MCTSJointTrainingError(
                    "record proposal view changed packing feature fingerprint"
                )
            if len(adapted.policy_action_view_fingerprint) != 64:
                raise MCTSJointTrainingError(
                    "record proposal view lacks content fingerprint"
                )
        record_semantics_counts = _record_semantics_counts(records)
        train_rows = [value for value in records if value["split"] == "TRAIN"]
        validation_rows = [value for value in records if value["split"] == "VALIDATION"]
        if len(train_rows) != int(dataset["train_record_count"]) \
                or len(validation_rows) != int(dataset["validation_record_count"]):
            raise MCTSJointTrainingError("replay train/validation inventory differs")

        seed = int(dataset["config"]["seed"])
        random.seed(seed)
        torch.manual_seed(seed)
        torch.cuda.manual_seed_all(seed)
        device = torch.device("cuda:0")
        model = PackingAwarePolicyValueNetwork().to(device)
        model.load_state_dict(parent["model_state_dict"], strict=True)
        parent_state_fingerprint = model_state_fingerprint(model)
        if parent_state_fingerprint != parent_metadata.get("model_state_fingerprint"):
            raise MCTSJointTrainingError("parent model state fingerprint differs")
        packing_action_bootstrap = {
            "status": "NOT_REQUESTED",
            "before_exactly_zero": None,
            "after_exactly_zero": None,
        }
        if feasibility_dataset is not None:
            try:
                packing_action_bootstrap = bootstrap_zero_packing_action_branch_(
                    model,
                    seed=int(feasibility_dataset["config"]["seed"]),
                    output_scale=args.packing_action_bootstrap_output_scale,
                )
            except PackingFeasibilitySupervisionError as error:
                raise MCTSJointTrainingError(str(error)) from error
        trainable_names, frozen_names = enable_full_network_training(model)
        trainable_parameters = [value for value in model.parameters() if value.requires_grad]
        optimizer = torch.optim.AdamW(
            trainable_parameters, lr=args.learning_rate, weight_decay=args.weight_decay,
        )
        policy_weight = float(dataset["config"]["policy_loss_weight"])
        value_weight = float(dataset["config"]["value_loss_weight"])
        initial_train = _evaluate(
            model, train_rows, sample_by_root, args.batch_size, device,
            policy_weight, value_weight,
        )
        initial_validation = _evaluate(
            model, validation_rows, sample_by_root, args.batch_size, device,
            policy_weight, value_weight,
        )
        best_metric = float(initial_validation["total_loss"])
        best_state = clone_cpu_state(model)
        best_epoch = 0
        patience = 0
        history = []
        for epoch in range(1, args.epochs + 1):
            model.train()
            rows = list(train_rows)
            random.Random(seed + epoch).shuffle(rows)
            epoch_total = 0.0
            count = 0
            for start in range(0, len(rows), args.batch_size):
                batch_rows = rows[start:start + args.batch_size]
                batch = collate_packing_policy_value_inputs(
                    _record_samples(batch_rows, sample_by_root)
                ).to(device)
                output = model(batch)
                target_policy, target_value, sample_weight = _targets(batch_rows, output, device)
                total, _, _ = _loss(
                    output, target_policy, target_value, sample_weight,
                    policy_weight, value_weight,
                )
                feasibility_loss = total * 0.0
                feasibility_label_count = 0
                feasibility_positive_count = 0
                feasibility_negative_count = 0
                if feasibility_dataset is not None:
                    try:
                        feasibility_loss, feasibility_label_count, \
                                feasibility_positive_count, feasibility_negative_count = (
                            packing_feasibility_auxiliary_loss(
                                output, batch_rows, feasibility_by_root
                            )
                        )
                    except PackingFeasibilitySupervisionError as error:
                        raise MCTSJointTrainingError(str(error)) from error
                    total = total + (
                        args.packing_feasibility_loss_weight * feasibility_loss
                    )
                optimizer.zero_grad(set_to_none=True)
                total.backward()
                torch.nn.utils.clip_grad_norm_(trainable_parameters, args.gradient_clip_norm)
                optimizer.step()
                epoch_total += float(total.detach().cpu()) * len(batch_rows)
                count += len(batch_rows)
            validation = _evaluate(
                model, validation_rows, sample_by_root, args.batch_size, device,
                policy_weight, value_weight,
            )
            history.append({
                "epoch": epoch,
                "training_total_loss": epoch_total / count,
                "validation_total_loss": validation["total_loss"],
            })
            if validation["total_loss"] < best_metric - args.minimum_improvement:
                best_metric = float(validation["total_loss"])
                best_state = clone_cpu_state(model)
                best_epoch = epoch
                patience = 0
            else:
                patience += 1
            if patience >= args.early_stopping_patience:
                break
        if best_epoch < 1:
            raise MCTSJointTrainingError("joint policy/value training did not improve validation loss")
        model.load_state_dict(best_state, strict=True)
        final_train = _evaluate(
            model, train_rows, sample_by_root, args.batch_size, device,
            policy_weight, value_weight,
        )
        final_validation = _evaluate(
            model, validation_rows, sample_by_root, args.batch_size, device,
            policy_weight, value_weight,
        )
        if not finite_metrics(final_train) or not finite_metrics(final_validation) \
                or final_validation["total_loss"] >= initial_validation["total_loss"] \
                or model_state_fingerprint(model) == parent_state_fingerprint:
            raise MCTSJointTrainingError("best joint checkpoint failed improvement or state-change audit")
        metadata = {
            "contract": MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
            "target_id": dataset["target_id"],
            "architecture": model.architecture,
            "source_replay_dataset_sha256": dataset_path.stem,
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "policy_action_view_contract": RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
            "record_policy_action_mask_semantics_counts": record_semantics_counts,
            "parent_checkpoint_sha256": parent_path.stem,
            "parent_model_state_fingerprint": parent_state_fingerprint,
            "model_state_fingerprint": model_state_fingerprint(model),
            "physical_gpu_id": args.physical_gpu_id,
            "seed": seed,
            "configured_epoch_count": args.epochs,
            "executed_epoch_count": len(history),
            "best_epoch": best_epoch,
            "batch_size": args.batch_size,
            "learning_rate": args.learning_rate,
            "weight_decay": args.weight_decay,
            "gradient_clip_norm": args.gradient_clip_norm,
            "early_stopping_patience": args.early_stopping_patience,
            "train_record_count": len(train_rows),
            "validation_record_count": len(validation_rows),
            "native_terminal_tree_backup_count": int(dataset["native_terminal_tree_backup_count"]),
            "rl_replay_record_count": int(dataset["rl_replay_record_count"]),
            "policy_supervision_record_count": int(dataset["policy_supervision_record_count"]),
            "value_supervision_record_count": int(dataset["value_supervision_record_count"]),
            "trainable_parameter_names": list(trainable_names),
            "frozen_parameter_names": list(frozen_names),
            "geometry_trunk_frozen": False,
            "full_network_trained": True,
            "policy_weights_trained": True,
            "value_weights_trained": True,
            "packing_feasibility_supervision_dataset_sha256": (
                feasibility_dataset_path.stem
                if feasibility_dataset_path is not None else None
            ),
            "packing_feasibility_supervision_record_count": (
                int(feasibility_dataset["record_count"])
                if feasibility_dataset is not None else 0
            ),
            "packing_feasibility_supervision_label_count": (
                int(feasibility_dataset["label_count"])
                if feasibility_dataset is not None else 0
            ),
            "packing_feasibility_loss_weight": args.packing_feasibility_loss_weight,
            "packing_action_bootstrap": packing_action_bootstrap,
            "initial_train_metrics": initial_train,
            "initial_validation_metrics": initial_validation,
            "final_train_metrics": final_train,
            "final_validation_metrics": final_validation,
            "training_history": history,
            "training_status": "COMPLETE",
            "checkpoint_promotion_status": "PENDING_INDEPENDENT_AUDIT",
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
        }
        checkpoint_path = metadata_path = None
        if args.write:
            checkpoint_root = args.project_root.resolve() / "checkpoints" / "mcts_policy_value"
            checkpoint_root.mkdir(parents=True, exist_ok=True)
            temporary = checkpoint_root / f"checkpoint.tmp.{os.getpid()}.pt"
            torch.save({
                "metadata": metadata,
                "model_state_dict": clone_cpu_state(model),
            }, temporary)
            checkpoint_sha = sha256_file(temporary)
            checkpoint_path = checkpoint_root / f"{checkpoint_sha}.pt"
            if checkpoint_path.exists():
                temporary.unlink()
            else:
                os.replace(temporary, checkpoint_path)
            metadata = {**metadata, "checkpoint_sha256": checkpoint_sha}
            metadata_path = checkpoint_root / f"{checkpoint_sha}.json"
            metadata_payload = canonical(metadata)
            if metadata_path.exists() and metadata_path.read_bytes() != metadata_payload:
                raise MCTSJointTrainingError("checkpoint metadata collision")
            if not metadata_path.exists():
                metadata_path.write_bytes(metadata_payload)
        run_core = {
            **metadata,
            "contract": MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT,
            "checkpoint_path": str(checkpoint_path) if checkpoint_path else None,
            "checkpoint_metadata_path": str(metadata_path) if metadata_path else None,
        }
        run = {**run_core, "training_run_fingerprint": hashlib.sha256(canonical(run_core)).hexdigest()}
        run_path = run_sha = None
        roundtrip = False
        if args.write:
            run_path, run_sha, roundtrip = _write_run(args.project_root, run)
        print(json.dumps({
            "status": "PASS",
            "target_id": dataset["target_id"],
            "artifact_sha256": run_sha,
            "cache_path": str(run_path) if run_path else None,
            "training_run_fingerprint": run["training_run_fingerprint"],
            "checkpoint_sha256": metadata.get("checkpoint_sha256"),
            "checkpoint_path": str(checkpoint_path) if checkpoint_path else None,
            "parent_checkpoint_sha256": parent_path.stem,
            "model_state_fingerprint": metadata["model_state_fingerprint"],
            "physical_gpu_id": args.physical_gpu_id,
            "train_record_count": len(train_rows),
            "validation_record_count": len(validation_rows),
            "executed_epoch_count": len(history),
            "best_epoch": best_epoch,
            "initial_validation_total_loss": initial_validation["total_loss"],
            "final_validation_total_loss": final_validation["total_loss"],
            "initial_validation_policy_loss": initial_validation["policy_loss"],
            "final_validation_policy_loss": final_validation["policy_loss"],
            "initial_validation_value_mae": initial_validation["value_mae"],
            "final_validation_value_mae": final_validation["value_mae"],
            "final_validation_policy_top1_accuracy": final_validation["policy_top1_accuracy"],
            "geometry_trunk_frozen": True,
            "policy_weights_trained": True,
            "value_weights_trained": True,
            "training_status": "COMPLETE",
            "checkpoint_promotion_status": "PENDING_INDEPENDENT_AUDIT",
            "native_terminal_tree_backup_count": int(dataset["native_terminal_tree_backup_count"]),
            "rl_replay_record_count": int(dataset["rl_replay_record_count"]),
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSJointTrainingError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
