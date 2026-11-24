"""Build and atomically route native terminal backup commands across wave roots."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from foldbindrl.mcts.interleaved_wave_contract import TerminalBackupEvent
from foldbindrl.mcts.multi_root_native_terminal import (
    apply_multi_root_native_terminal_microbatch,
)
from foldbindrl.mcts.native_terminal_microbatch import NativeTerminalBackupCommand
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT = \
    "interleaved-native-terminal-backup-commit-v1"


class InterleavedNativeBackupCommitError(ValueError):
    """Raised before a terminal event is committed when provenance is inconsistent."""


def commands_from_terminal_evaluations(
    terminal: Mapping[str, Any], *, terminal_evaluation_sha256: str,
) -> tuple[NativeTerminalBackupCommand, ...]:
    decisions = terminal.get("decisions")
    if not isinstance(decisions, list) or not decisions \
            or int(terminal.get("candidate_count", -1)) != len(decisions) \
            or int(terminal.get("backup_ready_count", -1)) != len(decisions):
        raise InterleavedNativeBackupCommitError("terminal decision inventory differs")
    commands = []
    for decision in decisions:
        pending = decision.get("pending_backup_payload")
        path = decision.get("search_path_node_ids")
        if not isinstance(pending, Mapping) or not isinstance(path, list) or not path:
            raise InterleavedNativeBackupCommitError("terminal backup path is absent")
        if pending.get("candidate_id") != decision.get("candidate_id") \
                or pending.get("root_id") != decision.get("root_id") \
                or pending.get("search_path_node_ids") != path \
                or pending.get("path_fingerprint") != decision.get("path_fingerprint") \
                or pending.get("terminal_node_id") != path[-1] \
                or pending.get("source_terminal_decision_fingerprint") \
                    != decision.get("decision_fingerprint"):
            raise InterleavedNativeBackupCommitError("terminal pending payload identity differs")
        value = float(pending.get("target_value"))
        if value != float(decision.get("backup_value")):
            raise InterleavedNativeBackupCommitError("terminal target value differs")
        event = TerminalBackupEvent.create(
            candidate_id=str(decision["candidate_id"]),
            root_id=str(decision["root_id"]),
            search_path_fingerprint=str(decision["path_fingerprint"]),
            terminal_evaluation_sha256=terminal_evaluation_sha256,
            terminal_status=str(decision["terminal_status"]),
            reward=value,
        )
        commands.append(NativeTerminalBackupCommand.create(
            event=event, search_path_node_ids=path,
        ))
    if len({value.event.event_id for value in commands}) != len(commands):
        raise InterleavedNativeBackupCommitError("terminal event identity is duplicated")
    return tuple(commands)


def commit_terminal_evaluations(
    trees_by_root_id: Mapping[str, PackingPUCTTree],
    terminal: Mapping[str, Any], *, terminal_evaluation_sha256: str,
) -> tuple[tuple[NativeTerminalBackupCommand, ...], Mapping[str, Any]]:
    commands = commands_from_terminal_evaluations(
        terminal, terminal_evaluation_sha256=terminal_evaluation_sha256,
    )
    receipt = apply_multi_root_native_terminal_microbatch(trees_by_root_id, commands)
    if int(receipt.get("terminal_event_count", -1)) != len(commands):
        raise InterleavedNativeBackupCommitError("native receipt event count differs")
    return commands, receipt


__all__ = [
    "INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT",
    "InterleavedNativeBackupCommitError",
    "commands_from_terminal_evaluations", "commit_terminal_evaluations",
]
