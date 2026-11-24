"""Build a complete Generation-4 mixed-tier production-wave authority."""
from __future__ import annotations

import hashlib
import json
import math
from pathlib import Path
from typing import Any, Mapping

CONTRACT = "generation4-production-mixed-tier-wave-authority-v1"
PORTFOLIO_CONTRACT = "generation4-tiered-mcts-root-portfolio-v1"
MASK_CONTRACT = "geometry-bound-design-position-mask-collection-v1"
QUERYABLE_CONTRACT = "generation4-unknown-queryable-mcts-context-collection-v1"
VERIFIED_CONTRACT = "rotamer-verified-mcts-context-collection-v1"
TIER_A = "TIER_A_VERIFIED_PRIMARY"
TIER_B = "TIER_B_UNVERIFIED_QUERYABLE"


def canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path: Path) -> Mapping[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"JSON authority is not an object: {path}")
    return value


def _portfolio_identity(portfolio: Mapping[str, Any], path: Path) -> None:
    core = {key: value for key, value in portfolio.items() if key != "artifact_sha256"}
    if portfolio.get("artifact_sha256") != path.stem or sha(core) != path.stem:
        raise ValueError("portfolio declared/content-address identity differs")


def build_authority(
    *, portfolio_path: Path, mask_path: Path, queryable_path: Path,
    verified_path: Path, tier_b_batch_size: int = 22,
    tier_a_budget: int = 12, tier_b_budget: int = 4,
) -> dict[str, Any]:
    portfolio = load(portfolio_path)
    mask = load(mask_path)
    queryable = load(queryable_path)
    verified = load(verified_path)
    _portfolio_identity(portfolio, portfolio_path)
    if portfolio.get("contract") != PORTFOLIO_CONTRACT:
        raise ValueError("Generation4 portfolio contract differs")
    if mask.get("contract") != MASK_CONTRACT or mask_path.stem != str(mask.get("artifact_sha256")):
        raise ValueError("geometry mask authority differs")
    if queryable.get("contract") != QUERYABLE_CONTRACT or queryable_path.stem != sha(queryable):
        raise ValueError("queryable Context authority differs")
    if verified.get("contract") != VERIFIED_CONTRACT or verified_path.stem != sha(verified):
        raise ValueError("verified Context authority differs")
    if min(tier_b_batch_size, tier_a_budget, tier_b_budget) < 1:
        raise ValueError("production schedule bounds must be positive")

    roots = list(portfolio.get("roots", []))
    tier_a = sorted((x for x in roots if x.get("root_tier") == TIER_A), key=lambda x: x["root_id"])
    tier_b = sorted((x for x in roots if x.get("root_tier") == TIER_B), key=lambda x: int(x["portfolio_ordinal"]))
    if len(roots) != 512 or len(tier_a) != 10 or len(tier_b) != 502:
        raise ValueError("expected Generation4 512=10A+502B portfolio")
    if len({str(x["root_id"]) for x in roots}) != 512:
        raise ValueError("portfolio root identity is duplicated")
    if str(portfolio.get("geometry_design_mask_sha256")) != mask_path.stem \
            or str(queryable.get("geometry_design_mask_sha256")) != mask_path.stem:
        raise ValueError("portfolio/queryable geometry mask binding differs")
    if str(portfolio.get("verified_context_artifact_sha256")) != verified_path.stem:
        raise ValueError("portfolio verified Context binding differs")
    queryable_ids = {str(x["portfolio_root_id"]) for x in queryable.get("records", [])}
    if queryable_ids != {str(x["root_id"]) for x in tier_b}:
        raise ValueError("Tier B portfolio/queryable inventory differs")

    wave_count = math.ceil(len(tier_b) / tier_b_batch_size)
    waves = []
    covered_b: set[str] = set()
    for wave_index in range(wave_count):
        selected_b = tier_b[wave_index * tier_b_batch_size:(wave_index + 1) * tier_b_batch_size]
        tasks = []
        for root in tier_a + selected_b:
            root_id = str(root["root_id"])
            tier = str(root["root_tier"])
            tree_id = sha({
                "contract": "generation4-production-root-tree-binding-v1",
                "generation": 4, "root_id": root_id,
                "source_context_id": str(root["source_context_id"]),
            })
            tasks.append({
                "tree_id": tree_id, "root_id": root_id,
                "source_context_id": str(root["source_context_id"]),
                "scaffold_id": str(root["scaffold_id"]), "root_tier": tier,
                "wave_index": wave_index,
                "simulation_budget": tier_a_budget if tier == TIER_A else tier_b_budget,
                "activation_mode": (
                    "RESTORE_REWARDED_SNAPSHOT" if tier == TIER_A and wave_index else "INITIALIZE_TREE"
                ),
                "previous_rewarded_snapshot_required": tier == TIER_A and wave_index > 0,
                "geometry_design_mask_sha256": mask_path.stem,
                "on_demand_packing_required": True,
            })
        selected_ids = {str(x["root_id"]) for x in selected_b}
        if covered_b & selected_ids:
            raise ValueError("Tier B root was scheduled twice in the first coverage epoch")
        covered_b.update(selected_ids)
        core = {
            "contract": "generation4-production-mixed-tier-wave-v1",
            "wave_index": wave_index, "task_count": len(tasks),
            "tier_a_tree_count": len(tier_a), "tier_b_tree_count": len(selected_b),
            "simulation_budget": sum(int(x["simulation_budget"]) for x in tasks),
            "tasks": tasks,
            "terminal_transaction_required_before_next_wave": True,
            "rewarded_snapshot_commit_required_before_next_wave": True,
            "checkpoint_change_within_wave_forbidden": True,
        }
        waves.append({**core, "wave_fingerprint": sha(core)})
    if covered_b != {str(x["root_id"]) for x in tier_b}:
        raise ValueError("Tier B first-epoch coverage is incomplete")

    core = {
        "contract": CONTRACT, "target_id": str(portfolio["target_id"]),
        "generation": 4, "portfolio_sha256": portfolio_path.stem,
        "geometry_design_mask_sha256": mask_path.stem,
        "queryable_context_sha256": queryable_path.stem,
        "verified_context_sha256": verified_path.stem,
        "total_root_count": 512, "tier_a_root_count": 10,
        "tier_b_root_count": 502, "tier_b_batch_size": tier_b_batch_size,
        "tier_a_simulation_budget": tier_a_budget,
        "tier_b_simulation_budget": tier_b_budget,
        "coverage_epoch_wave_count": wave_count,
        "wave_count": len(waves), "waves": waves,
        "all_tier_b_roots_covered_exactly_once": True,
        "all_tier_a_roots_persist_across_waves": True,
        "geometry_mask_required": True, "on_demand_packing_required": True,
        "terminal_transaction_required_inside_every_wave": True,
        "legacy_41_root_runner_forbidden": True,
    }
    return {**core, "authority_fingerprint": sha(core)}


def initial_coverage_ledger(authority: Mapping[str, Any]) -> dict[str, Any]:
    core = {
        "contract": "generation4-production-coverage-ledger-v1",
        "authority_fingerprint": authority["authority_fingerprint"],
        "coverage_epoch": 0, "next_wave_index": 0,
        "committed_wave_fingerprints": [], "covered_tier_b_root_ids": [],
        "rewarded_snapshot_by_tree_id": {}, "checkpoint_by_wave": {},
    }
    return {**core, "ledger_fingerprint": sha(core)}
