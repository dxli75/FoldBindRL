#!/usr/bin/env python3
"""Cache a root-balanced cumulative replay dataset from completed cycle replays."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.training.cumulative_replay import (
    CumulativeReplayError,
    build_cumulative_replay_dataset,
)
from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "cumulative_mcts_rl_replay_datasets"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise CumulativeReplayError("content-addressed cumulative replay collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--replay-dataset", required=True, type=Path, action="append")
    parser.add_argument("--minimum-source-count", type=int, default=2)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        resolved = sorted({value.resolve() for value in args.replay_dataset})
        if len(resolved) < args.minimum_source_count or args.minimum_source_count < 2:
            raise CumulativeReplayError("not enough distinct source replay datasets")
        datasets = []
        for path in resolved:
            loaded_path, document = load_content_addressed(
                path, MCTS_RL_REPLAY_DATASET_CONTRACT,
            )
            datasets.append((loaded_path.stem, document))
        cumulative = build_cumulative_replay_dataset(datasets=datasets)
        output = digest = None
        roundtrip = False
        if args.write:
            output, digest, roundtrip = _write(args.project_root, cumulative)
        print(json.dumps({
            "status": "PASS",
            "target_id": cumulative["target_id"],
            "artifact_sha256": digest,
            "cache_path": str(output) if output else None,
            "dataset_fingerprint": cumulative["dataset_fingerprint"],
            "source_replay_dataset_count": cumulative["source_replay_dataset_count"],
            "source_record_count_before_exact_deduplication": cumulative[
                "source_record_count_before_exact_deduplication"
            ],
            "exact_duplicate_record_count": cumulative["exact_duplicate_record_count"],
            "unique_root_count": cumulative["unique_root_count"],
            "native_terminal_tree_backup_count": cumulative["native_terminal_tree_backup_count"],
            "rl_replay_record_count": cumulative["rl_replay_record_count"],
            "policy_supervision_record_count": cumulative["policy_supervision_record_count"],
            "value_supervision_record_count": cumulative["value_supervision_record_count"],
            "train_record_count": cumulative["train_record_count"],
            "validation_record_count": cumulative["validation_record_count"],
            "train_scaffold_count": cumulative["train_scaffold_count"],
            "validation_scaffold_count": cumulative["validation_scaffold_count"],
            "root_balanced_sample_weighting": cumulative["root_balanced_sample_weighting"],
            "scaffold_group_split_verified": cumulative["scaffold_group_split_verified"],
            "cumulative_replay_status": cumulative["cumulative_replay_status"],
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (CumulativeReplayError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
