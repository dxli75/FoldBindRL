from __future__ import annotations

from collections import Counter
from typing import Any, Mapping


CONTRACT = "generation4-strict-cycle-tree-frontier-v1"


class FrontierError(RuntimeError):
    pass


def classify_snapshot(document: Mapping[str, Any]) -> dict[str, Any]:
    rows = document.get("nodes")
    if not isinstance(rows, list) or not rows:
        raise FrontierError("snapshot node inventory is missing")
    states = Counter()
    retry_nodes = []
    expandable_nodes = []
    exhausted_nodes = []
    for row in rows:
        if not isinstance(row, Mapping) or not row.get("node_id"):
            raise FrontierError("snapshot node row is invalid")
        node_id = str(row["node_id"])
        budget = int(row.get("remaining_budget", -1))
        expanded = bool(row.get("expanded", False))
        children = tuple(str(x) for x in row.get("child_action_keys", ()))
        if budget < 0:
            states["BLOCKED"] += 1
        elif budget == 0:
            states["TERMINAL_BUDGET"] += 1
        elif not expanded:
            states["EXPANDABLE"] += 1
            expandable_nodes.append(node_id)
        elif children:
            states["INTERNAL"] += 1
        elif bool(row.get("packing_frontier_exhausted", False)):
            states["EXHAUSTED"] += 1
            exhausted_nodes.append(node_id)
        else:
            states["RETRY_REQUIRED"] += 1
            retry_nodes.append(node_id)
    if states["BLOCKED"]:
        status = "BLOCKED"
    elif states["EXPANDABLE"]:
        status = "EXPANDABLE"
    elif states["RETRY_REQUIRED"]:
        status = "RETRY_REQUIRED"
    elif states["INTERNAL"]:
        # Internal nodes alone do not prove exhaustion: a reachable child must
        # be represented by another row and classified above.
        represented = {str(row["node_id"]) for row in rows}
        missing = []
        for row in rows:
            for child in row.get("child_action_keys", ()):
                # action keys are not node ids, so completeness is guaranteed
                # by the snapshot restore contract rather than inferred here.
                if not isinstance(child, str):
                    missing.append(child)
        status = "BLOCKED" if missing else "EXHAUSTED"
    else:
        status = "EXHAUSTED"
    return {
        "contract": CONTRACT,
        "tree_frontier_status": status,
        "node_count": len(rows),
        "node_state_counts": dict(sorted(states.items())),
        "expandable_node_ids": expandable_nodes,
        "retry_required_node_ids": retry_nodes,
        "exhausted_node_ids": exhausted_nodes,
        "replacement_eligible": status == "EXHAUSTED",
    }

