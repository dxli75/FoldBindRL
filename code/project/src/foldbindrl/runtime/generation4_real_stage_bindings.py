from __future__ import annotations

STAGE_BINDINGS = {
    "search": ("cli", "scripts/run/run_generation4_formal_wave_search.py", True),
    "terminal_inventory": ("module", "foldbindrl.mcts.generation4_terminal_request_inventory", True),
    "terminal_portfolio": ("cli", "scripts/data/build_generation4_wave_terminal_portfolio.py", True),
    "esmfold": ("cli", "scripts/run/run_terminal_workplan_esmfold.py", True),
    "monomer_gate": ("cli", "scripts/data/evaluate_production_monomer_gate.py", True),
    "boltz2": ("cli", "scripts/data/build_mcts_portfolio_boltz2_workplan.py", True),
    "interface": ("cli", "scripts/data/cache_boltz2_complex_interface_evidence.py", True),
    "validity": ("cli", "scripts/data/cache_mcts_portfolio_complex_validity_gate.py", True),
    "chemistry": ("cli", "scripts/data/cache_mcts_portfolio_interface_chemistry.py", True),
    "anchor_reward_fanout": ("cli", "scripts/data/build_raw_packing_bound_anchor_realization.py", True),
    "exactly_once_backup": ("module", "foldbindrl.mcts.multi_wave_native_terminal_backup", False),
    "rewarded_snapshots": ("module", "foldbindrl.mcts.atomic_multi_tree_rewarded_snapshot_commit", False),
    "wave_replay": ("adapter_required", "R38", False),
    "replay_pool": ("module", "foldbindrl.rl.generation4_multi_wave_replay_pool", True),
    "coverage_commit": ("adapter_required", "R38", False),
}

def binding_report() -> dict:
    rows = [
        {"stage": stage, "kind": kind, "target": target, "parameterized": parameterized}
        for stage, (kind, target, parameterized) in STAGE_BINDINGS.items()
    ]
    return {
        "contract": "generation4-real-stage-bindings-v1",
        "stage_count": len(rows),
        "parameterized_stage_count": sum(int(row["parameterized"]) for row in rows),
        "write_tail_generalization_required": [
            row["stage"] for row in rows if not row["parameterized"]
        ],
        "bindings": rows,
    }
