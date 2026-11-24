from __future__ import annotations

from collections.abc import Callable, Mapping
from typing import Any

CONTRACT = "generation4-full-wave-integration-v1"


class Generation4FullWaveIntegrationError(RuntimeError):
    pass


STAGES = (
    "search",
    "terminal_inventory",
    "esmfold",
    "monomer_gate",
    "boltz2",
    "interface_validity_chemistry",
    "anchor_reward_fanout",
    "exactly_once_backup",
    "rewarded_snapshot_commit",
    "policy_value_replay",
    "coverage_ledger_commit",
)


def run_full_wave(*, context: Mapping[str, Any], stages: Mapping[str, Callable[[Mapping[str, Any]], Mapping[str, Any]]]) -> dict[str, Any]:
    """Execute one complete production wave and publish continuation only at the end.

    Stage implementations own their content-addressed artifacts.  This coordinator
    only advances state after every stage reports PASS, so a partial terminal
    transaction can be resumed but can never activate the next wave.
    """
    missing = [name for name in STAGES if name not in stages]
    if missing:
        raise Generation4FullWaveIntegrationError("missing wave stages: " + ",".join(missing))
    state = dict(context)
    completed: list[str] = []
    for name in STAGES:
        result = dict(stages[name](dict(state)))
        if result.get("status") != "PASS":
            raise Generation4FullWaveIntegrationError(f"wave stage failed: {name}")
        state[name] = result
        completed.append(name)
    coverage = state["coverage_ledger_commit"]
    if not coverage.get("next_wave_activation_eligible"):
        raise Generation4FullWaveIntegrationError("coverage commit is not continuation eligible")
    return {
        "contract": CONTRACT,
        "status": "PASS",
        "wave_index": int(context["wave_index"]),
        "completed_stages": completed,
        "terminal_transaction_inside_wave": True,
        "next_wave_activation_eligible": True,
        "next_coverage_ledger": coverage["next_coverage_ledger"],
    }


__all__ = ["CONTRACT", "STAGES", "Generation4FullWaveIntegrationError", "run_full_wave"]
