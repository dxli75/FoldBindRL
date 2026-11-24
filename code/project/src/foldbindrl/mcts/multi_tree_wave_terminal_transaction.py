"""Multi-tree atomic terminal transaction for one production MCTS wave."""
from __future__ import annotations

import hashlib, json
from dataclasses import dataclass, field
from enum import Enum
from typing import Any, Mapping

CONTRACT = "foldbindrl-multi-tree-wave-terminal-transaction-v1"

class MultiTreeWaveTransactionError(RuntimeError):
    pass

class Phase(str, Enum):
    ACTIVATED="ACTIVATED"
    SEARCH_COMPLETE="SEARCH_COMPLETE"
    TERMINAL_EVALUATION_COMPLETE="TERMINAL_EVALUATION_COMPLETE"
    BACKUP_COMMITTED="BACKUP_COMMITTED"
    REPLAY_COMMITTED="REPLAY_COMMITTED"
    SNAPSHOT_BUNDLE_COMMITTED="SNAPSHOT_BUNDLE_COMMITTED"

def _sha(x: Any) -> str:
    return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()).hexdigest()

def _id(x: Any, label: str) -> str:
    x=str(x)
    if len(x)!=64 or any(c not in "0123456789abcdef" for c in x):
        raise MultiTreeWaveTransactionError(f"{label} identity is invalid")
    return x

def _mapping(x: Mapping[str, str], label: str) -> dict[str,str]:
    if not isinstance(x, Mapping) or not x:
        raise MultiTreeWaveTransactionError(f"{label} inventory is empty")
    return {_id(k,f"{label} tree"):_id(v,f"{label} snapshot") for k,v in x.items()}

@dataclass
class MultiTreeWaveTerminalTransaction:
    wave_index: int
    input_snapshots_by_tree: Mapping[str,str]
    phase: Phase=Phase.ACTIVATED
    search_receipt_sha256: str|None=None
    terminal_evaluation_sha256: str|None=None
    terminal_event_ids: list[str]=field(default_factory=list)
    backup_ids: list[str]=field(default_factory=list)
    updated_tree_ids: list[str]=field(default_factory=list)
    exactly_once_ledger_sha256: str|None=None
    replay_commit_sha256: str|None=None
    output_snapshots_by_tree: dict[str,str]=field(default_factory=dict)

    def __post_init__(self):
        if self.wave_index < 0:
            raise MultiTreeWaveTransactionError("wave index is invalid")
        self.input_snapshots_by_tree=_mapping(self.input_snapshots_by_tree,"input")

    def _require(self, phase: Phase):
        if self.phase is not phase:
            raise MultiTreeWaveTransactionError(f"expected {phase.value}, found {self.phase.value}")

    def commit_search(self, receipt_sha256: str):
        self._require(Phase.ACTIVATED)
        self.search_receipt_sha256=_id(receipt_sha256,"search receipt")
        self.phase=Phase.SEARCH_COMPLETE

    def commit_terminal_evaluation(self, evaluation_sha256: str, event_ids: list[str]):
        self._require(Phase.SEARCH_COMPLETE)
        events=[_id(x,"terminal event") for x in event_ids]
        if not events or len(events)!=len(set(events)):
            raise MultiTreeWaveTransactionError("terminal event inventory differs")
        self.terminal_evaluation_sha256=_id(evaluation_sha256,"terminal evaluation")
        self.terminal_event_ids=events
        self.phase=Phase.TERMINAL_EVALUATION_COMPLETE

    def commit_backup(self, ledger_sha256: str, backup_ids: list[str], updated_tree_ids: list[str]):
        self._require(Phase.TERMINAL_EVALUATION_COMPLETE)
        backups=[_id(x,"backup") for x in backup_ids]
        trees=[_id(x,"updated tree") for x in updated_tree_ids]
        if not backups or len(backups)!=len(set(backups)):
            raise MultiTreeWaveTransactionError("backup inventory differs")
        if not trees or not set(trees).issubset(self.input_snapshots_by_tree):
            raise MultiTreeWaveTransactionError("updated tree inventory differs")
        self.exactly_once_ledger_sha256=_id(ledger_sha256,"ledger")
        self.backup_ids=backups
        self.updated_tree_ids=sorted(set(trees))
        self.phase=Phase.BACKUP_COMMITTED

    def commit_replay(self, replay_sha256: str):
        self._require(Phase.BACKUP_COMMITTED)
        self.replay_commit_sha256=_id(replay_sha256,"replay")
        self.phase=Phase.REPLAY_COMMITTED

    def commit_snapshot_bundle(self, output_snapshots_by_tree: Mapping[str,str]):
        self._require(Phase.REPLAY_COMMITTED)
        outputs=_mapping(output_snapshots_by_tree,"output")
        if set(outputs)!=set(self.input_snapshots_by_tree):
            raise MultiTreeWaveTransactionError("output snapshot bundle tree coverage differs")
        if any(outputs[t]==self.input_snapshots_by_tree[t] for t in self.updated_tree_ids):
            raise MultiTreeWaveTransactionError("an updated tree retained its input snapshot")
        self.output_snapshots_by_tree=outputs
        self.phase=Phase.SNAPSHOT_BUNDLE_COMMITTED

    @property
    def next_wave_activation_eligible(self):
        return self.phase is Phase.SNAPSHOT_BUNDLE_COMMITTED

    def receipt(self):
        core={
            "contract":CONTRACT,"wave_index":self.wave_index,"phase":self.phase.value,
            "input_snapshots_by_tree":dict(self.input_snapshots_by_tree),
            "search_receipt_sha256":self.search_receipt_sha256,
            "terminal_evaluation_sha256":self.terminal_evaluation_sha256,
            "terminal_event_ids":self.terminal_event_ids,"backup_ids":self.backup_ids,
            "updated_tree_ids":self.updated_tree_ids,
            "exactly_once_ledger_sha256":self.exactly_once_ledger_sha256,
            "replay_commit_sha256":self.replay_commit_sha256,
            "output_snapshots_by_tree":self.output_snapshots_by_tree,
            "next_wave_activation_eligible":self.next_wave_activation_eligible,
        }
        return {**core,"transaction_sha256":_sha(core)}
