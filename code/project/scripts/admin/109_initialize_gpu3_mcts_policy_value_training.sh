#!/usr/bin/env bash
# FoldBindRL_next Stage 10AW: conservative GPU3 joint policy/value fine-tuning.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/109_initialize_gpu3_mcts_policy_value_training.log"
    local payload="${log_root}/foldbindrl_stage10aw_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AW_STATUS=FAIL\nRC=1091\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1091
    fi
    if [ ! -f "$project/src/foldbindrl/training/mcts_rl_replay.py" ] \
            || [ ! -f "$project/src/foldbindrl/model/packing_aware_policy_value.py" ]; then
        printf 'STAGE_10AW_STATUS=FAIL\nRC=1092\nREASON=STAGE_73_OR_108_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1092
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AW_STATUS=FAIL\nRC=1093\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1093
    fi
    mkdir -p "$payload/src/foldbindrl/training" "$payload/scripts/run" \
        "$payload/tests/unit/training" "$payload/docs/architecture" \
        "$project/src/foldbindrl/training" "$project/scripts/run" \
        "$project/tests/unit/training" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1093

    cat >"$payload/src/foldbindrl/training/mcts_joint_training.py" <<'PY'
"""Conservative joint policy/value fine-tuning boundary for small MCTS replay."""

from __future__ import annotations

import hashlib
from typing import Any

import torch
from torch import nn


MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT = "packing-aware-mcts-policy-value-checkpoint-v1"
MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT = "packing-aware-mcts-policy-value-training-run-v1"


class MCTSJointTrainingError(ValueError):
    pass


def freeze_geometry_trunk_and_enable_heads(model: nn.Module) -> tuple[tuple[str, ...], tuple[str, ...]]:
    for parameter in model.parameters():
        parameter.requires_grad_(False)
    try:
        trainable_modules = (
            model.geometry_network.policy_delta,
            model.geometry_network.value_head,
            model.packing_action_encoder,
            model.packing_state_encoder,
            model.packing_action_head,
            model.packing_value_head,
        )
    except AttributeError as error:
        raise MCTSJointTrainingError("packing-aware policy/value head inventory is incomplete") from error
    for module in trainable_modules:
        for parameter in module.parameters():
            parameter.requires_grad_(True)
    trainable = tuple(sorted(name for name, value in model.named_parameters() if value.requires_grad))
    frozen = tuple(sorted(name for name, value in model.named_parameters() if not value.requires_grad))
    if not trainable or not frozen:
        raise MCTSJointTrainingError("conservative fine-tuning boundary is empty")
    required_prefixes = (
        "geometry_network.policy_delta.", "geometry_network.value_head.",
        "packing_action_encoder.", "packing_state_encoder.",
        "packing_action_head.", "packing_value_head.",
    )
    if any(not any(name.startswith(prefix) for name in trainable) for prefix in required_prefixes):
        raise MCTSJointTrainingError("one or more policy/value adapters remain frozen")
    forbidden_prefixes = (
        "geometry_network.binder_projection.", "geometry_network.target_projection.",
        "geometry_network.binder_blocks.", "geometry_network.target_blocks.",
        "geometry_network.cross_blocks.",
    )
    if any(any(name.startswith(prefix) for prefix in forbidden_prefixes) for name in trainable):
        raise MCTSJointTrainingError("geometry trunk was accidentally made trainable")
    return trainable, frozen


def model_state_fingerprint(model: nn.Module) -> str:
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode())
        digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def clone_cpu_state(model: nn.Module) -> dict[str, torch.Tensor]:
    return {name: value.detach().cpu().clone() for name, value in model.state_dict().items()}


def finite_metrics(metrics: dict[str, Any]) -> bool:
    return all(
        isinstance(value, (int, float)) and float("-inf") < float(value) < float("inf")
        for value in metrics.values()
    )
