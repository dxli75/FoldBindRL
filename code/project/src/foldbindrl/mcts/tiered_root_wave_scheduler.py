"""Immutable Root-to-Tree binding and cross-wave portfolio scheduling.

A tree never changes root. Rotation means suspending/resuming tree snapshots and
introducing a new tree for a different root into an interleaved wave.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from typing import Any, Iterable, Mapping

CONTRACT = "generation4-root-tree-wave-scheduler-v1"


def _fingerprint(value: Any) -> str:
    payload = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(payload).hexdigest()


def tree_id_for(root_id: str, generation: int) -> str:
    return _fingerprint({"contract": CONTRACT, "root_id": str(root_id), "generation": int(generation)})


@dataclass(frozen=True)
class TreeBinding:
    tree_id: str
    root_id: str
    source_context_id: str
    root_tier: str


def bindings(portfolio: Mapping[str, Any]) -> list[TreeBinding]:
    generation = int(portfolio["generation"])
    values = []
    for root in portfolio["roots"]:
        values.append(TreeBinding(
            tree_id=tree_id_for(str(root["root_id"]), generation),
            root_id=str(root["root_id"]),
            source_context_id=str(root["source_context_id"]),
            root_tier=str(root["root_tier"]),
        ))
    if len({x.tree_id for x in values}) != len(values):
        raise ValueError("tree identity collision")
    return values


def schedule_wave(
    portfolio: Mapping[str, Any], *, wave_index: int,
    tier_b_batch_size: int = 22,
) -> dict[str, Any]:
    if wave_index < 0 or tier_b_batch_size < 1:
        raise ValueError("invalid scheduler bounds")
    root_by_id = {str(x["root_id"]): x for x in portfolio["roots"]}
    all_bindings = bindings(portfolio)
    primary = [x for x in all_bindings if x.root_tier == "TIER_A_VERIFIED_PRIMARY"]
    rotating = [x for x in all_bindings if x.root_tier == "TIER_B_UNVERIFIED_QUERYABLE"]
    start = (wave_index * tier_b_batch_size) % len(rotating)
    selected = [rotating[(start + offset) % len(rotating)] for offset in range(min(tier_b_batch_size, len(rotating)))]
    active = primary + selected
    tasks=[]
    for binding in active:
        root=root_by_id[binding.root_id]
        budget=12 if binding.root_tier == "TIER_A_VERIFIED_PRIMARY" else 4
        tasks.append({
            "tree_id":binding.tree_id,
            "root_id":binding.root_id,
            "source_context_id":binding.source_context_id,
            "root_tier":binding.root_tier,
            "wave_index":wave_index,
            "additional_simulation_budget":budget,
            "resume_existing_tree_if_snapshot_present":True,
            "create_fresh_tree_only_if_snapshot_absent":True,
            "expected_snapshot_root_id":binding.root_id,
            "expected_previous_wave_index":wave_index-1 if wave_index else None,
            "initial_sequence":root["initial_sequence"],
        })
    return {
        "contract":CONTRACT,
        "wave_index":wave_index,
        "active_tree_count":len(tasks),
        "additional_simulation_budget":sum(x["additional_simulation_budget"] for x in tasks),
        "tasks":tasks,
        "root_change_within_existing_tree_forbidden":True,
        "tree_snapshot_required_after_wave":True,
        "coverage_ledger_update_required":True,
    }


def validate_resume(previous: Mapping[str, Any], current: Mapping[str, Any]) -> None:
    previous_binding={str(x["tree_id"]):str(x["root_id"]) for x in previous["tasks"]}
    for task in current["tasks"]:
        tree_id=str(task["tree_id"]); root_id=str(task["root_id"])
        if tree_id in previous_binding and previous_binding[tree_id] != root_id:
            raise ValueError("existing tree attempted to change root")
