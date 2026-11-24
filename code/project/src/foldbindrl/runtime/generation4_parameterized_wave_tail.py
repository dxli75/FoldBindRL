from __future__ import annotations

from collections.abc import Callable, Mapping
from typing import Any

CONTRACT = "generation4-parameterized-wave-tail-v1"

class WaveTailError(RuntimeError):
    pass

def run_parameterized_wave_tail(
    *, wave_index: int, context: Mapping[str, Any],
    backup_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    rewarded_snapshot_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    wave_replay_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    replay_pool_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
    coverage_commit_stage: Callable[[Mapping[str, Any]], Mapping[str, Any]],
) -> dict[str, Any]:
    if wave_index < 0 or int(context.get("wave_index", -1)) != wave_index:
        raise WaveTailError("wave identity differs")
    state = dict(context)
    order = []
    for name, stage, required in (
        ("exactly_once_backup", backup_stage, "exactly_once_ledger_sha256"),
        ("rewarded_snapshots", rewarded_snapshot_stage, "output_snapshots_by_tree"),
        ("wave_replay", wave_replay_stage, "replay_commit_sha256"),
        ("replay_pool", replay_pool_stage, "replay_pool_sha256"),
        ("coverage_commit", coverage_commit_stage, "next_coverage_ledger_sha256"),
    ):
        row = dict(stage(state))
        if row.get("status") != "PASS" or required not in row:
            raise WaveTailError(f"{name} did not produce a committed PASS authority")
        state.update(row)
        order.append(name)
    return {
        "contract": CONTRACT, "status": "PASS", "wave_index": wave_index,
        "stage_order": order, "next_wave_activation_eligible": True,
        "exactly_once_ledger_sha256": state["exactly_once_ledger_sha256"],
        "output_snapshots_by_tree": state["output_snapshots_by_tree"],
        "replay_commit_sha256": state["replay_commit_sha256"],
        "replay_pool_sha256": state["replay_pool_sha256"],
        "next_coverage_ledger_sha256": state["next_coverage_ledger_sha256"],
    }

__all__ = ["CONTRACT", "WaveTailError", "run_parameterized_wave_tail"]
