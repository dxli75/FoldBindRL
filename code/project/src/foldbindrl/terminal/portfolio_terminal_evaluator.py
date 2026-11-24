"""Complete terminal decisions bound to MCTS candidate and search-path identity."""

from __future__ import annotations

import hashlib
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.production_terminal_evaluator import (
    ProductionTerminalMetricConfig,
    evaluate_passing_complex,
)


MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT = "mcts-portfolio-terminal-evaluation-v1"
MCTS_PORTFOLIO_TERMINAL_DECISION_CONTRACT = "mcts-portfolio-terminal-decision-v1"


class MCTSPortfolioTerminalEvaluationError(ValueError):
    pass


def evaluate_portfolio_candidate(
    *, candidate: Mapping[str, Any], monomer: Mapping[str, Any],
    interface: Mapping[str, Any] | None = None,
    validity: Mapping[str, Any] | None = None,
    chemistry: Mapping[str, Any] | None = None,
    anchor: Mapping[str, Any] | None = None,
    config: ProductionTerminalMetricConfig | None = None,
) -> dict[str, Any]:
    candidate_id = str(candidate.get("candidate_id", ""))
    identity_keys = ("candidate_id", "root_id", "task_id", "context_id", "sequence", "path_fingerprint")
    if len(candidate_id) != 64 or any(candidate.get(key) != monomer.get(key) for key in identity_keys):
        raise MCTSPortfolioTerminalEvaluationError("portfolio candidate/monomer identity differs")
    path = [str(value) for value in candidate.get("search_path_node_ids", [])]
    if not path or path != [str(value) for value in monomer.get("search_path_node_ids", [])]:
        raise MCTSPortfolioTerminalEvaluationError("candidate search path differs")
    runtime_key = None
    metrics = None
    failure_stage = None
    failure_reasons = []
    if monomer.get("gate_status") != "PASS":
        failure_stage = "MONOMER"
        failure_reasons = list(monomer.get("failure_reasons", []))
        terminal_reward, backup_value = 0.0, -1.0
        terminal_status = "FAIL_MONOMER_GATE"
    else:
        if interface is None or validity is None \
                or any(interface.get(key) != candidate.get(key) for key in identity_keys) \
                or any(validity.get(key) != candidate.get(key) for key in identity_keys):
            raise MCTSPortfolioTerminalEvaluationError("candidate complex evidence identity differs")
        runtime_key = str(interface.get("runtime_request_key", ""))
        if len(runtime_key) != 64 or runtime_key != str(validity.get("runtime_request_key", "")):
            raise MCTSPortfolioTerminalEvaluationError("candidate complex runtime identity differs")
        if validity.get("validity_status") != "PASS":
            failure_stage = "COMPLEX_VALIDITY"
            failure_reasons = list(validity.get("failure_reasons", []))
            terminal_reward, backup_value = 0.0, -1.0
            terminal_status = "FAIL_COMPLEX_VALIDITY_GATE"
        else:
            if chemistry is None or anchor is None \
                    or any(chemistry.get(key) != candidate.get(key) for key in identity_keys) \
                    or any(anchor.get(key) != candidate.get(key) for key in identity_keys):
                raise MCTSPortfolioTerminalEvaluationError("passing candidate reward evidence differs")
            cfg = config or ProductionTerminalMetricConfig()
            metrics = evaluate_passing_complex(
                runtime_request_key=runtime_key, validity=validity,
                interface=interface, chemistry=chemistry,
                anchor_realization=anchor, config=cfg,
            )
            terminal_reward = float(metrics["terminal_reward"])
            backup_value = float(metrics["backup_value"])
            terminal_status = "PASS_REWARD_READY"
    backup_ready = "PACKING_AUTHORITY_UNRESOLVED" not in failure_reasons
    core = {
        "contract": MCTS_PORTFOLIO_TERMINAL_DECISION_CONTRACT,
        "candidate_id": candidate_id,
        "root_id": candidate["root_id"], "task_id": candidate["task_id"],
        "context_id": candidate["context_id"], "scaffold_id": candidate["scaffold_id"],
        "pose_id": candidate["pose_id"], "sequence": candidate["sequence"],
        "mutation_history": candidate["mutation_history"],
        "terminal_compatible_packing_fingerprints": candidate[
            "terminal_compatible_packing_fingerprints"
        ],
        "search_path_node_ids": path, "path_fingerprint": candidate["path_fingerprint"],
        "runtime_request_key": runtime_key, "terminal_status": terminal_status,
        "failure_stage": failure_stage, "failure_reasons": failure_reasons,
        "terminal_metrics": metrics, "terminal_reward": terminal_reward,
        "backup_value": backup_value, "backup_ready": backup_ready, "backup_applied": False,
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
    }
    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    return {
        **core, "decision_fingerprint": fingerprint,
        "pending_backup_payload": ({
            "candidate_id": candidate_id, "root_id": candidate["root_id"],
            "task_id": candidate["task_id"], "terminal_node_id": path[-1],
            "search_path_node_ids": path, "path_fingerprint": candidate["path_fingerprint"],
            "target_value": backup_value,
            "source_terminal_decision_fingerprint": fingerprint,
        } if backup_ready else None),
    }
