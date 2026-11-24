#!/usr/bin/env python3
"""Commit evaluated MCTS portfolio terminals to persisted search paths exactly once."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.native_terminal_backup import (
    NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
    NativeTerminalBackupError,
    build_native_terminal_backup_ledger,
)
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.mcts.production_workplan import PRODUCTION_MCTS_WORKPLAN_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "native_terminal_backup_ledgers"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    for existing_path in sorted(root.glob("*.json")):
        existing = json.loads(existing_path.read_text(encoding="utf-8"))
        if existing.get("contract") != NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT:
            continue
        if existing.get("source_search_run_sha256") == document["source_search_run_sha256"]:
            if existing_path.read_bytes() == payload:
                return existing_path, digest, sha256_file(existing_path) == digest
            raise NativeTerminalBackupError(
                "source search already has a different native terminal backup ledger"
            )
    if output.exists() and output.read_bytes() != payload:
        raise NativeTerminalBackupError("content-addressed native backup ledger collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--portfolio-artifact", required=True, type=Path)
    parser.add_argument("--terminal-evaluation-artifact", required=True, type=Path)
    parser.add_argument("--expected-backup-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        search_path, search = load_content_addressed(
            args.search_run, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
        )
        workplan_path, workplan = load_content_addressed(
            args.search_workplan, PRODUCTION_MCTS_WORKPLAN_CONTRACT,
        )
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio_artifact, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        terminal_path, terminal = load_content_addressed(
            args.terminal_evaluation_artifact, MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
        )
        document = build_native_terminal_backup_ledger(
            search=search,
            search_sha256=search_path.stem,
            workplan=workplan,
            workplan_sha256=workplan_path.stem,
            portfolio=portfolio,
            portfolio_sha256=portfolio_path.stem,
            terminal=terminal,
            terminal_sha256=terminal_path.stem,
        )
        if document["native_terminal_tree_backup_count"] != args.expected_backup_count:
            raise NativeTerminalBackupError("native terminal backup count differs from expectation")
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "ledger_fingerprint": document["ledger_fingerprint"],
            "candidate_count": document["candidate_count"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
            "distinct_backed_up_search_count": document["distinct_backed_up_search_count"],
            "distinct_backed_up_root_count": document["distinct_backed_up_root_count"],
            "distinct_backed_up_node_count": document["distinct_backed_up_node_count"],
            "terminal_status_counts": document["terminal_status_counts"],
            "negative_hard_gate_backup_count": document["negative_hard_gate_backup_count"],
            "continuous_reward_backup_count": document["continuous_reward_backup_count"],
            "exactly_once_backup_status": document["exactly_once_backup_status"],
            "native_terminal_search_path_backup_status": document[
                "native_terminal_search_path_backup_status"
            ],
            "policy_supervision_record_count": document["policy_supervision_record_count"],
            "rl_replay_record_count": 0,
            "production_mcts_eligible": document["production_mcts_eligible"],
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (NativeTerminalBackupError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
