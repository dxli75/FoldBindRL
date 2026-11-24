#!/usr/bin/env python3
"""Cache immutable value labels from completed production terminal evaluations."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.terminal.terminal_truth_ledger import (
    TerminalTruthLedgerError, build_terminal_truth_ledger,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "terminal_truth_ledgers"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise TerminalTruthLedgerError("content-addressed terminal-truth collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-evaluation-artifact", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = load_content_addressed(
            args.terminal_evaluation_artifact,
            "production-structure-terminal-evaluation-collection-v1",
        )
        document = build_terminal_truth_ledger(source, source_sha256=source_path.stem)
        if args.expected_record_count > 0 \
                and document["terminal_truth_record_count"] != args.expected_record_count:
            raise TerminalTruthLedgerError("terminal truth count differs from expectation")
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "terminal_truth_record_count": document["terminal_truth_record_count"],
            "negative_hard_gate_label_count": document["negative_hard_gate_label_count"],
            "continuous_interface_label_count": document["continuous_interface_label_count"],
            "value_supervision_record_count": document["value_supervision_record_count"],
            "policy_supervision_record_count": 0,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "terminal_truth_status": "COMPLETE",
            "native_backup_receipt_contract_status": "READY",
            "production_mcts_runner_status": document["production_mcts_runner_status"],
            "training_readiness": document["training_readiness"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (TerminalTruthLedgerError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
