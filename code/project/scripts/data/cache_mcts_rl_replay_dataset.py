#!/usr/bin/env python3
"""Reconstruct root inputs and cache MCTS policy/value replay supervision."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.native_terminal_backup import NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
from foldbindrl.training.policy_action_mask_authority import (
    effective_policy_action_mask,
    search_policy_action_mask_semantics,
)
from foldbindrl.training.mcts_rl_replay import (
    MCTS_RL_REPLAY_DATASET_CONTRACT,
    MCTSRLReplayConfig,
    MCTSRLReplayError,
    build_mcts_rl_replay_dataset,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_rl_replay_datasets"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSRLReplayError("content-addressed MCTS RL replay collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--native-backup-ledger", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--expected-record-count", required=True, type=int)
    parser.add_argument("--validation-scaffold-fraction", type=float, default=0.20)
    parser.add_argument("--seed", type=int, default=20260811)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        ledger_path, ledger = load_content_addressed(
            args.native_backup_ledger, NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
        )
        search_sha256 = str(ledger.get("source_search_run_sha256", ""))
        if len(search_sha256) != 64:
            raise MCTSRLReplayError("backup ledger source search identity is invalid")
        search_path = (
            args.project_root.resolve() / "cache" / "production_mcts_search_runs"
            / f"{search_sha256}.json"
        )
        loaded_search_path, search = load_content_addressed(
            search_path, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
        )
        if loaded_search_path.stem != search_sha256:
            raise MCTSRLReplayError("hash-bound source search identity differs")
        policy_action_mask_semantics = search_policy_action_mask_semantics(search)
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_inventory = {}
        for sample in samples:
            root_id = str(sample.base.root_id)
            effective = effective_policy_action_mask(
                sample, policy_action_mask_semantics,
            )
            legal_actions = {
                (int(position), "ACDEFGHIKLMNPQRSTVWY"[int(column)])
                for position, column in zip(*effective.nonzero(), strict=True)
            }
            if root_id in sample_inventory or not legal_actions:
                raise MCTSRLReplayError("tensorized root identity is duplicated or has no legal action")
            sample_inventory[root_id] = {
                "context_id": str(sample.base.context_id),
                "scaffold_id": str(sample.base.scaffold_id),
                "pose_id": str(sample.base.pose_id),
                "input_fingerprint": str(sample.base.encoded.input_fingerprint),
                "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
                "policy_action_mask_semantics": policy_action_mask_semantics,
                "sequence_length": int(sample.base.encoded.binder_features.shape[0]),
                "legal_actions": legal_actions,
            }
        paths = {
            "generalized_contexts": args.context_artifact.resolve(),
            "verified_contexts": args.verified_context_artifact.resolve(),
            "packing_roots": args.packing_root_artifact.resolve(),
            "packing_features": args.packing_feature_artifact.resolve(),
            "interaction_field": args.field_artifact.resolve(),
        }
        if any(not value.is_file() or len(value.stem) != 64 for value in paths.values()):
            raise MCTSRLReplayError("one or more replay source artifacts are missing")
        config = MCTSRLReplayConfig(
            seed=args.seed,
            validation_scaffold_fraction=args.validation_scaffold_fraction,
        )
        document = build_mcts_rl_replay_dataset(
            ledger=ledger,
            ledger_sha256=ledger_path.stem,
            sample_inventory=sample_inventory,
            source_artifact_sha256={key: value.stem for key, value in paths.items()},
            config=config,
        )
        if document["rl_replay_record_count"] != args.expected_record_count:
            raise MCTSRLReplayError("RL replay record count differs from expectation")
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "dataset_fingerprint": document["dataset_fingerprint"],
            "source_search_run_sha256": document["source_search_run_sha256"],
            "policy_action_mask_semantics": document["policy_action_mask_semantics"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
            "rl_replay_record_count": document["rl_replay_record_count"],
            "policy_supervision_record_count": document["policy_supervision_record_count"],
            "value_supervision_record_count": document["value_supervision_record_count"],
            "train_record_count": document["train_record_count"],
            "validation_record_count": document["validation_record_count"],
            "train_scaffold_count": document["train_scaffold_count"],
            "validation_scaffold_count": document["validation_scaffold_count"],
            "scaffold_group_split_verified": document["scaffold_group_split_verified"],
            "value_target_minimum": document["value_target_minimum"],
            "value_target_median": document["value_target_median"],
            "value_target_maximum": document["value_target_maximum"],
            "replay_status": document["replay_status"],
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSRLReplayError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
