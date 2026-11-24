#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.terminal.portfolio_terminal_evaluator import MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", type=Path, required=True)
    parser.add_argument("--fanout", type=Path, required=True)
    parser.add_argument("--terminal-evaluation", type=Path, required=True)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    project = args.project_root.resolve()
    fan = load(args.fanout)
    terminal_path, terminal = load_content_addressed(
        args.terminal_evaluation, MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT
    )
    if fan.get("contract") != "generation4-terminal-reward-path-fanout-v1":
        raise RuntimeError("source fanout authority differs")
    physical_count = int(fan.get("physical_candidate_count", -1))
    path_count = int(fan.get("search_path_count", -1))
    fan_records = fan.get("records")
    if physical_count < 1 or path_count < physical_count or not isinstance(fan_records, list) or len(fan_records) != path_count:
        raise RuntimeError("source fanout dynamic inventory differs")
    if int(terminal.get("candidate_count", -1)) != physical_count:
        raise RuntimeError("terminal/fanout physical candidate inventory differs")
    decisions = {str(row["candidate_id"]): row for row in terminal.get("decisions", [])}
    if len(decisions) != physical_count:
        raise RuntimeError("terminal decision inventory differs")
    records = []
    for row in fan_records:
        decision = decisions.get(str(row["candidate_id"]))
        if decision is None:
            raise RuntimeError("fanout candidate decision is absent")
        records.append({
            **row,
            "terminal_decision_fingerprint": decision["decision_fingerprint"],
            "terminal_status": decision["terminal_status"],
            "terminal_reward": float(decision["terminal_reward"]),
            "backup_ready": bool(decision["backup_ready"]),
            "native_backup_status": "PENDING_EXACTLY_ONCE_LEDGER_COMMIT" if decision["backup_ready"] else "BLOCKED_BY_EVIDENCE_GATE",
        })
    if len(records) != path_count or len({str(row["request_id"]) for row in records}) != path_count:
        raise RuntimeError("reward fanout path inventory differs")
    core = {
        "contract": "generation4-terminal-reward-path-fanout-plan-v1",
        "status": "PASS",
        "source_fanout_sha256": args.fanout.stem,
        "source_terminal_evaluation_sha256": terminal_path.stem,
        "physical_candidate_count": physical_count,
        "search_path_count": path_count,
        "backup_ready_path_count": sum(row["backup_ready"] for row in records),
        "records": records,
        "native_backup_executed": False,
        "rewarded_snapshot_committed": False,
    }
    payload = canonical(core)
    digest = hashlib.sha256(payload).hexdigest()
    path = project / "cache/generation4_terminal_reward_fanout_plans" / f"{digest}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.read_bytes() != payload:
        raise RuntimeError("content-addressed fanout collision")
    if args.write and not path.exists():
        temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, path)
    print(json.dumps({
        "status": "PASS",
        "physical_candidate_count": physical_count,
        "search_path_count": path_count,
        "backup_ready_path_count": core["backup_ready_path_count"],
        "artifact_sha256": digest,
        "cache_path": str(path),
        "roundtrip_verified": args.write and sha256_file(path) == digest,
    }, sort_keys=True))


if __name__ == "__main__":
    main()
