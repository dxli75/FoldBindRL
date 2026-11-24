"""Atomic phase contract for one FoldBindRL multi-wave terminal cycle."""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from enum import Enum
from typing import Any

CONTRACT = "foldbindrl-wave-terminal-transaction-v1"


class WaveTerminalTransactionError(RuntimeError):
    pass


class Phase(str, Enum):
    ACTIVATED = "ACTIVATED"
    SEARCH_COMPLETE = "SEARCH_COMPLETE"
    TERMINAL_EVALUATION_COMPLETE = "TERMINAL_EVALUATION_COMPLETE"
    BACKUP_COMMITTED = "BACKUP_COMMITTED"
    REPLAY_COMMITTED = "REPLAY_COMMITTED"
    SNAPSHOT_COMMITTED = "SNAPSHOT_COMMITTED"


def _sha(value: Any) -> str:
    payload = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(payload.encode()).hexdigest()


def _identity(value: str, label: str) -> str:
    value = str(value)
    if len(value) != 64 or any(ch not in "0123456789abcdef" for ch in value):
        raise WaveTerminalTransactionError(f"{label} identity is invalid")
    return value


@dataclass
class WaveTerminalTransaction:
    wave_index: int
    tree_id: str
    source_context_id: str
    input_snapshot_sha256: str
    phase: Phase = Phase.ACTIVATED
    search_receipt_sha256: str | None = None
    terminal_evaluation_sha256: str | None = None
    terminal_event_ids: list[str] = field(default_factory=list)
    newly_committed_event_ids: list[str] = field(default_factory=list)
    duplicate_event_ids: list[str] = field(default_factory=list)
    exactly_once_ledger_sha256: str | None = None
    replay_commit_sha256: str | None = None
    output_snapshot_sha256: str | None = None

    def __post_init__(self) -> None:
        if self.wave_index < 0:
            raise WaveTerminalTransactionError("wave index is invalid")
        self.tree_id = _identity(self.tree_id, "tree")
        self.source_context_id = _identity(self.source_context_id, "source context")
        self.input_snapshot_sha256 = _identity(self.input_snapshot_sha256, "input snapshot")

    def _require(self, expected: Phase) -> None:
        if self.phase is not expected:
            raise WaveTerminalTransactionError(
                f"phase order differs: expected {expected.value}, found {self.phase.value}"
            )

    def commit_search(self, receipt_sha256: str) -> None:
        self._require(Phase.ACTIVATED)
        self.search_receipt_sha256 = _identity(receipt_sha256, "search receipt")
        self.phase = Phase.SEARCH_COMPLETE

    def commit_terminal_evaluation(
        self, evaluation_sha256: str, terminal_event_ids: list[str]
    ) -> None:
        self._require(Phase.SEARCH_COMPLETE)
        self.terminal_evaluation_sha256 = _identity(evaluation_sha256, "terminal evaluation")
        events = [_identity(x, "terminal event") for x in terminal_event_ids]
        if not events or len(events) != len(set(events)):
            raise WaveTerminalTransactionError("terminal event inventory is empty or duplicated")
        self.terminal_event_ids = events
        self.phase = Phase.TERMINAL_EVALUATION_COMPLETE

    def commit_exactly_once_backup(
        self,
        ledger_sha256: str,
        newly_committed_event_ids: list[str],
        duplicate_event_ids: list[str],
    ) -> None:
        self._require(Phase.TERMINAL_EVALUATION_COMPLETE)
        new = [_identity(x, "new terminal event") for x in newly_committed_event_ids]
        duplicate = [_identity(x, "duplicate terminal event") for x in duplicate_event_ids]
        if set(new) & set(duplicate) or set(new) | set(duplicate) != set(self.terminal_event_ids):
            raise WaveTerminalTransactionError("exactly-once event partition differs")
        self.exactly_once_ledger_sha256 = _identity(ledger_sha256, "exactly-once ledger")
        self.newly_committed_event_ids = new
        self.duplicate_event_ids = duplicate
        self.phase = Phase.BACKUP_COMMITTED

    def commit_replay(self, replay_sha256: str | None) -> None:
        self._require(Phase.BACKUP_COMMITTED)
        if self.newly_committed_event_ids:
            if replay_sha256 is None:
                raise WaveTerminalTransactionError("new backups require a replay commit")
            self.replay_commit_sha256 = _identity(replay_sha256, "replay commit")
        elif replay_sha256 is not None:
            self.replay_commit_sha256 = _identity(replay_sha256, "replay commit")
        self.phase = Phase.REPLAY_COMMITTED

    def commit_output_snapshot(
        self, snapshot_sha256: str, applied_terminal_event_ids: list[str]
    ) -> None:
        self._require(Phase.REPLAY_COMMITTED)
        applied = {_identity(x, "applied terminal event") for x in applied_terminal_event_ids}
        if not set(self.newly_committed_event_ids).issubset(applied):
            raise WaveTerminalTransactionError("output snapshot omits newly backed-up events")
        self.output_snapshot_sha256 = _identity(snapshot_sha256, "output snapshot")
        self.phase = Phase.SNAPSHOT_COMMITTED

    @property
    def next_wave_activation_eligible(self) -> bool:
        return self.phase is Phase.SNAPSHOT_COMMITTED

    def receipt(self) -> dict[str, Any]:
        document = {
            "contract": CONTRACT,
            "wave_index": self.wave_index,
            "tree_id": self.tree_id,
            "source_context_id": self.source_context_id,
            "input_snapshot_sha256": self.input_snapshot_sha256,
            "phase": self.phase.value,
            "search_receipt_sha256": self.search_receipt_sha256,
            "terminal_evaluation_sha256": self.terminal_evaluation_sha256,
            "terminal_event_ids": self.terminal_event_ids,
            "newly_committed_event_ids": self.newly_committed_event_ids,
            "duplicate_event_ids": self.duplicate_event_ids,
            "exactly_once_ledger_sha256": self.exactly_once_ledger_sha256,
            "replay_commit_sha256": self.replay_commit_sha256,
            "output_snapshot_sha256": self.output_snapshot_sha256,
            "next_wave_activation_eligible": self.next_wave_activation_eligible,
        }
        return {**document, "transaction_sha256": _sha(document)}
