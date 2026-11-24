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
