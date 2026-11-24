"""Candidate bindings between portfolio validity decisions and complex evidence."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from foldbindrl.mcts.portfolio_complex_interface import MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT


MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT = "mcts-portfolio-interface-chemistry-v1"


class MCTSPortfolioInterfaceChemistryError(ValueError):
    pass


def valid_candidate_bindings(
    interface: Mapping[str, Any], gate: Mapping[str, Any],
) -> tuple[tuple[Mapping[str, Any], Mapping[str, Any]], ...]:
    if interface.get("contract") != MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT \
            or gate.get("contract") != MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT:
        raise MCTSPortfolioInterfaceChemistryError("portfolio interface or gate contract differs")
    sources = interface.get("results")
    decisions = gate.get("decisions")
    eligible = gate.get("eligible_candidate_ids")
    if not isinstance(sources, Sequence) or isinstance(sources, (str, bytes)) \
            or not isinstance(decisions, Sequence) or isinstance(decisions, (str, bytes)) \
            or not isinstance(eligible, Sequence) or isinstance(eligible, (str, bytes)):
        raise MCTSPortfolioInterfaceChemistryError("candidate evidence inventory is absent")
    source_by_id = {str(value.get("candidate_id", "")): value for value in sources}
    decision_by_id = {str(value.get("candidate_id", "")): value for value in decisions}
    eligible_ids = {str(value) for value in eligible}
    if "" in source_by_id or "" in decision_by_id \
            or len(source_by_id) != len(sources) or len(decision_by_id) != len(decisions):
        raise MCTSPortfolioInterfaceChemistryError("candidate identity is empty or duplicated")
    passing_ids = {
        candidate_id for candidate_id, value in decision_by_id.items()
        if value.get("validity_status") == "PASS"
    }
    if eligible_ids != passing_ids:
        raise MCTSPortfolioInterfaceChemistryError("eligible candidate inventory differs from decisions")
    bindings = []
    for candidate_id in sorted(eligible_ids):
        source = source_by_id.get(candidate_id)
        decision = decision_by_id[candidate_id]
        if source is None \
                or source.get("root_id") != decision.get("root_id") \
                or source.get("context_id") != decision.get("context_id") \
                or source.get("runtime_request_key") != decision.get("runtime_request_key") \
                or source.get("path_fingerprint") != decision.get("path_fingerprint"):
            raise MCTSPortfolioInterfaceChemistryError("valid candidate provenance differs")
        bindings.append((source, decision))
    return tuple(bindings)
