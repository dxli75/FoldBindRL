from __future__ import annotations

import hashlib
import json
from collections.abc import Mapping, Sequence
from typing import Any

CONTRACT = "generation4-complete-terminal-request-inventory-v1"
TERMINAL_REQUEST_CONTRACT = "mcts-novel-terminal-structure-request-v1"


class Generation4TerminalRequestInventoryError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode()).hexdigest()


def _path(node_id: str, nodes: Mapping[str, Mapping[str, Any]]) -> list[str]:
    result: list[str] = []
    current: str | None = node_id
    while current is not None:
        if current in result or current not in nodes:
            raise Generation4TerminalRequestInventoryError("snapshot node ancestry is invalid")
        result.append(current)
        parent = nodes[current].get("parent_node_id")
        current = None if parent is None else str(parent)
    result.reverse()
    return result


def build_complete_terminal_request_inventory(
    *, tree_snapshots: Sequence[Mapping[str, Any]],
) -> dict[str, Any]:
    requests: list[dict[str, Any]] = []
    seen_nodes: set[str] = set()
    per_root: dict[str, int] = {}
    for snapshot in tree_snapshots:
        rows = snapshot.get("nodes")
        if not isinstance(rows, list) or not rows:
            raise Generation4TerminalRequestInventoryError("snapshot node inventory is absent")
        nodes = {str(row["node_id"]): row for row in rows}
        if len(nodes) != len(rows):
            raise Generation4TerminalRequestInventoryError("snapshot node identities collide")
        root_id = str(snapshot["root_id"])
        emitted = 0
        candidates = [row for row in rows if row.get("mutation_history") and row.get(
            "terminal_compatible_packing_fingerprints"
        )]
        candidates.sort(key=lambda row: (
            -int(row.get("visits", 0)),
            -(float(row.get("value_sum", 0.0)) / int(row["visits"]) if int(row.get("visits", 0)) else 0.0),
            str(row["node_id"]),
        ))
        for row in candidates:
            node_id = str(row["node_id"])
            context_id = str(row["context_id"])
            sequence = str(row["sequence"])
            context_sequence_key = _sha({
                "contract": "interleaved-context-sequence-key-v1",
                "context_id": context_id,
                "sequence": sequence,
            })
            if node_id in seen_nodes:
                continue
            path = _path(node_id, nodes)
            identity = {
                "contract": "mcts-novel-terminal-request-identity-v1",
                "task_id": str(snapshot["task_id"]),
                "node_id": node_id,
                "sequence": sequence,
                "path_fingerprint": _sha(path),
            }
            visits = int(row.get("visits", 0))
            mean_value = float(row.get("value_sum", 0.0)) / visits if visits else 0.0
            requests.append({
                "contract": TERMINAL_REQUEST_CONTRACT,
                "request_id": _sha(identity),
                "task_id": str(snapshot["task_id"]),
                "tree_id": str(snapshot.get("tree_id", "")),
                "root_id": root_id,
                "context_id": context_id,
                "scaffold_id": str(snapshot.get("scaffold_id", "")),
                "pose_id": str(snapshot.get("pose_id", "")),
                "node_id": node_id,
                "context_sequence_key": context_sequence_key,
                "sequence": sequence,
                "mutation_history": [list(value) for value in row["mutation_history"]],
                "remaining_budget": int(row["remaining_budget"]),
                "terminal_compatible_packing_fingerprints": list(
                    row["terminal_compatible_packing_fingerprints"]
                ),
                "search_path_node_ids": path,
                "path_fingerprint": _sha(path),
                "node_visit_count": visits,
                "node_mean_current_value": mean_value,
                "node_mean_bootstrap_value": mean_value,
                "structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
                "native_terminal_backup_status": "BLOCKED_PENDING_TERMINAL_TRUTH",
            })
            seen_nodes.add(node_id)
            emitted += 1
        per_root[root_id] = emitted
    requests.sort(key=lambda row: (str(row["root_id"]), -int(row["node_visit_count"]), str(row["node_id"])))
    physical_evaluation_keys = sorted({str(row["context_sequence_key"]) for row in requests})
    core = {
        "contract": CONTRACT,
        "status": "PASS",
        "tree_count": len(tree_snapshots),
        "terminal_request_count": len(requests),
        "physical_evaluation_count": len(physical_evaluation_keys),
        "duplicate_path_reuse_count": len(requests) - len(physical_evaluation_keys),
        "physical_evaluation_keys": physical_evaluation_keys,
        "per_root_terminal_request_count": per_root,
        "terminal_requests": requests,
        "terminal_request_limits_applied": False,
    }
    return {**core, "inventory_fingerprint": _sha(core)}


__all__ = ["CONTRACT", "Generation4TerminalRequestInventoryError", "build_complete_terminal_request_inventory"]
