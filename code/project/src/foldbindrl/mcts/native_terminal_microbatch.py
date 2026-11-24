"""Transactional exactly-once application of native terminal rewards to PUCT trees."""

from __future__ import annotations

import hashlib
import math
import re
from collections import defaultdict
from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree, SearchNode


NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT = "native-terminal-backup-command-v1"
NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT = "native-terminal-microbatch-receipt-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class NativeTerminalMicrobatchError(ValueError):
    """Raised before any tree mutation when a native backup batch is invalid."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise NativeTerminalMicrobatchError(
            f"{label} must be 64 lowercase hexadecimal characters"
        )
    return result


@dataclass(frozen=True)
class NativeTerminalBackupCommand:
    event: TerminalBackupEvent
    search_path_node_ids: tuple[str, ...]
    command_fingerprint: str

    @classmethod
    def create(
        cls, *, event: TerminalBackupEvent,
        search_path_node_ids: Sequence[str],
    ) -> "NativeTerminalBackupCommand":
        path = tuple(_hash(value, "search path node id") for value in search_path_node_ids)
        if not path or len(path) != len(set(path)):
            raise NativeTerminalMicrobatchError(
                "search path must be non-empty, ordered and acyclic"
            )
        if _sha(list(path)) != event.search_path_fingerprint:
            raise NativeTerminalMicrobatchError(
                "search path node identities differ from terminal event fingerprint"
            )
        core = {
            "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
            "event_id": event.event_id,
            "search_path_node_ids": list(path),
        }
        return cls(event=event, search_path_node_ids=path,
                   command_fingerprint=_sha(core))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
            "event": self.event.to_dict(),
            "search_path_node_ids": list(self.search_path_node_ids),
            "command_fingerprint": self.command_fingerprint,
        }


def _validate_tree_path(
    tree: PackingPUCTTree, command: NativeTerminalBackupCommand,
) -> tuple[SearchNode, ...]:
    if command.event.root_id != str(tree.task.get("root_id")):
        raise NativeTerminalMicrobatchError("terminal event root identity differs")
    if command.search_path_node_ids[0] != tree.root.node_id:
        raise NativeTerminalMicrobatchError("terminal backup path does not start at tree root")
    try:
        path = tuple(tree.nodes[value] for value in command.search_path_node_ids)
    except KeyError as error:
        raise NativeTerminalMicrobatchError(
            "terminal backup path contains an unknown node"
        ) from error
    for parent, child in zip(path, path[1:], strict=False):
        if child.parent is not parent or child.action_from_parent is None \
                or parent.children.get(child.action_from_parent.key) is not child:
            raise NativeTerminalMicrobatchError(
                "terminal backup path is not a contiguous tree path"
            )
    return path


def apply_native_terminal_microbatch(
    tree: PackingPUCTTree,
    commands: Sequence[NativeTerminalBackupCommand],
) -> Mapping[str, Any]:
    """Validate the complete batch, then atomically add native rewards to paths."""
    values = tuple(commands)
    if not values:
        raise NativeTerminalMicrobatchError("native terminal micro-batch must be non-empty")
    event_ids = [command.event.event_id for command in values]
    command_ids = [command.command_fingerprint for command in values]
    if len(event_ids) != len(set(event_ids)) or len(command_ids) != len(set(command_ids)):
        raise NativeTerminalMicrobatchError("native terminal micro-batch contains duplicates")
    incumbent = set(getattr(tree, "applied_terminal_event_ids", set()))
    duplicate = incumbent.intersection(event_ids)
    if duplicate:
        raise NativeTerminalMicrobatchError(
            "native terminal event was already applied to this tree"
        )

    # Phase 1: validate everything and build a mutation plan. No tree state changes.
    validated: list[tuple[NativeTerminalBackupCommand, tuple[SearchNode, ...]]] = []
    visit_deltas: dict[str, int] = defaultdict(int)
    value_deltas: dict[str, float] = defaultdict(float)
    for command in values:
        reward = float(command.event.reward)
        if not math.isfinite(reward) or not -1.0 <= reward <= 1.0:
            raise NativeTerminalMicrobatchError("native terminal reward is invalid")
        path = _validate_tree_path(tree, command)
        validated.append((command, path))
        for node in path:
            visit_deltas[node.node_id] += 1
            value_deltas[node.node_id] += reward

    for node_id, delta in value_deltas.items():
        node = tree.nodes[node_id]
        if not math.isfinite(node.value_sum + delta):
            raise NativeTerminalMicrobatchError("native backup would create non-finite value")

    root_visits_before = int(tree.root.visits)
    root_value_sum_before = float(tree.root.value_sum)
    native_before = int(getattr(tree, "native_terminal_backup_count", 0))

    # Phase 2: commit the prevalidated mutation plan.
    for node_id in sorted(visit_deltas):
        node = tree.nodes[node_id]
        node.visits += visit_deltas[node_id]
        node.value_sum += value_deltas[node_id]
    tree.native_terminal_backup_count = native_before + len(values)
    tree.applied_terminal_event_ids = incumbent.union(event_ids)

    node_updates = [{
        "node_id": node_id,
        "visit_delta": visit_deltas[node_id],
        "value_sum_delta": value_deltas[node_id],
    } for node_id in sorted(visit_deltas)]
    core = {
        "contract": NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT,
        "task_id": str(tree.task["task_id"]),
        "root_id": str(tree.task["root_id"]),
        "root_node_id": tree.root.node_id,
        "event_ids": sorted(event_ids),
        "command_fingerprints": sorted(command_ids),
        "native_terminal_backup_count_before": native_before,
        "native_terminal_backup_count_after": tree.native_terminal_backup_count,
        "root_visit_count_before": root_visits_before,
        "root_visit_count_after": tree.root.visits,
        "root_value_sum_before": root_value_sum_before,
        "root_value_sum_after": tree.root.value_sum,
        "updated_node_count": len(node_updates),
        "node_updates": node_updates,
    }
    return {**core, "receipt_fingerprint": _sha(core)}


__all__ = [
    "NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT",
    "NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT",
    "NativeTerminalBackupCommand", "NativeTerminalMicrobatchError",
    "apply_native_terminal_microbatch",
]
