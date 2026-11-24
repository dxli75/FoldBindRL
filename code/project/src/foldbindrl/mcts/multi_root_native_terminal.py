"""Global preflight and root routing for native terminal micro-batches."""

from __future__ import annotations

import hashlib
import math
from collections import defaultdict
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.interleaved_wave_contract import (
    TERMINAL_BACKUP_EVENT_CONTRACT,
    TerminalBackupEvent,
)
from foldbindrl.mcts.native_terminal_microbatch import (
    NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
    NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT,
    NativeTerminalBackupCommand,
    NativeTerminalMicrobatchError,
    apply_native_terminal_microbatch,
)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT = \
    "multi-root-native-terminal-microbatch-receipt-v1"


class MultiRootNativeTerminalError(ValueError):
    """Raised before any root is changed when global routing is invalid."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _validate_event(event: TerminalBackupEvent) -> None:
    core = {
        "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
        "candidate_id": event.candidate_id,
        "root_id": event.root_id,
        "search_path_fingerprint": event.search_path_fingerprint,
        "terminal_evaluation_sha256": event.terminal_evaluation_sha256,
        "terminal_status": event.terminal_status,
        "reward": float(event.reward),
    }
    if event.event_id != _sha(core):
        raise MultiRootNativeTerminalError("terminal event fingerprint differs")


def _validate_command(command: NativeTerminalBackupCommand) -> None:
    _validate_event(command.event)
    core = {
        "contract": NATIVE_TERMINAL_BACKUP_COMMAND_CONTRACT,
        "event_id": command.event.event_id,
        "search_path_node_ids": list(command.search_path_node_ids),
    }
    if command.command_fingerprint != _sha(core):
        raise MultiRootNativeTerminalError("native backup command fingerprint differs")
    if _sha(list(command.search_path_node_ids)) \
            != command.event.search_path_fingerprint:
        raise MultiRootNativeTerminalError("command path/event fingerprint differs")


def _preflight_group(
    tree: PackingPUCTTree,
    commands: Sequence[NativeTerminalBackupCommand],
) -> None:
    root_id = str(tree.task.get("root_id"))
    incumbent = set(getattr(tree, "applied_terminal_event_ids", set()))
    event_ids = [command.event.event_id for command in commands]
    if len(event_ids) != len(set(event_ids)) or incumbent.intersection(event_ids):
        raise MultiRootNativeTerminalError(
            "terminal event is duplicated or already applied"
        )
    value_deltas: dict[str, float] = defaultdict(float)
    for command in commands:
        _validate_command(command)
        if command.event.root_id != root_id:
            raise MultiRootNativeTerminalError("terminal event was routed to the wrong root")
        if not command.search_path_node_ids \
                or command.search_path_node_ids[0] != tree.root.node_id:
            raise MultiRootNativeTerminalError("terminal path does not start at routed root")
        try:
            path = tuple(tree.nodes[value] for value in command.search_path_node_ids)
        except KeyError as error:
            raise MultiRootNativeTerminalError(
                "terminal path contains an unknown routed-tree node"
            ) from error
        for parent, child in zip(path, path[1:], strict=False):
            if child.parent is not parent or child.action_from_parent is None \
                    or parent.children.get(child.action_from_parent.key) is not child:
                raise MultiRootNativeTerminalError(
                    "terminal path is not contiguous in the routed tree"
                )
        reward = float(command.event.reward)
        if not math.isfinite(reward) or not -1.0 <= reward <= 1.0:
            raise MultiRootNativeTerminalError("terminal reward is invalid")
        for node in path:
            value_deltas[node.node_id] += reward
    for node_id, delta in value_deltas.items():
        if not math.isfinite(tree.nodes[node_id].value_sum + delta):
            raise MultiRootNativeTerminalError(
                "multi-root backup would produce non-finite tree value"
            )


def apply_multi_root_native_terminal_microbatch(
    trees_by_root_id: Mapping[str, PackingPUCTTree],
    commands: Sequence[NativeTerminalBackupCommand],
) -> Mapping[str, Any]:
    """Globally validate the batch, then commit deterministic per-root updates."""
    trees = dict(trees_by_root_id)
    values = tuple(commands)
    if not trees or not values:
        raise MultiRootNativeTerminalError("trees and commands must both be non-empty")
    for key, tree in trees.items():
        if str(key) != str(tree.task.get("root_id")):
            raise MultiRootNativeTerminalError("tree mapping key differs from root identity")
    event_ids = [command.event.event_id for command in values]
    command_ids = [command.command_fingerprint for command in values]
    if len(event_ids) != len(set(event_ids)) or len(command_ids) != len(set(command_ids)):
        raise MultiRootNativeTerminalError("global terminal micro-batch contains duplicates")

    grouped: dict[str, list[NativeTerminalBackupCommand]] = defaultdict(list)
    for command in values:
        root_id = command.event.root_id
        if root_id not in trees:
            raise MultiRootNativeTerminalError("terminal event has no matching root tree")
        grouped[root_id].append(command)

    # Global phase 1: every root and every path is validated before any mutation.
    for root_id in sorted(grouped):
        _preflight_group(trees[root_id], grouped[root_id])

    tree_before = {
        root_id: {
            "nodes": {
                node_id: (node.visits, node.value_sum)
                for node_id, node in tree.nodes.items()
            },
            "native": int(getattr(tree, "native_terminal_backup_count", 0)),
            "events": set(getattr(tree, "applied_terminal_event_ids", set())),
        }
        for root_id, tree in trees.items() if root_id in grouped
    }
    receipts = []
    try:
        # Phase 2 cannot fail for physical validation reasons after global preflight.
        for root_id in sorted(grouped):
            receipts.append(apply_native_terminal_microbatch(
                trees[root_id], tuple(grouped[root_id]),
            ))
    except Exception as error:
        # This indicates an implementation invariant, not bad scientific input.
        # Restore simple scalar/set mutations so no cross-root partial commit survives.
        for root_id, before in tree_before.items():
            tree = trees[root_id]
            for node_id, (visits, value_sum) in before["nodes"].items():
                tree.nodes[node_id].visits = visits
                tree.nodes[node_id].value_sum = value_sum
            tree.native_terminal_backup_count = before["native"]
            tree.applied_terminal_event_ids = before["events"]
        raise MultiRootNativeTerminalError(
            f"unexpected per-root commit failure after global preflight: {error}"
        ) from error

    for receipt in receipts:
        if receipt.get("contract") != NATIVE_TERMINAL_MICROBATCH_RECEIPT_CONTRACT:
            raise MultiRootNativeTerminalError("per-root native receipt contract differs")
    core = {
        "contract": MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT,
        "root_count": len(grouped),
        "terminal_event_count": len(values),
        "continuous_reward_event_count": sum(
            command.event.terminal_status == "PASS_REWARD_READY" for command in values
        ),
        "negative_hard_gate_event_count": sum(
            command.event.terminal_status != "PASS_REWARD_READY" for command in values
        ),
        "root_ids": sorted(grouped),
        "event_ids": sorted(event_ids),
        "per_root_receipt_fingerprints": sorted(
            str(receipt["receipt_fingerprint"]) for receipt in receipts
        ),
        "per_root_receipts": receipts,
    }
    return {**core, "receipt_fingerprint": _sha(core)}


__all__ = [
    "MULTI_ROOT_NATIVE_TERMINAL_RECEIPT_CONTRACT",
    "MultiRootNativeTerminalError",
    "apply_multi_root_native_terminal_microbatch",
]
