from __future__ import annotations

from collections.abc import Callable, Mapping, Sequence
from typing import Any

from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger, execute_resumable_search_wave

CONTRACT = "generation4-tier-neutral-resumable-search-wave-v1"


class TierNeutralResumableSearchWaveError(RuntimeError):
    pass


def _tier(tree: Any) -> str:
    task = getattr(tree, "task", None)
    if not isinstance(task, Mapping):
        raise TierNeutralResumableSearchWaveError("tree task is unavailable")
    value = str(task.get("root_tier", "")).upper()
    if value in {"A", "TIER_A_VERIFIED_PRIMARY"}:
        return "A"
    if value in {"B", "TIER_B_UNVERIFIED_QUERYABLE"}:
        return "B"
    raise TierNeutralResumableSearchWaveError("tree root tier is invalid")


def _ledger(value: Mapping[str, Any]) -> TerminalCandidateLedger:
    return TerminalCandidateLedger.create(
        run_id=str(value["run_id"]),
        issued_request_ids=value.get("issued_request_ids", ()),
        issued_node_ids=value.get("issued_node_ids", ()),
        issued_context_sequence_keys=value.get("issued_context_sequence_keys", ()),
    )


def execute_tier_neutral_resumable_search_wave(
    *, trees: Sequence[Any], encode_leaf: Callable[..., Any], infer_batch: Callable[..., Any],
    ledger: TerminalCandidateLedger, target_id: str, cycle_id: str, run_id: str,
    wave_index: int, search_workplan_sha256: str, checkpoint_sha256: str,
    inference_batch_size: int, maximum_candidates_per_root: int | None = None,
    simulations_per_root: int = 12, terminal_budget: int | None = None,
    root_policy_transform: Callable[..., Any] | None = None,
    execute_wave: Callable[..., Mapping[str, Any]] = execute_resumable_search_wave,
) -> dict[str, Any]:
    values = tuple(trees)
    roots = [str(tree.task.get("root_id", "")) for tree in values]
    if not values or any(not root for root in roots) or len(set(roots)) != len(roots):
        raise TierNeutralResumableSearchWaveError("tree inventory is invalid")
    if simulations_per_root <= 0:
        raise TierNeutralResumableSearchWaveError("simulation budget must be positive")
    tier_counts = {"A": 0, "B": 0}
    for tree in values:
        tier_counts[_tier(tree)] += 1
    per_root_limit = maximum_candidates_per_root
    if per_root_limit is None:
        per_root_limit = 1 + simulations_per_root
    budget = terminal_budget
    if budget is None:
        budget = len(values) * (1 + simulations_per_root)
    result = dict(execute_wave(
        trees=values, encode_leaf=encode_leaf, infer_batch=infer_batch, ledger=ledger,
        target_id=target_id, cycle_id=cycle_id, run_id=run_id, wave_index=wave_index,
        search_workplan_sha256=search_workplan_sha256, checkpoint_sha256=checkpoint_sha256,
        inference_batch_size=inference_batch_size, maximum_candidates_per_root=int(per_root_limit),
        simulations_per_root=int(simulations_per_root), terminal_candidate_budget=int(budget),
        root_policy_transform=root_policy_transform,
    ))
    if len(result["per_root_results"]) != len(values) or len(result["tree_snapshots"]) != len(values):
        raise TierNeutralResumableSearchWaveError("tier-neutral wave result is incomplete")
    return {
        **result,
        "contract": CONTRACT,
        "status": "PASS",
        "tier_neutral": True,
        "tier_a_root_count": tier_counts["A"],
        "tier_b_root_count": tier_counts["B"],
        "simulations_per_root": int(simulations_per_root),
        "total_simulation_count": len(values) * int(simulations_per_root),
        "tier_execution_order": ["SINGLE_TIER_NEUTRAL_POOL"],
    }


__all__ = ["CONTRACT", "TierNeutralResumableSearchWaveError", "execute_tier_neutral_resumable_search_wave"]
