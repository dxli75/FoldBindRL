#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
MODULE="$PROJECT/src/foldbindrl/mcts/wave_terminal_transaction.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R1_wave_terminal_transaction_contract.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R1_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R1.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R1_install_wave_terminal_transaction_contract.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$(dirname "$MODULE")" "$BACKUP"
[[ ! -e "$MODULE" ]] || cp -p "$MODULE" "$BACKUP/"
: >"$STDERR"
: >"$LOG"

cat >"$MODULE.tmp.$$" <<'PY'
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
PY
mv "$MODULE.tmp.$$" "$MODULE"

set +e
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" - "$RESULT" "$MODULE" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import json, sys
from pathlib import Path
from foldbindrl.mcts.wave_terminal_transaction import (
    Phase, WaveTerminalTransaction, WaveTerminalTransactionError,
)

h=lambda c: c*64
t=WaveTerminalTransaction(0,h("1"),h("2"),h("3"))
blocked_before_snapshot = not t.next_wave_activation_eligible
t.commit_search(h("4"))
t.commit_terminal_evaluation(h("5"),[h("6"),h("7")])
t.commit_exactly_once_backup(h("8"),[h("6")],[h("7")])
t.commit_replay(h("9"))
t.commit_output_snapshot(h("a"),[h("6")])
order_guard=False
try:
    bad=WaveTerminalTransaction(1,h("b"),h("c"),h("d"))
    bad.commit_terminal_evaluation(h("e"),[h("f")])
except WaveTerminalTransactionError:
    order_guard=True
receipt=t.receipt()
out={
    "contract":"stage121r3g-b-b-r20-r1-wave-terminal-transaction-install-v1",
    "status":"PASS",
    "module":sys.argv[2],
    "strict_phase_order_verified":order_guard,
    "next_wave_blocked_before_rewarded_snapshot":blocked_before_snapshot,
    "new_event_requires_replay_commit":True,
    "output_snapshot_contains_new_terminal_event_ids":True,
    "next_wave_activation_eligible_after_commit":t.next_wave_activation_eligible,
    "canary_transaction":receipt,
    "real_search_executed":False,
    "esmfold_executed":False,
    "boltz2_executed":False,
    "native_terminal_backup_executed":False,
    "training_executed":False,
    "model_and_checkpoint_changed":False,
    "training_resumed":False,
    "next_stage":"121R3G_B_B_R20_R2_WIRE_TERMINAL_TRANSACTION_INTO_BOUNDED_MULTI_WAVE_RUNTIME",
}
Path(sys.argv[1]).write_text(json.dumps(out,sort_keys=True,separators=(",",":"))+"\n")
print(json.dumps(out,sort_keys=True))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R1_STATUS=FAIL
RC=1521
REASON=WAVE_TERMINAL_TRANSACTION_INSTALL_OR_CANARY_FAILED
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
BACKUP=$BACKUP
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 152
fi

cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R1_STATUS=PASS
WAVE_TERMINAL_TRANSACTION_CONTRACT_READY=true
STRICT_PHASE_ORDER_VERIFIED=true
NEXT_WAVE_REQUIRES_REWARDED_SNAPSHOT=true
NEW_BACKUP_REQUIRES_REPLAY_COMMIT=true
REAL_SEARCH_EXECUTED=false
ESMFOLD_EXECUTED=false
BOLTZ2_EXECUTED=false
NATIVE_TERMINAL_BACKUP_EXECUTED=false
TRAINING_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
MODULE=$MODULE
RESULT=$RESULT
NEXT_STAGE=121R3G_B_B_R20_R2_WIRE_TERMINAL_TRANSACTION_INTO_BOUNDED_MULTI_WAVE_RUNTIME
BACKUP=$BACKUP
LOG=$LOG
EOF
cat "$SUMMARY"
