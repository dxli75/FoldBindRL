from __future__ import annotations

from collections import Counter
from typing import Any, Mapping, Sequence


CONTRACT = "generation4-cycle-wave-handoff-contract-v1"


class CycleHandoffError(RuntimeError):
    pass


def build_handoff(
    *, cycle_id: str, completed_wave_index: int,
    tree_results: Sequence[Mapping[str, Any]],
    previous_ledger: Mapping[str, Any], current_ledger: Mapping[str, Any],
    fresh_terminal_count: int, expanded_node_delta: int,
) -> dict[str, Any]:
    if completed_wave_index not in range(5):
        raise CycleHandoffError("cycle wave index is invalid")
    if len(tree_results) != 32:
        raise CycleHandoffError("cycle tree frontier inventory is incomplete")
    decisions = []
    seen = set()
    for row in tree_results:
        tree_id = str(row["tree_id"])
        status = str(row["tree_frontier_status"])
        if tree_id in seen or status not in {
            "EXPANDABLE", "RETRY_REQUIRED", "EXHAUSTED", "BLOCKED"
        }:
            raise CycleHandoffError("tree frontier decision is invalid")
        seen.add(tree_id)
        action = {
            "EXPANDABLE": "RESTORE_REWARDED_TREE",
            "RETRY_REQUIRED": "RESTORE_AND_PROBE_ONCE",
            "EXHAUSTED": "REPLACE_WITH_FRESH_SAME_TIER_ROOT",
            "BLOCKED": "FAIL_CLOSED",
        }[status]
        decisions.append({"tree_id": tree_id, "frontier_status": status,
                          "handoff_action": action})
    counts = Counter(x["frontier_status"] for x in decisions)
    old_ids = set(map(str, previous_ledger.get("issued_request_ids", ())))
    new_ids = set(map(str, current_ledger.get("issued_request_ids", ())))
    if not old_ids.issubset(new_ids):
        raise CycleHandoffError("terminal ledger is not cumulative")
    blocked = counts["BLOCKED"] > 0
    real_growth = int(expanded_node_delta) > 0 or int(fresh_terminal_count) > 0
    if not real_growth:
        blocked = True
    next_wave = completed_wave_index + 1 if completed_wave_index < 4 else None
    return {
        "contract": CONTRACT, "cycle_id": cycle_id,
        "completed_wave_index": completed_wave_index,
        "next_wave_index": next_wave,
        "tree_count": len(decisions),
        "frontier_status_counts": dict(sorted(counts.items())),
        "tree_handoff_decisions": decisions,
        "terminal_ledger_cumulative": True,
        "expanded_node_delta": int(expanded_node_delta),
        "fresh_terminal_count": int(fresh_terminal_count),
        "real_growth_gate_passed": real_growth,
        "next_wave_authority_eligible": next_wave is not None and not blocked,
        "rl_transaction_eligible": completed_wave_index == 4 and not blocked,
        "fail_closed": blocked,
    }

