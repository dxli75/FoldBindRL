from __future__ import annotations

import hashlib
import json
from types import SimpleNamespace

from foldbindrl.mcts.per_tier_resumable_search_wave import (
    execute_per_tier_resumable_search_wave,
)
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger


def main() -> None:
    calls: list[tuple[int, int, int]] = []

    def fake_execute_wave(**kwargs):
        trees = list(kwargs["trees"])
        simulations = int(kwargs["simulations_per_root"])
        terminal_budget = int(kwargs["terminal_candidate_budget"])
        calls.append((len(trees), simulations, terminal_budget))
        ledger = kwargs["ledger"]
        return {
            "contract": "resumable-packing-puct-wave-result-v1",
            "status": "PASS",
            "per_root_results": [
                {"root_id": tree.task["root_id"], "simulations": simulations}
                for tree in trees
            ],
            "tree_snapshots": [
                {
                    "root_id": tree.task["root_id"],
                    "snapshot_fingerprint": hashlib.sha256(
                        tree.task["root_id"].encode("utf-8")
                    ).hexdigest(),
                }
                for tree in trees
            ],
            "terminal_requests": [],
            "terminal_candidate_ledger": ledger.to_dict(),
            "internal_node_evidence": {"records": []},
        }

    trees = [
        SimpleNamespace(task={"root_id": f"tier-a-{index:02d}", "root_tier": "A"})
        for index in range(10)
    ] + [
        SimpleNamespace(task={"root_id": f"tier-b-{index:03d}", "root_tier": "B"})
        for index in range(22)
    ]
    result = execute_per_tier_resumable_search_wave(
        trees=trees,
        encode_leaf=lambda *_: None,
        infer_batch=lambda _: [],
        ledger=TerminalCandidateLedger.create(run_id="canary"),
        target_id="target",
        cycle_id="cycle",
        run_id="canary",
        wave_index=0,
        checkpoint_sha256="checkpoint",
        search_workplan_sha256="workplan",
        inference_batch_size=8,
        maximum_candidates_per_root=2,
        execute_wave=fake_execute_wave,
    )
    if calls != [(10, 12, 20), (22, 4, 44)]:
        raise RuntimeError(f"unexpected per-tier calls: {calls!r}")
    if result["total_simulation_count"] != 208:
        raise RuntimeError("full-wave simulation count differs")
    if len(result["tree_snapshots"]) != 32:
        raise RuntimeError("snapshot count differs")

    print(
        json.dumps(
            {
                "status": "PASS",
                "contract": "stage121r3g-b-b-r22-per-tier-resumable-executor-canary-v1",
                "tier_a_tree_count": 10,
                "tier_b_tree_count": 22,
                "tier_a_simulations_per_root": 12,
                "tier_b_simulations_per_root": 4,
                "total_simulation_count": 208,
                "tier_execution_order": ["A", "B"],
                "snapshot_count": 32,
                "isolated_canary_executed": True,
                "production_wave_started": False,
                "training_executed": False,
            },
            sort_keys=True,
        )
    )


if __name__ == "__main__":
    main()
