#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
MODULE="$PROJECT/src/foldbindrl/mcts/multi_tree_wave_terminal_transaction.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R1_multi_tree_wave_terminal_transaction.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R1_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R1.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R1_install_multi_tree_wave_terminal_transaction_contract.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$(dirname "$MODULE")" "$BACKUP"
[[ ! -e "$MODULE" ]] || cp -p "$MODULE" "$BACKUP/"
: >"$STDERR"
: >"$LOG"

cat >"$MODULE.tmp.$$" <<'PY'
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
PY
mv "$MODULE.tmp.$$" "$MODULE"

set +e
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" - "$RESULT" "$MODULE" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import json,sys
from pathlib import Path
from foldbindrl.mcts.multi_tree_wave_terminal_transaction import MultiTreeWaveTerminalTransaction
h=lambda x:x*64
t=MultiTreeWaveTerminalTransaction(0,{h("1"):h("3"),h("2"):h("4")})
t.commit_search(h("5")); t.commit_terminal_evaluation(h("6"),[h("7"),h("8")])
t.commit_backup(h("9"),[h("a"),h("b")],[h("1"),h("2")]); t.commit_replay(h("c"))
t.commit_snapshot_bundle({h("1"):h("d"),h("2"):h("e")})
receipt=t.receipt()
out={
 "contract":"stage121r3g-b-b-r20-r4-r1-multi-tree-transaction-install-v1","status":"PASS",
 "module":sys.argv[2],"multi_tree_transaction_ready":True,"tree_count":2,
 "all_updated_trees_require_new_snapshots":True,"complete_tree_bundle_required":True,
 "next_wave_activation_eligible":t.next_wave_activation_eligible,"canary_receipt":receipt,
 "real_search_executed":False,"terminal_evaluation_executed":False,
 "native_backup_executed":False,"training_executed":False,
 "model_and_checkpoint_changed":False,"training_resumed":False,
 "next_stage":"121R3G_B_B_R20_R4_R2_PATCH_PRODUCTION_RUNNER_MULTI_TREE_TRANSACTION_AND_STOP_BOUNDARY"}
Path(sys.argv[1]).write_text(json.dumps(out,sort_keys=True,separators=(",",":"))+"\n")
print(json.dumps(out,sort_keys=True))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R4_R1_STATUS=FAIL
RC=15241
REASON=MULTI_TREE_WAVE_TRANSACTION_INSTALL_FAILED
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
STAGE_121R3G_B_B_R20_R4_R1_STATUS=PASS
MULTI_TREE_WAVE_TERMINAL_TRANSACTION_READY=true
ALL_UPDATED_TREES_REQUIRE_NEW_SNAPSHOTS=true
COMPLETE_TREE_SNAPSHOT_BUNDLE_REQUIRED=true
NEXT_WAVE_REQUIRES_COMPLETE_REWARDED_TREE_BUNDLE=true
REAL_SEARCH_EXECUTED=false
TERMINAL_EVALUATION_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
TRAINING_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
MODULE=$MODULE
RESULT=$RESULT
NEXT_STAGE=121R3G_B_B_R20_R4_R2_PATCH_PRODUCTION_RUNNER_MULTI_TREE_TRANSACTION_AND_STOP_BOUNDARY
BACKUP=$BACKUP
LOG=$LOG
EOF
cat "$SUMMARY"
