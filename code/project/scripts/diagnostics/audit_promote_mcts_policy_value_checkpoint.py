#!/usr/bin/env python3
"""Independently reproduce validation metrics and atomically promote an MCTS model."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from dataclasses import replace
from pathlib import Path

import torch
import torch.nn.functional as F

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.checkpoint_promotion import (
    ACTIVE_MCTS_MODEL_POINTER_CONTRACT,
    MCTS_CHECKPOINT_PROMOTION_AUDIT_CONTRACT,
    PROMOTED_MCTS_MODEL_CONTRACT,
    CheckpointPromotionError,
    audit_parameter_boundary,
    promotion_metric_gate,
)
from foldbindrl.training.mcts_joint_training import (
    MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
    MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT,
    model_state_fingerprint,
)
from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT
from foldbindrl.training.policy_action_mask_authority import (
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)


def _audit_sample(row, sample_by_root, *, record_level):
    root_id = str(row["root_id"])
    sample = sample_by_root.get(root_id)
    if sample is None:
        raise CheckpointPromotionError(
            f"audit replay root lacks reconstructed tensor: {root_id}"
        )
    if not record_level:
        return sample
    semantics = replay_record_policy_action_mask_semantics(row)
    return adapt_sample_for_policy_action_mask_semantics(sample, semantics)


def _audit_samples(rows, sample_by_root, *, record_level):
    return [
        _audit_sample(row, sample_by_root, record_level=record_level)
        for row in rows
    ]


def _targets(rows, output, device):
    policy = torch.zeros_like(output["policy_probability"])
    for batch_index, row in enumerate(rows):
        for action in row["policy_target"]:
            policy[
                batch_index, int(action["position"]), int(action["amino_acid_index"])
            ] = float(action["visit_probability"])
    sums = policy.flatten(1).sum(dim=-1)
    if not torch.allclose(sums, torch.ones_like(sums), atol=1e-6, rtol=1e-6) \
            or torch.count_nonzero(policy.masked_select(~output["effective_action_mask"])):
        raise CheckpointPromotionError("audit policy target normalization or mask differs")
    value = torch.tensor([float(row["value_target"]) for row in rows], device=device)
    weight = torch.tensor([float(row["sample_weight"]) for row in rows], device=device)
    return policy, value, weight


def _metrics(
    model, rows, sample_by_root, batch_size, device, policy_weight, value_weight,
    *, record_level,
):
    totals = {"total_loss": 0.0, "policy_loss": 0.0, "value_loss": 0.0,
              "value_mae": 0.0, "policy_top1_accuracy": 0.0}
    count = 0
    model.eval()
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            batch_rows = rows[start:start + batch_size]
            batch = collate_packing_policy_value_inputs((
                _audit_samples(
                    batch_rows, sample_by_root, record_level=record_level,
                )
            )).to(device)
            output = model(batch)
            if not torch.isfinite(output["policy_probability"]).all() \
                    or not torch.isfinite(output["value"]).all():
                raise CheckpointPromotionError("checkpoint inference is non-finite")
            policy, value, weight = _targets(batch_rows, output, device)
            policy_per = -(
                policy * torch.log(output["policy_probability"].clamp_min(1e-12))
            ).flatten(1).sum(dim=-1)
            value_per = F.smooth_l1_loss(output["value"], value, reduction="none")
            policy_loss = (policy_per * weight).mean()
            value_loss = (value_per * weight).mean()
            total = policy_weight * policy_loss + value_weight * value_loss
            size = len(batch_rows)
            totals["total_loss"] += float(total.cpu()) * size
            totals["policy_loss"] += float(policy_loss.cpu()) * size
            totals["value_loss"] += float(value_loss.cpu()) * size
            totals["value_mae"] += float((output["value"] - value).abs().sum().cpu())
            totals["policy_top1_accuracy"] += float((
                output["policy_probability"].flatten(1).argmax(dim=-1)
                == policy.flatten(1).argmax(dim=-1)
            ).sum().cpu())
            count += size
    if count < 1:
        raise CheckpointPromotionError("checkpoint audit split is empty")
    return {key: value / count for key, value in totals.items()}


def _write_audit(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_checkpoint_promotion_audits"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise CheckpointPromotionError("content-addressed promotion audit collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _promote(project_root: Path, audit: dict, audit_sha256: str):
    registry = project_root.resolve() / "releases" / "model_registry" / audit["target_id"]
    registry.mkdir(parents=True, exist_ok=True)
    current_path = registry / "CURRENT.json"
    current = None
    if current_path.exists():
        current = json.loads(current_path.read_text(encoding="utf-8"))
        if current.get("contract") != ACTIVE_MCTS_MODEL_POINTER_CONTRACT:
            raise CheckpointPromotionError("existing active-model pointer has an unknown contract")
        if current.get("checkpoint_sha256") == audit["checkpoint_sha256"]:
            manifest_path = registry / f"{current['promotion_manifest_sha256']}.json"
            if not manifest_path.is_file():
                raise CheckpointPromotionError("active model promotion manifest is missing")
            return manifest_path, current["promotion_manifest_sha256"], current_path, current
    generation = int(current.get("generation", 0)) + 1 if current else 1
    manifest_core = {
        "contract": PROMOTED_MCTS_MODEL_CONTRACT,
        "target_id": audit["target_id"],
        "generation": generation,
        "checkpoint_sha256": audit["checkpoint_sha256"],
        "checkpoint_relative_path": (
            f"checkpoints/mcts_policy_value/{audit['checkpoint_sha256']}.pt"
        ),
        "model_state_fingerprint": audit["model_state_fingerprint"],
        "source_training_run_sha256": audit["source_training_run_sha256"],
        "source_replay_dataset_sha256": audit["source_replay_dataset_sha256"],
        "source_promotion_audit_sha256": audit_sha256,
        "supersedes_promotion_manifest_sha256": (
            current.get("promotion_manifest_sha256") if current else None
        ),
        "promotion_status": "ACTIVE_FOR_NEXT_MCTS_CYCLE",
        "production_mcts_eligible": True,
        "production_rl_training_eligible": True,
    }
    manifest = {
        **manifest_core,
        "promotion_manifest_fingerprint": hashlib.sha256(canonical(manifest_core)).hexdigest(),
    }
    payload = canonical(manifest)
    digest = hashlib.sha256(payload).hexdigest()
    manifest_path = registry / f"{digest}.json"
    if manifest_path.exists() and manifest_path.read_bytes() != payload:
        raise CheckpointPromotionError("promotion manifest collision")
    if not manifest_path.exists():
        temporary = manifest_path.with_suffix(manifest_path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, manifest_path)
    pointer = {
        "contract": ACTIVE_MCTS_MODEL_POINTER_CONTRACT,
        "target_id": audit["target_id"],
        "generation": generation,
        "promotion_manifest_sha256": digest,
        "checkpoint_sha256": audit["checkpoint_sha256"],
        "model_state_fingerprint": audit["model_state_fingerprint"],
        "status": "ACTIVE",
    }
    pointer_payload = canonical(pointer)
    temporary_pointer = current_path.with_suffix(current_path.suffix + f".tmp.{os.getpid()}")
    temporary_pointer.write_bytes(pointer_payload)
    os.replace(temporary_pointer, current_path)
    return manifest_path, digest, current_path, pointer


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--training-run", required=True, type=Path)
    parser.add_argument("--replay-dataset", required=True, type=Path)
    parser.add_argument("--candidate-checkpoint", required=True, type=Path)
    parser.add_argument("--parent-checkpoint", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--metric-tolerance", type=float, default=1e-5)
    parser.add_argument("--minimum-policy-top1-accuracy", type=float, default=0.50)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--promote", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get(
            "CUDA_VISIBLE_DEVICES", ""
        ).split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise CheckpointPromotionError("exactly the requested physical GPU must be visible")
        if args.metric_tolerance <= 0.0 or args.promote and not args.write:
            raise CheckpointPromotionError("promotion audit write or tolerance configuration is invalid")
        run_path, run = load_content_addressed(
            args.training_run, MCTS_POLICY_VALUE_TRAINING_RUN_CONTRACT,
        )
        dataset_path, dataset = load_content_addressed(
            args.replay_dataset, MCTS_RL_REPLAY_DATASET_CONTRACT,
        )
        candidate_path = args.candidate_checkpoint.resolve()
        parent_path = args.parent_checkpoint.resolve()
        if any(not value.is_file() or value.suffix != ".pt" \
               or sha256_file(value) != value.stem for value in (candidate_path, parent_path)):
            raise CheckpointPromotionError("candidate or parent checkpoint hash differs")
        if run.get("training_status") != "COMPLETE" \
                or run.get("checkpoint_promotion_status") != "PENDING_INDEPENDENT_AUDIT" \
                or run.get("checkpoint_sha256") != candidate_path.stem \
                or run.get("parent_checkpoint_sha256") != parent_path.stem \
                or run.get("source_replay_dataset_sha256") != dataset_path.stem \
                or run.get("physical_gpu_id") != args.physical_gpu_id:
            raise CheckpointPromotionError("training run provenance or readiness differs")
        candidate_payload = torch.load(candidate_path, map_location="cpu", weights_only=False)
        parent_payload = torch.load(parent_path, map_location="cpu", weights_only=False)
        if set(candidate_payload) != {"metadata", "model_state_dict"} \
                or set(parent_payload) != {"metadata", "model_state_dict"}:
            raise CheckpointPromotionError("checkpoint payload inventory differs")
        internal = candidate_payload["metadata"]
        sidecar_path = candidate_path.with_suffix(".json")
        if not sidecar_path.is_file():
            raise CheckpointPromotionError("candidate checkpoint metadata sidecar is missing")
        external = json.loads(sidecar_path.read_text(encoding="utf-8"))
        if internal.get("contract") != MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT \
                or internal != {key: value for key, value in external.items() if key != "checkpoint_sha256"} \
                or external.get("checkpoint_sha256") != candidate_path.stem:
            raise CheckpointPromotionError("candidate internal/external metadata differs")
        boundary = audit_parameter_boundary(
            parent_state=parent_payload["model_state_dict"],
            candidate_state=candidate_payload["model_state_dict"],
            trainable_parameter_names=internal["trainable_parameter_names"],
            frozen_parameter_names=internal["frozen_parameter_names"],
        )
        supplied_sources = {
            "generalized_contexts": args.context_artifact.resolve().stem,
            "verified_contexts": args.verified_context_artifact.resolve().stem,
            "packing_roots": args.packing_root_artifact.resolve().stem,
            "packing_features": args.packing_feature_artifact.resolve().stem,
            "interaction_field": args.field_artifact.resolve().stem,
        }
        if dataset.get("source_artifact_sha256") != supplied_sources:
            raise CheckpointPromotionError("audit tensor source provenance differs")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        policy_action_mask_semantics = replay_dataset_policy_action_mask_semantics(dataset)
        if internal.get("policy_action_mask_semantics") != policy_action_mask_semantics:
            raise CheckpointPromotionError(
                "candidate checkpoint and replay action-mask semantics differ"
            )
        record_level = (
            internal.get("policy_action_view_contract")
            == RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT
        )
        if not record_level:
            samples = adapt_samples_for_policy_action_mask_semantics(
                samples, policy_action_mask_semantics,
            )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
        validation = [value for value in records if value["split"] == "VALIDATION"]
        for row in records:
            sample = sample_by_root.get(str(row["root_id"]))
            if sample is None or row["input_fingerprint"] != sample.base.encoded.input_fingerprint \
                    or row["packing_feature_fingerprint"] != sample.packing_feature_fingerprint:
                raise CheckpointPromotionError("audit tensor and replay identity differ")
            if record_level:
                adapted = _audit_sample(
                    row, sample_by_root, record_level=True,
                )
                if adapted.packing_feature_fingerprint != sample.packing_feature_fingerprint:
                    raise CheckpointPromotionError(
                        "record-level audit view changed packing evidence identity"
                    )
                if len(adapted.policy_action_view_fingerprint) != 64:
                    raise CheckpointPromotionError(
                        "record-level audit view lacks content fingerprint"
                    )
        device = torch.device("cuda:0")
        candidate_model = PackingAwarePolicyValueNetwork().to(device)
        parent_model = PackingAwarePolicyValueNetwork().to(device)
        candidate_model.load_state_dict(candidate_payload["model_state_dict"], strict=True)
        parent_model.load_state_dict(parent_payload["model_state_dict"], strict=True)
        if model_state_fingerprint(candidate_model) != internal["model_state_fingerprint"]:
            raise CheckpointPromotionError("candidate model-state fingerprint differs")
        batch_size = int(run["batch_size"])
        policy_weight = float(dataset["config"]["policy_loss_weight"])
        value_weight = float(dataset["config"]["value_loss_weight"])
        reproduced_initial = _metrics(
            parent_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight, record_level=record_level,
        )
        reproduced_final = _metrics(
            candidate_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight, record_level=record_level,
        )
        for observed, expected in (
            (reproduced_initial, run["initial_validation_metrics"]),
            (reproduced_final, run["final_validation_metrics"]),
        ):
            if any(abs(float(observed[key]) - float(expected[key])) > args.metric_tolerance \
                   for key in observed):
                raise CheckpointPromotionError("independently reproduced validation metrics differ")
        metric_gate = promotion_metric_gate(
            initial=reproduced_initial,
            final=reproduced_final,
            minimum_policy_top1_accuracy=args.minimum_policy_top1_accuracy,
        )
        audit_rows = validation[:min(len(validation), batch_size)]
        audit_batch = collate_packing_policy_value_inputs((
            _audit_samples(
                audit_rows, sample_by_root, record_level=record_level,
            )
        )).to(device)
        rotation = torch.tensor(
            [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
            dtype=audit_batch.base.binder_coordinates.dtype, device=device,
        )
        translation = torch.tensor(
            [17.0, -11.0, 5.0],
            dtype=audit_batch.base.binder_coordinates.dtype, device=device,
        )
        target_features = audit_batch.base.target_anchor_features.clone()
        target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
        transformed_base = replace(
            audit_batch.base,
            binder_coordinates=audit_batch.base.binder_coordinates @ rotation.T + translation,
            target_anchor_coordinates=(
                audit_batch.base.target_anchor_coordinates @ rotation.T + translation
            ),
            target_anchor_features=target_features,
        )
        candidate_model.eval()
        with torch.no_grad():
            original_output = candidate_model(audit_batch)
            transformed_output = candidate_model(replace(audit_batch, base=transformed_base))
        policy_invariance_error = float((
            original_output["policy_probability"] - transformed_output["policy_probability"]
        ).abs().max().cpu())
        value_invariance_error = float((
            original_output["value"] - transformed_output["value"]
        ).abs().max().cpu())
        if max(policy_invariance_error, value_invariance_error) > 1e-4:
            raise CheckpointPromotionError("candidate rigid-frame invariance audit failed")
        core = {
            "contract": MCTS_CHECKPOINT_PROMOTION_AUDIT_CONTRACT,
            "target_id": dataset["target_id"],
            "source_training_run_sha256": run_path.stem,
            "source_replay_dataset_sha256": dataset_path.stem,
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "checkpoint_sha256": candidate_path.stem,
            "parent_checkpoint_sha256": parent_path.stem,
            "model_state_fingerprint": internal["model_state_fingerprint"],
            "physical_gpu_id": args.physical_gpu_id,
            "hash_and_metadata_audit_status": "PASS",
            "parameter_boundary_audit": boundary,
            "reproduced_initial_validation_metrics": reproduced_initial,
            "reproduced_final_validation_metrics": reproduced_final,
            "metric_reproduction_tolerance": args.metric_tolerance,
            "metric_gate": metric_gate,
            "policy_rigid_invariance_maximum_error": policy_invariance_error,
            "value_rigid_invariance_maximum_error": value_invariance_error,
            "rigid_frame_invariance_status": "PASS",
            "native_terminal_tree_backup_count": int(dataset["native_terminal_tree_backup_count"]),
            "rl_replay_record_count": int(dataset["rl_replay_record_count"]),
            "checkpoint_promotion_recommendation": "PASS",
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
        }
        audit = {**core, "audit_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
        audit_path = audit_sha = None
        roundtrip = False
        if args.write:
            audit_path, audit_sha, roundtrip = _write_audit(args.project_root, audit)
        manifest_path = manifest_sha = current_path = pointer = None
        if args.promote:
            manifest_path, manifest_sha, current_path, pointer = _promote(
                args.project_root, audit, audit_sha,
            )
        print(json.dumps({
            "status": "PASS",
            "target_id": audit["target_id"],
            "artifact_sha256": audit_sha,
            "cache_path": str(audit_path) if audit_path else None,
            "audit_fingerprint": audit["audit_fingerprint"],
            "checkpoint_sha256": candidate_path.stem,
            "parent_checkpoint_sha256": parent_path.stem,
            "model_state_fingerprint": audit["model_state_fingerprint"],
            "policy_action_mask_semantics": audit["policy_action_mask_semantics"],
            "hash_and_metadata_audit_status": "PASS",
            **boundary,
            **metric_gate,
            "initial_validation_total_loss": reproduced_initial["total_loss"],
            "final_validation_total_loss": reproduced_final["total_loss"],
            "initial_validation_policy_loss": reproduced_initial["policy_loss"],
            "final_validation_policy_loss": reproduced_final["policy_loss"],
            "initial_validation_value_mae": reproduced_initial["value_mae"],
            "final_validation_value_mae": reproduced_final["value_mae"],
            "final_validation_policy_top1_accuracy": reproduced_final[
                "policy_top1_accuracy"
            ],
            "policy_rigid_invariance_maximum_error": policy_invariance_error,
            "value_rigid_invariance_maximum_error": value_invariance_error,
            "checkpoint_promotion_status": "ACTIVE" if pointer else "AUDIT_ONLY",
            "promotion_generation": pointer.get("generation") if pointer else None,
            "promotion_manifest_sha256": manifest_sha,
            "promotion_manifest_path": str(manifest_path) if manifest_path else None,
            "active_model_pointer": str(current_path) if current_path else None,
            "native_terminal_tree_backup_count": audit["native_terminal_tree_backup_count"],
            "rl_replay_record_count": audit["rl_replay_record_count"],
            "next_mcts_cycle_model_ready": bool(pointer),
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (CheckpointPromotionError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
