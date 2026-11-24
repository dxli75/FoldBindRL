#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
MODULE="$PROJECT/src/foldbindrl/mcts/bounded_multi_wave_terminal_runtime.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R2_bounded_multi_wave_terminal_runtime.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R2_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R2.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R2_wire_terminal_transaction_into_bounded_multi_wave_runtime.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$(dirname "$MODULE")" "$BACKUP"
[[ ! -e "$MODULE" ]] || cp -p "$MODULE" "$BACKUP/"
: >"$STDERR"
: >"$LOG"

cat >"$MODULE.tmp.$$" <<'PY'
"""Bounded multi-wave orchestration with mandatory terminal transactions."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Callable, Mapping

from foldbindrl.mcts.wave_terminal_transaction import WaveTerminalTransaction

CONTRACT = "foldbindrl-bounded-multi-wave-terminal-runtime-v1"


class BoundedMultiWaveRuntimeError(RuntimeError):
    pass


Stage = Callable[[Mapping[str, Any]], Mapping[str, Any]]


def _required(result: Mapping[str, Any], key: str) -> Any:
    value = result.get(key)
    if value is None:
        raise BoundedMultiWaveRuntimeError(f"stage result omits {key}")
    return value


@dataclass(frozen=True)
class WaveStages:
    search: Stage
    terminal_evaluation: Stage
    exactly_once_backup: Stage
    replay_commit: Stage
    snapshot_commit: Stage


def run_bounded_multi_wave(
    *,
    wave_count: int,
    tree_id: str,
    source_context_id: str,
    initial_snapshot_sha256: str,
    stages: WaveStages,
) -> dict[str, Any]:
    if wave_count < 1:
        raise BoundedMultiWaveRuntimeError("wave count must be positive")
    input_snapshot = initial_snapshot_sha256
    receipts = []
    for wave_index in range(wave_count):
        transaction = WaveTerminalTransaction(
            wave_index, tree_id, source_context_id, input_snapshot
        )
        base = {
            "wave_index": wave_index,
            "tree_id": tree_id,
            "source_context_id": source_context_id,
            "input_snapshot_sha256": input_snapshot,
        }
        search = stages.search(base)
        transaction.commit_search(str(_required(search, "search_receipt_sha256")))

        terminal = stages.terminal_evaluation({**base, **search})
        transaction.commit_terminal_evaluation(
            str(_required(terminal, "terminal_evaluation_sha256")),
            list(_required(terminal, "terminal_event_ids")),
        )

        backup = stages.exactly_once_backup({**base, **search, **terminal})
        transaction.commit_exactly_once_backup(
            str(_required(backup, "exactly_once_ledger_sha256")),
            list(_required(backup, "newly_committed_event_ids")),
            list(_required(backup, "duplicate_event_ids")),
        )

        replay = stages.replay_commit({**base, **search, **terminal, **backup})
        transaction.commit_replay(replay.get("replay_commit_sha256"))

        snapshot = stages.snapshot_commit({
            **base, **search, **terminal, **backup, **replay,
            "transaction_phase": transaction.phase.value,
        })
        transaction.commit_output_snapshot(
            str(_required(snapshot, "output_snapshot_sha256")),
            list(_required(snapshot, "applied_terminal_event_ids")),
        )
        if not transaction.next_wave_activation_eligible:
            raise BoundedMultiWaveRuntimeError("completed wave is not activation eligible")
        receipt = transaction.receipt()
        receipts.append(receipt)
        input_snapshot = str(receipt["output_snapshot_sha256"])

    continuation_verified = all(
        receipts[index]["input_snapshot_sha256"]
        == receipts[index - 1]["output_snapshot_sha256"]
        for index in range(1, len(receipts))
    )
    if not continuation_verified:
        raise BoundedMultiWaveRuntimeError("cross-wave rewarded snapshot chain differs")
    return {
        "contract": CONTRACT,
        "wave_count": wave_count,
        "tree_id": tree_id,
        "source_context_id": source_context_id,
        "initial_snapshot_sha256": initial_snapshot_sha256,
        "final_snapshot_sha256": input_snapshot,
        "wave_receipts": receipts,
        "rewarded_snapshot_continuation_verified": continuation_verified,
        "status": "PASS",
    }
PY
mv "$MODULE.tmp.$$" "$MODULE"

set +e
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" - "$RESULT" "$MODULE" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import hashlib, json, sys
from pathlib import Path
from foldbindrl.mcts.bounded_multi_wave_terminal_runtime import WaveStages, run_bounded_multi_wave

def sha(value):
    return hashlib.sha256(value.encode()).hexdigest()

ledger=set()
def search(x):
    return {"search_receipt_sha256":sha(f"search:{x['wave_index']}:{x['input_snapshot_sha256']}")}
def terminal(x):
    event=sha(f"event:{x['wave_index']}")
    return {"terminal_evaluation_sha256":sha(f"evaluation:{event}"),"terminal_event_ids":[event]}
def backup(x):
    new=[]; duplicate=[]
    for event in x["terminal_event_ids"]:
        (duplicate if event in ledger else new).append(event)
        ledger.add(event)
    return {"exactly_once_ledger_sha256":sha("ledger:"+":".join(sorted(ledger))),
            "newly_committed_event_ids":new,"duplicate_event_ids":duplicate}
def replay(x):
    return {"replay_commit_sha256":sha("replay:"+":".join(x["newly_committed_event_ids"])) \
            if x["newly_committed_event_ids"] else None}
def snapshot(x):
    applied=sorted(ledger)
    return {"output_snapshot_sha256":sha(
        f"rewarded-snapshot:{x['wave_index']}:{x['input_snapshot_sha256']}:{':'.join(applied)}"),
        "applied_terminal_event_ids":applied}

doc=run_bounded_multi_wave(
    wave_count=2, tree_id="1"*64, source_context_id="2"*64,
    initial_snapshot_sha256="3"*64,
    stages=WaveStages(search,terminal,backup,replay,snapshot),
)
out={
    "contract":"stage121r3g-b-b-r20-r2-bounded-terminal-runtime-wiring-v1",
    "status":"PASS",
    "module":sys.argv[2],
    "bounded_wave_count":2,
    "wave_terminal_transaction_count":len(doc["wave_receipts"]),
    "rewarded_snapshot_continuation_verified":doc["rewarded_snapshot_continuation_verified"],
    "every_wave_terminal_evaluation_required":True,
    "every_new_event_exactly_once_backup_required":True,
    "next_wave_requires_previous_rewarded_snapshot":True,
    "diagnostic_stage_adapters_used":True,
    "real_search_executed":False,
    "esmfold_executed":False,
    "boltz2_executed":False,
    "production_native_backup_executed":False,
    "production_replay_changed":False,
    "production_snapshot_changed":False,
    "model_and_checkpoint_changed":False,
    "training_resumed":False,
    "canary_runtime":doc,
    "next_stage":"121R3G_B_B_R20_R3_BIND_REAL_WAVE_STAGE_ADAPTERS_AND_RUN_ONE_WAVE_CANARY",
}
Path(sys.argv[1]).write_text(json.dumps(out,sort_keys=True,separators=(",",":"))+"\n")
print(json.dumps(out,sort_keys=True))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R2_STATUS=FAIL
RC=1522
REASON=BOUNDED_MULTI_WAVE_TERMINAL_RUNTIME_WIRING_FAILED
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
STAGE_121R3G_B_B_R20_R2_STATUS=PASS
BOUNDED_MULTI_WAVE_TERMINAL_RUNTIME_WIRED=true
BOUNDED_WAVE_COUNT=2
WAVE_TERMINAL_TRANSACTION_COUNT=2
REWARDED_SNAPSHOT_CONTINUATION_VERIFIED=true
EVERY_WAVE_TERMINAL_EVALUATION_REQUIRED=true
EVERY_NEW_EVENT_EXACTLY_ONCE_BACKUP_REQUIRED=true
NEXT_WAVE_REQUIRES_PREVIOUS_REWARDED_SNAPSHOT=true
DIAGNOSTIC_STAGE_ADAPTERS_USED=true
REAL_SEARCH_EXECUTED=false
ESMFOLD_EXECUTED=false
BOLTZ2_EXECUTED=false
PRODUCTION_NATIVE_BACKUP_EXECUTED=false
PRODUCTION_REPLAY_CHANGED=false
PRODUCTION_SNAPSHOT_CHANGED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
MODULE=$MODULE
RESULT=$RESULT
NEXT_STAGE=121R3G_B_B_R20_R3_BIND_REAL_WAVE_STAGE_ADAPTERS_AND_RUN_ONE_WAVE_CANARY
BACKUP=$BACKUP
LOG=$LOG
EOF
cat "$SUMMARY"