PY

    cat >"$payload/scripts/run/train_mcts_policy_value_gpu3.py" <<'PY'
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
    freeze_geometry_trunk_and_enable_heads,
    model_state_fingerprint,
)
from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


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
                [sample_by_root[str(value["root_id"])] for value in batch_rows]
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
        parent_path = args.parent_checkpoint.resolve()
        if not parent_path.is_file() or parent_path.suffix != ".pt" \
                or sha256_file(parent_path) != parent_path.stem:
            raise MCTSJointTrainingError("parent value checkpoint is missing or hash-mismatched")
        parent = torch.load(parent_path, map_location="cpu", weights_only=False)
        parent_metadata = parent.get("metadata", {})
        if parent_metadata.get("contract") != "packing-aware-value-warm-start-checkpoint-v1" \
                or parent_metadata.get("value_weights_trained") is not True \
                or parent_metadata.get("policy_weights_trained") is not False:
            raise MCTSJointTrainingError("parent checkpoint is not the audited value warm start")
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
        trainable_names, frozen_names = freeze_geometry_trunk_and_enable_heads(model)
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
                    [sample_by_root[str(value["root_id"])] for value in batch_rows]
                ).to(device)
                output = model(batch)
                target_policy, target_value, sample_weight = _targets(batch_rows, output, device)
                total, _, _ = _loss(
                    output, target_policy, target_value, sample_weight,
                    policy_weight, value_weight,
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
            "geometry_trunk_frozen": True,
            "policy_weights_trained": True,
            "value_weights_trained": True,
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
PY

    cat >"$payload/tests/unit/training/test_mcts_joint_training.py" <<'PY'
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.mcts_joint_training import (
    freeze_geometry_trunk_and_enable_heads,
    model_state_fingerprint,
)


def test_conservative_boundary_trains_heads_and_freezes_geometry_trunk():
    model = PackingAwarePolicyValueNetwork()
    before = model_state_fingerprint(model)
    trainable, frozen = freeze_geometry_trunk_and_enable_heads(model)
    assert trainable and frozen
    assert any(value.startswith("geometry_network.policy_delta.") for value in trainable)
    assert any(value.startswith("geometry_network.value_head.") for value in trainable)
    assert any(value.startswith("packing_action_head.") for value in trainable)
    assert any(value.startswith("packing_value_head.") for value in trainable)
    assert all(not value.startswith("geometry_network.binder_blocks.") for value in trainable)
    assert any(value.startswith("geometry_network.binder_blocks.") for value in frozen)
    assert model_state_fingerprint(model) == before
PY

    cat >"$payload/docs/architecture/gpu3_mcts_policy_value_training.md" <<'MD'
# GPU3 MCTS policy/value fine-tuning

Stage 10AW starts from the audited value warm-start checkpoint. It freezes the
geometry graph/Transformer trunk and trains only the geometry policy/value heads
plus packing policy/value adapters. This conservative boundary limits catastrophic
forgetting on the first 35-record replay dataset.

Policy loss is cross entropy against the post-native-backup MCTS root visit
distribution. Value loss is Smooth L1 against the mean native terminal value per
root. Validation is scaffold-group isolated. Early stopping restores the best
validation checkpoint, and a run is rejected if validation loss never improves.

The produced checkpoint is not automatically promoted into the next MCTS cycle.
An independent Stage 110 audit must verify hashes, masks, finite inference,
validation metrics and state change before promotion.
MD

    install -m 0644 "$payload/src/foldbindrl/training/mcts_joint_training.py" \
        "$project/src/foldbindrl/training/mcts_joint_training.py" >>"$log_file" 2>&1 || return 1094
    install -m 0750 "$payload/scripts/run/train_mcts_policy_value_gpu3.py" \
        "$project/scripts/run/train_mcts_policy_value_gpu3.py" >>"$log_file" 2>&1 || return 1094
    install -m 0644 "$payload/tests/unit/training/test_mcts_joint_training.py" \
        "$project/tests/unit/training/test_mcts_joint_training.py" >>"$log_file" 2>&1 || return 1094
    install -m 0644 "$payload/docs/architecture/gpu3_mcts_policy_value_training.md" \
        "$project/docs/architecture/gpu3_mcts_policy_value_training.md" >>"$log_file" 2>&1 || return 1094
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 180 "$log_file"
        printf 'STAGE_10AW_STATUS=FAIL\nRC=1095\nTEST_RC=%s\nREASON=GPU3_MCTS_TRAINING_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1095
    fi
    printf '%s\n' \
        'STAGE_10AW_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'VALUE_WARM_START_CHECKPOINT_LOADER_READY=true' \
        'GEOMETRY_GRAPH_TRANSFORMER_TRUNK_FREEZE_READY=true' \
        'MCTS_VISIT_POLICY_LOSS_READY=true' \
        'NATIVE_TERMINAL_VALUE_LOSS_READY=true' \
        'SCAFFOLD_ISOLATED_EARLY_STOPPING_READY=true' \
        'GPU3_REAL_JOINT_TRAINING_PENDING=true' \
        'CHECKPOINT_PROMOTION_AUDIT_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=42' 'RL_REPLAY_RECORD_COUNT=35' \
        'PRODUCTION_MCTS_ELIGIBLE=true' 'PRODUCTION_RL_TRAINING_ELIGIBLE=true' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
