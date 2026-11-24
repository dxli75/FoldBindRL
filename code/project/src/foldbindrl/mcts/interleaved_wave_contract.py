"""Immutable contracts for interleaved MCTS search/evaluation/backup waves."""

from __future__ import annotations

import hashlib
import math
import re
from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


INTERLEAVED_WAVE_REQUEST_CONTRACT = "interleaved-mcts-wave-request-v1"
TERMINAL_BACKUP_EVENT_CONTRACT = "interleaved-terminal-backup-event-v1"
INTERLEAVED_WAVE_COMMIT_CONTRACT = "interleaved-mcts-wave-commit-v1"
INTERLEAVED_RUN_LEDGER_CONTRACT = "interleaved-mcts-run-ledger-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InterleavedWaveError(ValueError):
    """Raised when a wave or backup identity chain is not reproducible."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str, *, optional: bool = False) -> str | None:
    if value is None and optional:
        return None
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InterleavedWaveError(f"{label} must be 64 lowercase hexadecimal characters")
    return result


def _text(value: object, label: str) -> str:
    result = str(value).strip()
    if not result:
        raise InterleavedWaveError(f"{label} must be non-empty")
    return result


@dataclass(frozen=True)
class InterleavedWaveRequest:
    target_id: str
    cycle_id: str
    run_id: str
    wave_index: int
    search_workplan_sha256: str
    checkpoint_sha256: str
    parent_tree_snapshot_sha256: str | None
    simulation_budget: int
    terminal_candidate_budget: int
    request_fingerprint: str

    @classmethod
    def create(
        cls, *, target_id: str, cycle_id: str, run_id: str, wave_index: int,
        search_workplan_sha256: str, checkpoint_sha256: str,
        parent_tree_snapshot_sha256: str | None,
        simulation_budget: int, terminal_candidate_budget: int,
    ) -> "InterleavedWaveRequest":
        if isinstance(wave_index, bool) or wave_index < 0:
            raise InterleavedWaveError("wave_index must be a non-negative integer")
        if isinstance(simulation_budget, bool) or simulation_budget < 1:
            raise InterleavedWaveError("simulation_budget must be positive")
        if isinstance(terminal_candidate_budget, bool) or terminal_candidate_budget < 1:
            raise InterleavedWaveError("terminal_candidate_budget must be positive")
        parent = _hash(parent_tree_snapshot_sha256, "parent tree snapshot", optional=True)
        if wave_index == 0 and parent is not None:
            raise InterleavedWaveError("wave zero cannot have a parent tree snapshot")
        if wave_index > 0 and parent is None:
            raise InterleavedWaveError("a later wave requires a parent tree snapshot")
        identity = {
            "contract": INTERLEAVED_WAVE_REQUEST_CONTRACT,
            "target_id": _text(target_id, "target_id"),
            "cycle_id": _text(cycle_id, "cycle_id"),
            "run_id": _text(run_id, "run_id"),
            "wave_index": int(wave_index),
            "search_workplan_sha256": _hash(search_workplan_sha256, "search workplan"),
            "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
            "parent_tree_snapshot_sha256": parent,
            "simulation_budget": int(simulation_budget),
            "terminal_candidate_budget": int(terminal_candidate_budget),
        }
        return cls(**{key: value for key, value in identity.items() if key != "contract"},
                   request_fingerprint=_sha(identity))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": INTERLEAVED_WAVE_REQUEST_CONTRACT,
            "target_id": self.target_id, "cycle_id": self.cycle_id,
            "run_id": self.run_id, "wave_index": self.wave_index,
            "search_workplan_sha256": self.search_workplan_sha256,
            "checkpoint_sha256": self.checkpoint_sha256,
            "parent_tree_snapshot_sha256": self.parent_tree_snapshot_sha256,
            "simulation_budget": self.simulation_budget,
            "terminal_candidate_budget": self.terminal_candidate_budget,
            "request_fingerprint": self.request_fingerprint,
        }


@dataclass(frozen=True)
class TerminalBackupEvent:
    candidate_id: str
    root_id: str
    search_path_fingerprint: str
    terminal_evaluation_sha256: str
    terminal_status: str
    reward: float
    event_id: str

    @classmethod
    def create(
        cls, *, candidate_id: str, root_id: str, search_path_fingerprint: str,
        terminal_evaluation_sha256: str, terminal_status: str, reward: float,
    ) -> "TerminalBackupEvent":
        reward_value = float(reward)
        if not math.isfinite(reward_value) or not -1.0 <= reward_value <= 1.0:
            raise InterleavedWaveError("terminal reward must be finite inside [-1, 1]")
        core = {
            "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
            "candidate_id": _text(candidate_id, "candidate_id"),
            "root_id": _text(root_id, "root_id"),
            "search_path_fingerprint": _hash(search_path_fingerprint, "search path"),
            "terminal_evaluation_sha256": _hash(
                terminal_evaluation_sha256, "terminal evaluation"
            ),
            "terminal_status": _text(terminal_status, "terminal_status"),
            "reward": reward_value,
        }
        return cls(**{key: value for key, value in core.items() if key != "contract"},
                   event_id=_sha(core))

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": TERMINAL_BACKUP_EVENT_CONTRACT,
            "candidate_id": self.candidate_id, "root_id": self.root_id,
            "search_path_fingerprint": self.search_path_fingerprint,
            "terminal_evaluation_sha256": self.terminal_evaluation_sha256,
            "terminal_status": self.terminal_status, "reward": self.reward,
            "event_id": self.event_id,
        }


@dataclass(frozen=True)
class InterleavedWaveCommit:
    request_fingerprint: str
    wave_index: int
    input_tree_snapshot_sha256: str | None
    output_tree_snapshot_sha256: str
    backup_events: tuple[TerminalBackupEvent, ...]
    commit_fingerprint: str

    @classmethod
    def create(
        cls, *, request: InterleavedWaveRequest,
        output_tree_snapshot_sha256: str,
        backup_events: Sequence[TerminalBackupEvent],
    ) -> "InterleavedWaveCommit":
        events = tuple(backup_events)
        if not events:
            raise InterleavedWaveError("a committed wave requires terminal backup events")
        event_ids = [event.event_id for event in events]
        if len(event_ids) != len(set(event_ids)):
            raise InterleavedWaveError("a terminal event cannot be backed up twice in one wave")
        core = {
            "contract": INTERLEAVED_WAVE_COMMIT_CONTRACT,
            "request_fingerprint": request.request_fingerprint,
            "wave_index": request.wave_index,
            "input_tree_snapshot_sha256": request.parent_tree_snapshot_sha256,
            "output_tree_snapshot_sha256": _hash(
                output_tree_snapshot_sha256, "output tree snapshot"
            ),
            "backup_event_ids": sorted(event_ids),
        }
        return cls(
            request_fingerprint=request.request_fingerprint,
            wave_index=request.wave_index,
            input_tree_snapshot_sha256=request.parent_tree_snapshot_sha256,
            output_tree_snapshot_sha256=str(core["output_tree_snapshot_sha256"]),
            backup_events=events,
            commit_fingerprint=_sha(core),
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": INTERLEAVED_WAVE_COMMIT_CONTRACT,
            "request_fingerprint": self.request_fingerprint,
            "wave_index": self.wave_index,
            "input_tree_snapshot_sha256": self.input_tree_snapshot_sha256,
            "output_tree_snapshot_sha256": self.output_tree_snapshot_sha256,
            "backup_events": [event.to_dict() for event in self.backup_events],
            "native_terminal_backup_count": len(self.backup_events),
            "commit_fingerprint": self.commit_fingerprint,
        }


def validate_commit_chain(
    requests: Sequence[InterleavedWaveRequest],
    commits: Sequence[InterleavedWaveCommit],
) -> Mapping[str, Any]:
    request_values = tuple(requests)
    commit_values = tuple(commits)
    if not request_values or len(request_values) != len(commit_values):
        raise InterleavedWaveError("request/commit wave counts must be equal and non-zero")
    event_ids: set[str] = set()
    checkpoint = request_values[0].checkpoint_sha256
    run_id = request_values[0].run_id
    previous_output = None
    total_events = 0
    for index, (request, commit) in enumerate(zip(request_values, commit_values, strict=True)):
        if request.wave_index != index or commit.wave_index != index:
            raise InterleavedWaveError("wave indices must be contiguous from zero")
        if request.run_id != run_id or request.checkpoint_sha256 != checkpoint:
            raise InterleavedWaveError("run identity and checkpoint must stay frozen across waves")
        if request.parent_tree_snapshot_sha256 != previous_output \
                or commit.input_tree_snapshot_sha256 != previous_output:
            raise InterleavedWaveError("interleaved tree snapshot chain differs")
        if commit.request_fingerprint != request.request_fingerprint:
            raise InterleavedWaveError("wave request/commit identity differs")
        for event in commit.backup_events:
            if event.event_id in event_ids:
                raise InterleavedWaveError("terminal event was already backed up in an earlier wave")
            event_ids.add(event.event_id)
            total_events += 1
        previous_output = commit.output_tree_snapshot_sha256
    core = {
        "contract": INTERLEAVED_RUN_LEDGER_CONTRACT,
        "run_id": run_id,
        "checkpoint_sha256": checkpoint,
        "wave_count": len(request_values),
        "native_terminal_backup_count": total_events,
        "final_tree_snapshot_sha256": previous_output,
        "commit_fingerprints": [value.commit_fingerprint for value in commit_values],
    }
    return {**core, "ledger_fingerprint": _sha(core)}


__all__ = [
    "INTERLEAVED_RUN_LEDGER_CONTRACT", "INTERLEAVED_WAVE_COMMIT_CONTRACT",
    "INTERLEAVED_WAVE_REQUEST_CONTRACT", "TERMINAL_BACKUP_EVENT_CONTRACT",
    "InterleavedWaveCommit", "InterleavedWaveError", "InterleavedWaveRequest",
    "TerminalBackupEvent", "validate_commit_chain",
]
