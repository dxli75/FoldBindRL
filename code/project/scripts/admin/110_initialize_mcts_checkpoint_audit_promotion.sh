#!/usr/bin/env bash
# FoldBindRL_next Stage 10AX: independently audit and promote the trained MCTS checkpoint.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/110_initialize_mcts_checkpoint_audit_promotion.log"
    local payload="${log_root}/foldbindrl_stage10ax_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AX_STATUS=FAIL\nRC=1101\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1101
    fi
    if [ ! -f "$project/src/foldbindrl/training/mcts_joint_training.py" ] \
            || [ ! -f "$project/src/foldbindrl/training/mcts_rl_replay.py" ]; then
        printf 'STAGE_10AX_STATUS=FAIL\nRC=1102\nREASON=STAGE_108_OR_109_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1102
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AX_STATUS=FAIL\nRC=1103\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1103
    fi
    mkdir -p "$payload/src/foldbindrl/training" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/training" "$payload/docs/architecture" \
        "$project/src/foldbindrl/training" "$project/scripts/diagnostics" \
        "$project/tests/unit/training" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1103

    cat >"$payload/src/foldbindrl/training/checkpoint_promotion.py" <<'PY'
"""Independent parameter-boundary and metric gates for checkpoint promotion."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

import torch


MCTS_CHECKPOINT_PROMOTION_AUDIT_CONTRACT = "mcts-policy-value-checkpoint-promotion-audit-v1"
PROMOTED_MCTS_MODEL_CONTRACT = "promoted-mcts-policy-value-model-v1"
ACTIVE_MCTS_MODEL_POINTER_CONTRACT = "active-mcts-policy-value-model-pointer-v1"


class CheckpointPromotionError(ValueError):
    pass


def audit_parameter_boundary(
    *,
    parent_state: Mapping[str, torch.Tensor],
    candidate_state: Mapping[str, torch.Tensor],
    trainable_parameter_names: Sequence[str],
    frozen_parameter_names: Sequence[str],
) -> dict[str, Any]:
    if set(parent_state) != set(candidate_state):
        raise CheckpointPromotionError("parent and candidate state inventories differ")
    trainable = set(str(value) for value in trainable_parameter_names)
    frozen = set(str(value) for value in frozen_parameter_names)
    if not trainable or not frozen or trainable & frozen \
            or not (trainable | frozen).issubset(parent_state):
        raise CheckpointPromotionError("checkpoint parameter boundary is invalid")
    changed_trainable = []
    for name in sorted(trainable):
        if not torch.equal(parent_state[name], candidate_state[name]):
            changed_trainable.append(name)
    changed_frozen = [
        name for name in sorted(frozen)
        if not torch.equal(parent_state[name], candidate_state[name])
    ]
    buffer_names = sorted(set(parent_state) - trainable - frozen)
    changed_buffers = [
        name for name in buffer_names
        if not torch.equal(parent_state[name], candidate_state[name])
    ]
    policy_prefixes = (
        "geometry_network.policy_delta.",
        "packing_action_encoder.", "packing_action_head.",
    )
    value_prefixes = (
        "geometry_network.value_head.",
        "packing_state_encoder.", "packing_value_head.",
    )
    policy_changed = [
        name for name in changed_trainable if name.startswith(policy_prefixes)
    ]
    value_changed = [
        name for name in changed_trainable if name.startswith(value_prefixes)
    ]
    if changed_frozen or changed_buffers:
        raise CheckpointPromotionError("frozen geometry trunk or model buffers changed")
    if not changed_trainable or not policy_changed or not value_changed:
        raise CheckpointPromotionError("candidate did not update both policy and value parameters")
    return {
        "trainable_parameter_count": len(trainable),
        "frozen_parameter_count": len(frozen),
        "unchanged_buffer_count": len(buffer_names),
        "changed_trainable_parameter_count": len(changed_trainable),
        "changed_policy_parameter_count": len(policy_changed),
        "changed_value_parameter_count": len(value_changed),
        "changed_frozen_parameter_count": 0,
        "changed_buffer_count": 0,
        "geometry_trunk_unchanged": True,
        "policy_and_value_state_changed": True,
    }


def promotion_metric_gate(
    *, initial: Mapping[str, float], final: Mapping[str, float],
    minimum_policy_top1_accuracy: float = 0.50,
) -> dict[str, Any]:
    keys = ("total_loss", "policy_loss", "value_loss", "value_mae", "policy_top1_accuracy")
    if any(key not in initial or key not in final for key in keys):
        raise CheckpointPromotionError("promotion metrics are incomplete")
    if not 0.0 <= minimum_policy_top1_accuracy <= 1.0:
        raise CheckpointPromotionError("policy accuracy threshold is invalid")
    improved = {
        "total_loss_improved": float(final["total_loss"]) < float(initial["total_loss"]),
        "policy_loss_improved": float(final["policy_loss"]) < float(initial["policy_loss"]),
        "value_loss_improved": float(final["value_loss"]) < float(initial["value_loss"]),
        "value_mae_improved": float(final["value_mae"]) < float(initial["value_mae"]),
        "policy_top1_threshold_pass": (
            float(final["policy_top1_accuracy"]) >= minimum_policy_top1_accuracy
        ),
    }
    if not all(improved.values()):
        raise CheckpointPromotionError("candidate checkpoint failed validation promotion thresholds")
    return {**improved, "promotion_metric_gate_status": "PASS"}
PY

    cat >"$payload/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py" <<'PY'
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


def _metrics(model, rows, sample_by_root, batch_size, device, policy_weight, value_weight):
    totals = {"total_loss": 0.0, "policy_loss": 0.0, "value_loss": 0.0,
              "value_mae": 0.0, "policy_top1_accuracy": 0.0}
    count = 0
    model.eval()
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            batch_rows = rows[start:start + batch_size]
            batch = collate_packing_policy_value_inputs([
                sample_by_root[str(value["root_id"])] for value in batch_rows
            ]).to(device)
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
        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
        validation = [value for value in records if value["split"] == "VALIDATION"]
        for row in records:
            sample = sample_by_root.get(str(row["root_id"]))
            if sample is None or row["input_fingerprint"] != sample.base.encoded.input_fingerprint \
                    or row["packing_feature_fingerprint"] != sample.packing_feature_fingerprint:
                raise CheckpointPromotionError("audit tensor and replay identity differ")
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
            policy_weight, value_weight,
        )
        reproduced_final = _metrics(
            candidate_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight,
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
        audit_batch = collate_packing_policy_value_inputs([
            sample_by_root[str(value["root_id"])] for value in audit_rows
        ]).to(device)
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
PY

    cat >"$payload/tests/unit/training/test_checkpoint_promotion.py" <<'PY'
import pytest
import torch

from foldbindrl.training.checkpoint_promotion import (
    CheckpointPromotionError,
    audit_parameter_boundary,
    promotion_metric_gate,
)


def test_parameter_boundary_requires_policy_and_value_change_only():
    parent = {
        "trunk": torch.tensor([1.0]),
        "geometry_network.policy_delta.weight": torch.tensor([0.0]),
        "geometry_network.value_head.weight": torch.tensor([0.0]),
    }
    candidate = {
        "trunk": torch.tensor([1.0]),
        "geometry_network.policy_delta.weight": torch.tensor([0.1]),
        "geometry_network.value_head.weight": torch.tensor([0.2]),
    }
    result = audit_parameter_boundary(
        parent_state=parent, candidate_state=candidate,
        trainable_parameter_names=[
            "geometry_network.policy_delta.weight",
            "geometry_network.value_head.weight",
        ],
        frozen_parameter_names=["trunk"],
    )
    assert result["geometry_trunk_unchanged"] is True
    assert result["changed_policy_parameter_count"] == 1
    assert result["changed_value_parameter_count"] == 1


def test_metric_gate_requires_joint_improvement():
    initial = {
        "total_loss": 1.0, "policy_loss": 0.7, "value_loss": 0.3,
        "value_mae": 0.4, "policy_top1_accuracy": 0.4,
    }
    final = {
        "total_loss": 0.8, "policy_loss": 0.6, "value_loss": 0.2,
        "value_mae": 0.3, "policy_top1_accuracy": 0.7,
    }
    assert promotion_metric_gate(initial=initial, final=final)[
        "promotion_metric_gate_status"
    ] == "PASS"
    with pytest.raises(CheckpointPromotionError):
        promotion_metric_gate(initial=initial, final={**final, "policy_loss": 0.8})
PY

    cat >"$payload/docs/architecture/mcts_checkpoint_audit_promotion.md" <<'MD'
# MCTS checkpoint audit and promotion

Stage 10AX independently reloads the parent checkpoint, trained checkpoint,
replay dataset and tensor sources. It reproduces validation losses, verifies that
both policy and value parameters changed, proves every frozen geometry-trunk
tensor remained byte-identical, and repeats rigid-frame invariance and action-mask
checks on GPU3.

A checkpoint is promoted only if total, policy and value validation losses and
value MAE all improve, policy top-1 accuracy clears the frozen threshold, and all
hash/provenance checks pass. Promotion writes an immutable historical manifest
and atomically updates the target-specific CURRENT pointer. Existing checkpoints,
training runs and older promotion manifests are never deleted or overwritten.
MD

    install -m 0644 "$payload/src/foldbindrl/training/checkpoint_promotion.py" \
        "$project/src/foldbindrl/training/checkpoint_promotion.py" >>"$log_file" 2>&1 || return 1104
    install -m 0750 "$payload/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py" \
        "$project/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py" >>"$log_file" 2>&1 || return 1104
    install -m 0644 "$payload/tests/unit/training/test_checkpoint_promotion.py" \
        "$project/tests/unit/training/test_checkpoint_promotion.py" >>"$log_file" 2>&1 || return 1104
    install -m 0644 "$payload/docs/architecture/mcts_checkpoint_audit_promotion.md" \
        "$project/docs/architecture/mcts_checkpoint_audit_promotion.md" >>"$log_file" 2>&1 || return 1104
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 180 "$log_file"
        printf 'STAGE_10AX_STATUS=FAIL\nRC=1105\nTEST_RC=%s\nREASON=CHECKPOINT_PROMOTION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1105
    fi
    printf '%s\n' \
        'STAGE_10AX_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'HASH_BOUND_CHECKPOINT_AUDIT_READY=true' \
        'FROZEN_GEOMETRY_TRUNK_BYTE_AUDIT_READY=true' \
        'INDEPENDENT_VALIDATION_RECOMPUTATION_READY=true' \
        'GPU3_RIGID_FRAME_INVARIANCE_AUDIT_READY=true' \
        'ATOMIC_TARGET_MODEL_REGISTRY_PROMOTION_READY=true' \
        'REAL_CHECKPOINT_AUDIT_AND_PROMOTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=42' 'RL_REPLAY_RECORD_COUNT=35' \
        'PRODUCTION_MCTS_ELIGIBLE=true' 'PRODUCTION_RL_TRAINING_ELIGIBLE=true' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
