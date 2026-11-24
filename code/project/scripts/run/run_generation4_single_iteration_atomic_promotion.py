#!/usr/bin/env python3
import argparse, hashlib, json, os, shutil
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.training.mcts_joint_training import MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT, model_state_fingerprint


def load(path):
    return json.loads(Path(path).read_text())


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def atomic_bytes(path, payload):
    path = Path(path)
    tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    tmp.write_bytes(payload)
    os.replace(tmp, path)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--result", type=Path, required=True)
    parser.add_argument("--iteration-id", required=True)
    parser.add_argument("--iteration-state", type=Path, required=True)
    parser.add_argument("--validation-result", type=Path, required=True)
    parser.add_argument("--formal-training-result", type=Path, required=True)
    parser.add_argument("--training-authority", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    gate_path = args.validation_result
    gate = load(gate_path)
    if gate.get("status") != "PASS" or not gate.get("promotion_preflight_eligible"):
        raise RuntimeError("R71 promotion preflight is not PASS")
    source = Path(gate["candidate_checkpoint"])
    if source.stem != gate["candidate_checkpoint_sha256"] or sha(source) != source.stem:
        raise RuntimeError("quarantined candidate identity differs")
    source_sidecar = load(source.with_suffix(".json"))
    source_payload = torch.load(source, map_location="cpu", weights_only=False)
    if source_payload.get("metadata") != {k: v for k, v in source_sidecar.items() if k != "checkpoint_sha256"}:
        raise RuntimeError("quarantined candidate metadata differs")
    registry = project / "releases/model_registry/pdl1_generic_v1"
    current_path = registry / "CURRENT.json"
    current_bytes = current_path.read_bytes()
    current = json.loads(current_bytes)
    if current.get("checkpoint_sha256") != gate["parent_checkpoint_sha256"]:
        raise RuntimeError("active checkpoint no longer equals independently validated parent")
    cycle_state = load(args.iteration_state)
    if cycle_state.get("contract") != "generation4-single-mcts-rl-iteration-state-v1" or cycle_state.get("iteration_id") != args.iteration_id or cycle_state.get("collection_count_required") != 1 or cycle_state.get("mcts_collection_completed") is not True or cycle_state.get("replay_committed") is not True:
        raise RuntimeError("single MCTS collection gate is not PASS")
    if cycle_state.get("training_completed") is not True or cycle_state.get("validation_completed") is not True or cycle_state.get("promotion_completed"):
        raise RuntimeError("single iteration training/validation state differs")
    training_authority = load(args.training_authority)
    if training_authority.get("status") != "PASS" or training_authority.get("cycle_id") != args.iteration_id or int(training_authority.get("completed_cycle_wave_index", -1)) != 0:
        raise RuntimeError("single iteration training authority differs")
    generation = int(current["generation"]) + 1
    model_state = source_payload["model_state_dict"]
    promoted_meta = {
        **source_payload["metadata"],
        "contract": MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
        "target_id": "pdl1_generic_v1",
        "generation": generation,
        "parent_checkpoint_sha256": gate["parent_checkpoint_sha256"],
        "source_quarantined_checkpoint_sha256": source.stem,
        "source_training_run_sha256": load(args.formal_training_result)["formal_training_run_sha256"],
        "source_replay_dataset_sha256": gate["training_dataset_sha256"],
        "source_tensor_authority_sha256": gate["tensor_authority_sha256"],
        "source_promotion_preflight_sha256": sha(gate_path),
        "rl_replay_record_count": int(training_authority["record_count"]),
        "cycle_id": args.iteration_id,
        "policy_weights_trained": True,
        "value_weights_trained": True,
        "geometry_trunk_frozen": False,
        "full_network_trained": True,
        "reward_version": "GENERATION4_STRUCTURE_ONLY_REWARD_V3",
        "promotion_eligible": True,
        "production_mcts_eligible": True,
        "production_rl_training_eligible": True,
    }
    checkpoints = project / "checkpoints/mcts_policy_value"
    checkpoints.mkdir(parents=True, exist_ok=True)
    temporary_checkpoint = checkpoints / f"tmp.r72.{os.getpid()}.pt"
    torch.save({"metadata": promoted_meta, "model_state_dict": model_state}, temporary_checkpoint)
    promoted_sha = sha(temporary_checkpoint)
    promoted_checkpoint = checkpoints / f"{promoted_sha}.pt"
    if promoted_checkpoint.exists():
        if sha(promoted_checkpoint) != promoted_sha:
            raise RuntimeError("promoted checkpoint collision")
        temporary_checkpoint.unlink()
    else:
        os.replace(temporary_checkpoint, promoted_checkpoint)
    promoted_sidecar = promoted_checkpoint.with_suffix(".json")
    sidecar_bytes = json.dumps({**promoted_meta, "checkpoint_sha256": promoted_sha}, sort_keys=True).encode() + b"\n"
    if promoted_sidecar.exists() and promoted_sidecar.read_bytes() != sidecar_bytes:
        raise RuntimeError("promoted checkpoint sidecar collision")
    if not promoted_sidecar.exists():
        atomic_bytes(promoted_sidecar, sidecar_bytes)
    model = ActivePolicyValueProvider.load_checkpoint(promoted_checkpoint, device="cpu").model
    fingerprint = model_state_fingerprint(model)
    if fingerprint != promoted_meta["model_state_fingerprint"]:
        raise RuntimeError("promoted checkpoint roundtrip fingerprint differs")
    manifest_core = {
        "contract": "promoted-mcts-policy-value-model-v1",
        "target_id": "pdl1_generic_v1",
        "generation": generation,
        "checkpoint_sha256": promoted_sha,
        "checkpoint_relative_path": f"checkpoints/mcts_policy_value/{promoted_sha}.pt",
        "model_state_fingerprint": fingerprint,
        "source_training_run_sha256": promoted_meta["source_training_run_sha256"],
        "source_replay_dataset_sha256": promoted_meta["source_replay_dataset_sha256"],
        "source_promotion_audit_sha256": promoted_meta["source_promotion_preflight_sha256"],
        "supersedes_promotion_manifest_sha256": current["promotion_manifest_sha256"],
        "promotion_status": "ACTIVE_FOR_NEXT_MCTS_CYCLE",
        "production_mcts_eligible": True,
        "production_rl_training_eligible": True,
    }
    manifest = {**manifest_core, "promotion_manifest_fingerprint": hashlib.sha256(canonical(manifest_core)).hexdigest()}
    manifest_bytes = canonical(manifest)
    manifest_sha = hashlib.sha256(manifest_bytes).hexdigest()
    manifest_path = registry / f"{manifest_sha}.json"
    if manifest_path.exists() and manifest_path.read_bytes() != manifest_bytes:
        raise RuntimeError("promotion manifest collision")
    if not manifest_path.exists():
        atomic_bytes(manifest_path, manifest_bytes)
    pointer = {
        "contract": "active-mcts-policy-value-model-pointer-v1",
        "target_id": "pdl1_generic_v1",
        "generation": generation,
        "promotion_manifest_sha256": manifest_sha,
        "checkpoint_sha256": promoted_sha,
        "model_state_fingerprint": fingerprint,
        "status": "ACTIVE",
    }
    backup = Path(f"/tmp/a_x/R72_CURRENT.backup.{os.getpid()}.json")
    backup.write_bytes(current_bytes)
    try:
        atomic_bytes(current_path, canonical(pointer))
        active = ActivePolicyValueProvider.load_active(project, "pdl1_generic_v1", device="cpu")
        if active.checkpoint_path != promoted_checkpoint or active.metadata["checkpoint_sha256"] != promoted_sha:
            raise RuntimeError("active provider did not resolve promoted checkpoint")
    except Exception:
        atomic_bytes(current_path, current_bytes)
        raise
    output = {
        "contract": "generation4-single-mcts-rl-atomic-promotion-v1",
        "status": "PASS",
        "previous_generation": int(current["generation"]),
        "promotion_generation": generation,
        "previous_checkpoint_sha256": current["checkpoint_sha256"],
        "source_quarantined_checkpoint_sha256": source.stem,
        "promoted_checkpoint": str(promoted_checkpoint),
        "promoted_checkpoint_sha256": promoted_sha,
        "model_state_fingerprint": fingerprint,
        "promotion_manifest": str(manifest_path),
        "promotion_manifest_sha256": manifest_sha,
        "active_model_pointer": str(current_path),
        "active_provider_roundtrip_verified": True,
        "production_binding_changed": True,
        "promotion_executed": True,
        "rollback_pointer_backup": str(backup),
        "next_cycle_activation_eligible": True,
        "next_cycle_checkpoint_sha256": promoted_sha,
        "next_cycle_started": False,
        "training_executed": True,
        "iteration_id": args.iteration_id,
        "training_record_count": int(training_authority["record_count"]),
        "next_stage": "GENERATION4_START_NEXT_SINGLE_MCTS_RL_ITERATION_FROM_PROMOTED_CHECKPOINT",
    }
    args.result.write_text(json.dumps(output, sort_keys=True) + "\n")
    print(json.dumps(output, sort_keys=True))


if __name__ == "__main__":
    main()
