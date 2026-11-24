"""Candidate-identity extension of the frozen production complex-validity gate."""

from __future__ import annotations

import hashlib
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.evaluators.complex_validity_gate import (
    ComplexValidityGateConfig,
    evaluate_complex_validity,
)


MCTS_PORTFOLIO_COMPLEX_VALIDITY_DECISION_CONTRACT = (
    "mcts-portfolio-complex-validity-decision-v1"
)
MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT = (
    "mcts-portfolio-complex-validity-gate-v1"
)


class MCTSPortfolioComplexValidityError(ValueError):
    pass


def evaluate_candidate_complex_validity(
    evidence: Mapping[str, Any],
    *,
    config: ComplexValidityGateConfig | None = None,
) -> dict[str, Any]:
    candidate_id = str(evidence.get("candidate_id", ""))
    root_id = str(evidence.get("root_id", ""))
    context_id = str(evidence.get("context_id", ""))
    path_fingerprint = str(evidence.get("path_fingerprint", ""))
    if any(len(value) != 64 for value in (candidate_id, root_id, context_id, path_fingerprint)):
        raise MCTSPortfolioComplexValidityError("candidate search identity is invalid")
    base = evaluate_complex_validity(evidence, config=config)
    base.pop("decision_fingerprint", None)
    core = {
        **base,
        "contract": MCTS_PORTFOLIO_COMPLEX_VALIDITY_DECISION_CONTRACT,
        "candidate_id": candidate_id,
        "root_id": root_id,
        "task_id": evidence["task_id"],
        "context_id": context_id,
        "scaffold_static_id": evidence["scaffold_static_id"],
        "scaffold_id": evidence["scaffold_id"],
        "pose_id": evidence["pose_id"],
        "sequence": evidence["sequence"],
        "search_path_node_ids": evidence["search_path_node_ids"],
        "path_fingerprint": path_fingerprint,
        "terminal_compatible_packing_fingerprints": evidence[
            "terminal_compatible_packing_fingerprints"
        ],
        "native_terminal_backup_status": (
            "PENDING_INTERFACE_CHEMISTRY"
            if base["validity_status"] == "PASS"
            else "PENDING_HARD_GATE_BACKUP"
        ),
        "native_terminal_tree_backup_count": 0,
        "rl_replay_record_count": 0,
    }
    return {
        **core,
        "decision_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
    }
