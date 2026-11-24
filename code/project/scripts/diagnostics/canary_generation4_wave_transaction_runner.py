from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

from foldbindrl.mcts.generation4_wave_transaction_runner import run_generation4_wave_transaction


def h(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--authority", required=True)
    parser.add_argument("--ledger", required=True)
    args = parser.parse_args()
    authority = json.loads(Path(args.authority).read_text())
    ledger = json.loads(Path(args.ledger).read_text())

    def materialize(task, previous):
        if previous is not None:
            raise RuntimeError("wave0 unexpectedly requested a rewarded snapshot")
        return {"tree_id": task["tree_id"], "tree": {"task": dict(task)},
                "input_snapshot_sha256": h("input:" + task["tree_id"])}

    def search(ctx):
        if len(ctx["trees"]) != 32:
            raise RuntimeError("wave0 materialized tree count differs")
        return {"search_receipt_sha256": h("search")}

    def terminal(ctx):
        return {"terminal_evaluation_sha256": h("terminal"),
                "terminal_event_ids": [h("event")]}

    def backup(ctx):
        return {"exactly_once_ledger_sha256": h("backup-ledger"),
                "backup_ids": [h("backup")],
                "updated_tree_ids": [ctx["tasks"][0]["tree_id"]]}

    def replay(ctx):
        return {"replay_commit_sha256": h("replay")}

    def snapshots(ctx):
        return {"output_snapshots_by_tree": {
            task["tree_id"]: h("rewarded:" + task["tree_id"]) for task in ctx["tasks"]
        }}

    result = run_generation4_wave_transaction(
        authority=authority, coverage_ledger=ledger, wave_index=0,
        checkpoint_sha256=h("checkpoint"), task_materializer=materialize,
        search_stage=search, terminal_stage=terminal, backup_stage=backup,
        replay_stage=replay, rewarded_snapshot_stage=snapshots,
    )
    next_ledger = result["next_coverage_ledger"]
    if result["task_count"] != 32 or len(next_ledger["covered_tier_b_root_ids"]) != 22:
        raise RuntimeError("wave0 transaction coverage differs")
    if len(next_ledger["rewarded_snapshot_by_tree_id"]) != 32:
        raise RuntimeError("rewarded snapshot inventory differs")
    print(json.dumps({
        "status": "PASS",
        "contract": "stage121r3g-b-b-r23-tree-materializer-wave-transaction-canary-v1",
        "wave_index": 0, "materialized_tree_count": 32,
        "tier_a_tree_count": 10, "tier_b_tree_count": 22,
        "covered_tier_b_root_count": 22, "rewarded_snapshot_count": 32,
        "terminal_transaction_order_verified": True,
        "next_wave_activation_eligible": True,
        "isolated_canary_executed": True,
        "production_wave_started": False, "training_executed": False,
    }, sort_keys=True))


if __name__ == "__main__":
    main()
