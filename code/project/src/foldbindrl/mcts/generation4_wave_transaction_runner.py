from __future__ import annotations

import hashlib
import json
from collections.abc import Callable, Mapping
from typing import Any

from foldbindrl.mcts.multi_tree_wave_terminal_transaction import MultiTreeWaveTerminalTransaction

CONTRACT = "generation4-production-wave-transaction-runner-v1"


class Generation4WaveTransactionError(RuntimeError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def _required(value: Mapping[str, Any], key: str) -> Any:
    if key not in value:
        raise Generation4WaveTransactionError(f"stage result omits {key}")
    return value[key]


def materialize_generation4_wave(
    *, authority: Mapping[str, Any], coverage_ledger: Mapping[str, Any],
    wave_index: int, task_materializer: Callable[[Mapping[str, Any], str | None], Mapping[str, Any]],
) -> dict[str, Any]:
    if authority.get("contract") != "generation4-production-mixed-tier-wave-authority-v1":
        raise Generation4WaveTransactionError("production authority contract differs")
    if coverage_ledger.get("contract") != "generation4-production-coverage-ledger-v1":
        raise Generation4WaveTransactionError("coverage ledger contract differs")
    if coverage_ledger.get("authority_fingerprint") != authority.get("authority_fingerprint"):
        raise Generation4WaveTransactionError("coverage ledger authority differs")
    if int(coverage_ledger.get("next_wave_index", -1)) != wave_index:
        raise Generation4WaveTransactionError("coverage ledger next wave differs")
    waves = list(authority.get("waves", []))
    if wave_index < 0 or wave_index >= len(waves):
        raise Generation4WaveTransactionError("wave index is outside authority")
    wave = waves[wave_index]
    rewarded = dict(coverage_ledger.get("rewarded_snapshot_by_tree_id", {}))
    trees, snapshots, tasks = [], {}, list(wave.get("tasks", []))
    if len(tasks) != int(wave.get("task_count", -1)):
        raise Generation4WaveTransactionError("wave task inventory differs")
    for task in tasks:
        tree_id = str(task["tree_id"])
        previous = rewarded.get(tree_id)
        required = bool(task.get("previous_rewarded_snapshot_required"))
        if required != (previous is not None):
            raise Generation4WaveTransactionError("rewarded snapshot continuation differs")
        row = dict(task_materializer(task, previous))
        if str(_required(row, "tree_id")) != tree_id:
            raise Generation4WaveTransactionError("materialized tree identity differs")
        snapshot = str(_required(row, "input_snapshot_sha256"))
        if len(snapshot) != 64:
            raise Generation4WaveTransactionError("input snapshot identity is invalid")
        trees.append(_required(row, "tree")); snapshots[tree_id] = snapshot
    return {
        "wave": wave, "tasks": tasks, "trees": trees,
        "input_snapshots_by_tree": snapshots,
    }


def run_generation4_wave_transaction(
    *, authority: Mapping[str, Any], coverage_ledger: Mapping[str, Any], wave_index: int,
    checkpoint_sha256: str,
    task_materializer: Callable[[Mapping[str, Any], str | None], Mapping[str, Any]],
    search_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    terminal_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    backup_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    replay_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    rewarded_snapshot_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
) -> dict[str, Any]:
    activation = materialize_generation4_wave(
        authority=authority, coverage_ledger=coverage_ledger, wave_index=wave_index,
        task_materializer=task_materializer,
    )
    tx = MultiTreeWaveTerminalTransaction(wave_index, activation["input_snapshots_by_tree"])
    base = {**activation, "wave_index": wave_index, "checkpoint_sha256": checkpoint_sha256}
    search = dict(search_stage(base)); tx.commit_search(str(_required(search, "search_receipt_sha256")))
    terminal = dict(terminal_stage({**base, **search}))
    tx.commit_terminal_evaluation(
        str(_required(terminal, "terminal_evaluation_sha256")),
        list(_required(terminal, "terminal_event_ids")),
    )
    backup = dict(backup_stage({**base, **search, **terminal}))
    tx.commit_backup(
        str(_required(backup, "exactly_once_ledger_sha256")),
        list(_required(backup, "backup_ids")), list(_required(backup, "updated_tree_ids")),
    )
    replay = dict(replay_stage({**base, **search, **terminal, **backup}))
    tx.commit_replay(str(_required(replay, "replay_commit_sha256")))
    rewarded = dict(rewarded_snapshot_stage({**base, **search, **terminal, **backup, **replay}))
    tx.commit_snapshot_bundle(dict(_required(rewarded, "output_snapshots_by_tree")))
    receipt = tx.receipt()
    if not receipt["next_wave_activation_eligible"]:
        raise Generation4WaveTransactionError("wave transaction is not continuation eligible")

    is_epoch_end = wave_index + 1 == len(authority["waves"])
    ledger_core = {
        "contract": "generation4-production-coverage-ledger-v1",
        "authority_fingerprint": authority["authority_fingerprint"],
        "coverage_epoch": int(coverage_ledger.get("coverage_epoch", 0)) + (1 if is_epoch_end else 0),
        "next_wave_index": 0 if is_epoch_end else wave_index + 1,
        "committed_wave_fingerprints": list(coverage_ledger.get("committed_wave_fingerprints", []))
        + [activation["wave"]["wave_fingerprint"]],
        "covered_tier_b_root_ids": sorted(set(coverage_ledger.get("covered_tier_b_root_ids", [])) | {
            str(task["root_id"]) for task in activation["tasks"]
            if str(task["root_tier"]) == "TIER_B_UNVERIFIED_QUERYABLE"
        }),
        "rewarded_snapshot_by_tree_id": {
            **dict(coverage_ledger.get("rewarded_snapshot_by_tree_id", {})),
            **dict(receipt["output_snapshots_by_tree"]),
        },
        "checkpoint_by_wave": {**dict(coverage_ledger.get("checkpoint_by_wave", {})),
            str(wave_index): checkpoint_sha256},
        "replay_by_wave": {**dict(coverage_ledger.get("replay_by_wave", {})),
            str(wave_index): str(_required(replay, "replay_commit_sha256"))},
        "replay_by_wave": {**dict(coverage_ledger.get("replay_by_wave", {})),
            str(wave_index): str(_required(replay, "replay_commit_sha256"))},
    }
    next_ledger = {**ledger_core, "ledger_fingerprint": _sha(ledger_core)}
    return {
        "contract": CONTRACT, "status": "PASS", "wave_index": wave_index,
        "task_count": len(activation["tasks"]), "transaction_receipt": receipt,
        "next_coverage_ledger": next_ledger,
        "next_wave_activation_eligible": True,
        "production_wave_executed": True,
    }


__all__ = ["CONTRACT", "Generation4WaveTransactionError", "materialize_generation4_wave", "run_generation4_wave_transaction"]
