from __future__ import annotations

from collections.abc import Callable, Mapping, Sequence
from typing import Any

from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger, execute_resumable_search_wave

CONTRACT = "generation4-per-tier-resumable-search-wave-v2"


class PerTierResumableSearchWaveError(RuntimeError):
    pass


def _tier(tree: Any) -> str:
    task = getattr(tree, "task", None)
    if not isinstance(task, Mapping):
        raise PerTierResumableSearchWaveError("tree task is unavailable")
    value = str(task.get("root_tier", "")).upper()
    if value in {"A", "TIER_A_VERIFIED_PRIMARY"}:
        return "A"
    if value in {"B", "TIER_B_UNVERIFIED_QUERYABLE"}:
        return "B"
    raise PerTierResumableSearchWaveError("tree root tier is invalid")


def _ledger(value: Mapping[str, Any]) -> TerminalCandidateLedger:
    return TerminalCandidateLedger.create(
        run_id=str(value["run_id"]),
        issued_request_ids=value.get("issued_request_ids", ()),
        issued_node_ids=value.get("issued_node_ids", ()),
        issued_context_sequence_keys=value.get("issued_context_sequence_keys", ()),
    )


def execute_per_tier_resumable_search_wave(
    *, trees: Sequence[Any], encode_leaf: Callable[..., Any], infer_batch: Callable[..., Any],
    ledger: TerminalCandidateLedger, target_id: str, cycle_id: str, run_id: str,
    wave_index: int, search_workplan_sha256: str, checkpoint_sha256: str,
    inference_batch_size: int, maximum_candidates_per_root: int | None = None,
    tier_a_simulations_per_root: int = 12, tier_b_simulations_per_root: int = 4,
    tier_a_terminal_budget: int | None = None, tier_b_terminal_budget: int | None = None,
    root_policy_transform: Callable[..., Any] | None = None,
    execute_wave: Callable[..., Mapping[str, Any]] = execute_resumable_search_wave,
) -> dict[str, Any]:
    values = tuple(trees)
    roots = [str(tree.task.get("root_id", "")) for tree in values]
    if not values or any(not root for root in roots) or len(set(roots)) != len(roots):
        raise PerTierResumableSearchWaveError("tree inventory is invalid")
    tier_a = [tree for tree in values if _tier(tree) == "A"]
    tier_b = [tree for tree in values if _tier(tree) == "B"]
    if not tier_a or not tier_b:
        raise PerTierResumableSearchWaveError("both Tier A and Tier B trees are required")
    if tier_a_simulations_per_root <= 0 or tier_b_simulations_per_root <= 0:
        raise PerTierResumableSearchWaveError("simulation budgets must be positive")

    # A fresh simulation can add at most one node per tree. These bounds are
    # deliberately structural, not selection budgets: every novel packing-
    # compatible node discovered in this wave must enter terminal evaluation.
    per_root_limit = maximum_candidates_per_root
    if per_root_limit is None:
        per_root_limit = 1 + max(tier_a_simulations_per_root, tier_b_simulations_per_root)
    a_budget = tier_a_terminal_budget
    if a_budget is None:
        a_budget = len(tier_a) * (1 + tier_a_simulations_per_root)
    b_budget = tier_b_terminal_budget
    if b_budget is None:
        b_budget = len(tier_b) * (1 + tier_b_simulations_per_root)

    common = dict(
        encode_leaf=encode_leaf, infer_batch=infer_batch, target_id=target_id,
        cycle_id=cycle_id, run_id=run_id, wave_index=wave_index,
        search_workplan_sha256=search_workplan_sha256, checkpoint_sha256=checkpoint_sha256,
        inference_batch_size=inference_batch_size,
        maximum_candidates_per_root=int(per_root_limit),
        root_policy_transform=root_policy_transform,
    )
    a_result = dict(execute_wave(
        trees=tier_a, ledger=ledger, simulations_per_root=tier_a_simulations_per_root,
        terminal_candidate_budget=int(a_budget), **common,
    ))
    b_result = dict(execute_wave(
        trees=tier_b, ledger=_ledger(a_result["terminal_candidate_ledger"]),
        simulations_per_root=tier_b_simulations_per_root,
        terminal_candidate_budget=int(b_budget), **common,
    ))
    per_root = list(a_result["per_root_results"]) + list(b_result["per_root_results"])
    snapshots = list(a_result["tree_snapshots"]) + list(b_result["tree_snapshots"])
    if len(per_root) != len(values) or len(snapshots) != len(values):
        raise PerTierResumableSearchWaveError("per-tier wave result is incomplete")
    requests = list(a_result["terminal_requests"]) + list(b_result["terminal_requests"])
    return {
        "contract": CONTRACT, "status": "PASS", "target_id": target_id,
        "cycle_id": cycle_id, "run_id": run_id, "wave_index": int(wave_index),
        "search_workplan_sha256": search_workplan_sha256,
        "checkpoint_sha256": checkpoint_sha256,
        "tier_a_root_count": len(tier_a), "tier_b_root_count": len(tier_b),
        "tier_a_simulations_per_root": tier_a_simulations_per_root,
        "tier_b_simulations_per_root": tier_b_simulations_per_root,
        "total_simulation_count": len(tier_a) * tier_a_simulations_per_root
        + len(tier_b) * tier_b_simulations_per_root,
        "tier_execution_order": ["A", "B"], "per_root_results": per_root,
        "tree_snapshots": snapshots, "terminal_requests": requests,
        "terminal_request_count": len(requests), "terminal_request_limits_applied": False,
        "terminal_candidate_ledger": b_result["terminal_candidate_ledger"],
        "internal_node_evidence": {"records": list(a_result["internal_node_evidence"]["records"])
            + list(b_result["internal_node_evidence"]["records"])},
        "terminal_evaluation_executed": False, "native_terminal_backup_executed": False,
        "training_executed": False,
    }


__all__ = ["CONTRACT", "PerTierResumableSearchWaveError", "execute_per_tier_resumable_search_wave"]
