"""Checkpoint adapter for the isolated delayed-credit V3 branch.

V3 deliberately retains the exact V2 network architecture.  Candidate files
therefore keep the provider-compatible V2 checkpoint contract while recording
the V3 training semantics explicitly in their metadata and isolated directory.
"""
from __future__ import annotations

import hashlib
import json
import os
import tempfile
from pathlib import Path
from typing import Any

import torch

from foldbindrl.model.three_class_conditional_policy_value import ThreeClassConditionalPolicyValueNetwork
from foldbindrl.training.mcts_joint_training import model_state_fingerprint

CONTRACT = "generation4-reward-v4-no-anchor-joint-policy-value-v2-checkpoint-v1"
REWARD_VERSION = "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
TRAINING_SCHEME = "ABC_BEST_ELIGIBLE_STEP_JOINT_POLICY_VALUE_V3_DELAYED_CREDIT"


def sha256_file(path: str | Path) -> str:
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def model_from_parent(parent_model: torch.nn.Module) -> tuple[ThreeClassConditionalPolicyValueNetwork, str]:
    if isinstance(parent_model, ThreeClassConditionalPolicyValueNetwork):
        model = ThreeClassConditionalPolicyValueNetwork()
        model.load_state_dict(parent_model.state_dict(), strict=True)
        return model, "STRICT_V3_CONTINUATION_ON_EXACT_V2_ARCHITECTURE"
    model = ThreeClassConditionalPolicyValueNetwork()
    model.load_base_state_dict_strict(parent_model.state_dict())
    return model, "STRICT_LEGACY_BASE_MIGRATION_WITH_FRESH_V2_ARCHITECTURE_HEADS"


def save_candidate(*, project: str | Path, model: ThreeClassConditionalPolicyValueNetwork,
                   parent_checkpoint: str | Path, parent_generation: int,
                   dataset_sha256: str, tensor_authority_sha256: str,
                   replay_record_count: int, optimizer_step_count: int,
                   stage_a_best_step: int, stage_b_best_step: int,
                   stage_c_best_step: int | None, stage_c_accepted: bool,
                   training_metrics: dict[str, Any]) -> tuple[Path, dict[str, Any]]:
    project = Path(project).resolve(); parent_checkpoint = Path(parent_checkpoint).resolve()
    if sha256_file(parent_checkpoint) != parent_checkpoint.stem:
        raise RuntimeError("parent checkpoint content address differs")
    metadata = {
        "contract": CONTRACT, "reward_version": REWARD_VERSION,
        "architecture": model.architecture,
        "failure_stage_classes": list(model.failure_stage_classes),
        "failure_stage_supervision": True,
        "generation": int(parent_generation) + 1,
        "parent_checkpoint_sha256": parent_checkpoint.stem,
        "dataset_sha256": str(dataset_sha256),
        "tensor_authority_sha256": str(tensor_authority_sha256),
        "rl_replay_record_count": int(replay_record_count),
        "optimizer_step_count": int(optimizer_step_count),
        "stage_a_best_step": int(stage_a_best_step),
        "stage_b_best_step": int(stage_b_best_step),
        "stage_c_best_step": None if stage_c_best_step is None else int(stage_c_best_step),
        "stage_c_accepted": bool(stage_c_accepted),
        "policy_weights_trained": True, "value_weights_trained": True,
        "geometry_trunk_frozen": False,
        "training_scheme": TRAINING_SCHEME,
        "policy_target": "ADVANTAGE_TILTED_BEHAVIOR_VISIT_SINGLE_CE",
        "delayed_structure_reward_credit": True,
        "q_action_head": "EXCLUDED",
        "training_metrics": training_metrics,
        "model_state_fingerprint": model_state_fingerprint(model),
    }
    root = project / "cache/generation4_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_quarantined_candidates"
    root.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=root, prefix="tmp.v3.", suffix=".pt"); os.close(fd)
    torch.save({"metadata": metadata, "model_state_dict": model.state_dict()}, temporary)
    digest = sha256_file(temporary); checkpoint = root / (digest + ".pt")
    if checkpoint.exists(): Path(temporary).unlink()
    else: os.replace(temporary, checkpoint)
    checkpoint.with_suffix(".json").write_text(json.dumps({**metadata, "checkpoint_sha256": digest}, sort_keys=True) + "\n")
    return checkpoint, metadata
