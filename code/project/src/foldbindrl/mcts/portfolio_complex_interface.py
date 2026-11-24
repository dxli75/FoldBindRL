"""Candidate-authoritative bindings for MCTS portfolio complex evidence."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT


MCTS_PORTFOLIO_BOLTZ2_BRIDGE_CONTRACT = "mcts-portfolio-boltz2-workplan-bridge-v1"
MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT = "mcts-portfolio-complex-interface-evidence-v1"


class MCTSPortfolioComplexInterfaceError(ValueError):
    pass


def candidate_task_bindings(
    workplan: Mapping[str, Any], gate: Mapping[str, Any],
) -> tuple[tuple[Mapping[str, Any], Mapping[str, Any]], ...]:
    if workplan.get("contract") != "boltz2-complex-execution-workplan-v1" \
            or workplan.get("bridge_contract") != MCTS_PORTFOLIO_BOLTZ2_BRIDGE_CONTRACT:
        raise MCTSPortfolioComplexInterfaceError("MCTS portfolio Boltz2 workplan contract differs")
    if gate.get("contract") != MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT:
        raise MCTSPortfolioComplexInterfaceError("MCTS portfolio monomer gate contract differs")
    eligible = gate.get("boltz_eligible_candidates")
    tasks = workplan.get("tasks")
    if not isinstance(eligible, Sequence) or isinstance(eligible, (str, bytes)) \
            or not isinstance(tasks, Sequence) or isinstance(tasks, (str, bytes)):
        raise MCTSPortfolioComplexInterfaceError("candidate or Boltz task inventory is absent")
    by_candidate = {str(value.get("candidate_id", "")): value for value in eligible}
    if "" in by_candidate or len(by_candidate) != len(eligible):
        raise MCTSPortfolioComplexInterfaceError("eligible candidate identity is empty or duplicated")
    bindings: list[tuple[Mapping[str, Any], Mapping[str, Any]]] = []
    seen: set[str] = set()
    for task in tasks:
        sequence = str(task.get("binder_resource", {}).get("sequence", ""))
        root_ids = {str(value) for value in task.get("root_ids", [])}
        candidate_ids = [str(value) for value in task.get("candidate_ids", [])]
        if not sequence or not root_ids or not candidate_ids:
            raise MCTSPortfolioComplexInterfaceError("Boltz task sequence or provenance is absent")
        for candidate_id in candidate_ids:
            candidate = by_candidate.get(candidate_id)
            if candidate is None or candidate_id in seen \
                    or str(candidate.get("sequence", "")) != sequence \
                    or str(candidate.get("root_id", "")) not in root_ids:
                raise MCTSPortfolioComplexInterfaceError("candidate/task sequence or root binding differs")
            seen.add(candidate_id)
            bindings.append((task, candidate))
    if seen != set(by_candidate):
        raise MCTSPortfolioComplexInterfaceError("Boltz tasks do not cover every eligible candidate")
    return tuple(sorted(bindings, key=lambda value: str(value[1]["candidate_id"])))
