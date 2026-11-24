"""Immutable terminal truth labels and identity-only native backup receipts."""

from __future__ import annotations

import hashlib
import math
from collections.abc import Mapping, Sequence
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical


TERMINAL_TRUTH_LEDGER_CONTRACT = "terminal-truth-value-label-ledger-v1"
NATIVE_BACKUP_RECEIPT_CONTRACT = "native-terminal-simulation-backup-receipt-v1"


class TerminalTruthLedgerError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def terminal_truth_label(
    decision: Mapping[str, Any], *, source_terminal_evaluation_sha256: str,
) -> dict[str, Any]:
    if len(source_terminal_evaluation_sha256) != 64:
        raise TerminalTruthLedgerError("terminal evaluation digest is invalid")
    if decision.get("backup_ready") is not True \
            or decision.get("backup_applied") is not False \
            or int(decision.get("mcts_backup_count", -1)) != 0 \
            or int(decision.get("rl_replay_record_count", -1)) != 0:
        raise TerminalTruthLedgerError("terminal decision already contains learning side effects")
    root_id = str(decision["root_id"])
    terminal_key = str(decision["terminal_key"])
    decision_fingerprint = str(decision["decision_fingerprint"])
    value = float(decision["backup_value"])
    reward = float(decision["terminal_reward"])
    if any(len(item) != 64 for item in (root_id, terminal_key, decision_fingerprint)):
        raise TerminalTruthLedgerError("terminal decision identity is invalid")
    if not math.isfinite(value) or not -1.0 <= value <= 1.0 \
            or not math.isfinite(reward) or not 0.0 <= reward <= 1.0:
        raise TerminalTruthLedgerError("terminal target is outside its valid range")
    identity = {
        "contract": "terminal-truth-value-label-identity-v1",
        "source_terminal_evaluation_sha256": source_terminal_evaluation_sha256,
        "root_id": root_id,
        "terminal_key": terminal_key,
        "terminal_decision_fingerprint": decision_fingerprint,
    }
    label_id = _sha(identity)
    core = {
        **identity,
        "contract": "terminal-truth-value-label-v1",
        "label_id": label_id,
        "sequence": str(decision["sequence"]),
        "context_id": str(decision["context_id"]),
        "scaffold_id": str(decision["scaffold_id"]),
        "pose_id": str(decision["pose_id"]),
        "terminal_status": str(decision["terminal_status"]),
        "failure_stage": decision.get("failure_stage"),
        "terminal_reward": reward,
        "value_target": value,
        "value_supervision_eligible": True,
        "policy_supervision_eligible": False,
        "rl_replay_eligible": False,
        "tree_path_backup_applied": False,
    }
    return {**core, "label_fingerprint": _sha(core)}


def native_backup_receipt(
    *, search_id: str, simulation_id: str, path_node_ids: Sequence[str],
    terminal_label_id: str, terminal_decision_fingerprint: str, target_value: float,
) -> dict[str, Any]:
    if len(search_id) != 64 or not simulation_id \
            or len(terminal_label_id) != 64 or len(terminal_decision_fingerprint) != 64:
        raise TerminalTruthLedgerError("native backup identity is incomplete")
    path = tuple(str(value) for value in path_node_ids)
    if not path or any(len(value) != 64 for value in path) or len(set(path)) != len(path):
        raise TerminalTruthLedgerError("native backup path is empty, invalid, or cyclic")
    value = float(target_value)
    if not math.isfinite(value) or not -1.0 <= value <= 1.0:
        raise TerminalTruthLedgerError("native backup value is outside [-1, 1]")
    identity = {
        "contract": "native-terminal-simulation-backup-identity-v1",
        "search_id": search_id,
        "simulation_id": simulation_id,
    }
    core = {
        **identity,
        "contract": NATIVE_BACKUP_RECEIPT_CONTRACT,
        "backup_id": _sha(identity),
        "path_node_ids": list(path),
        "path_fingerprint": _sha(list(path)),
        "terminal_label_id": terminal_label_id,
        "terminal_decision_fingerprint": terminal_decision_fingerprint,
        "target_value": value,
        "expected_visit_increment_per_path_node": 1,
        "expected_value_sum_increment_per_path_node": value,
        "receipt_semantics": "ONE_SEARCH_SIMULATION_ONE_NATIVE_TERMINAL_PATH_BACKUP",
    }
    return {**core, "receipt_fingerprint": _sha(core)}


def build_terminal_truth_ledger(
    terminal_evaluations: Mapping[str, Any], *, source_sha256: str,
) -> dict[str, Any]:
    if terminal_evaluations.get("contract") != \
            "production-structure-terminal-evaluation-collection-v1" \
            or terminal_evaluations.get("production_terminal_evaluator_status") != "COMPLETE" \
            or terminal_evaluations.get("terminal_metric_mapping_status") != "FROZEN":
        raise TerminalTruthLedgerError("production terminal evaluations are incomplete")
    if int(terminal_evaluations.get("mcts_backup_count", -1)) != 0 \
            or int(terminal_evaluations.get("rl_replay_record_count", -1)) != 0:
        raise TerminalTruthLedgerError("terminal evaluations already contain learning state")
    decisions = terminal_evaluations.get("decisions")
    if not isinstance(decisions, list) \
            or len(decisions) != int(terminal_evaluations.get("candidate_count", -1)):
        raise TerminalTruthLedgerError("terminal decision inventory differs")
    labels = [
        terminal_truth_label(value, source_terminal_evaluation_sha256=source_sha256)
        for value in decisions
    ]
    labels.sort(key=lambda value: value["label_id"])
    if len({value["label_id"] for value in labels}) != len(labels) \
            or len({value["root_id"] for value in labels}) != len(labels):
        raise TerminalTruthLedgerError("terminal truth labels are duplicated")
    negative = sum(float(value["value_target"]) == -1.0 for value in labels)
    continuous = sum(value["terminal_status"] == "PASS_REWARD_READY" for value in labels)
    core = {
        "contract": TERMINAL_TRUTH_LEDGER_CONTRACT,
        "target_id": terminal_evaluations["target_id"],
        "source_terminal_evaluation_sha256": source_sha256,
        "source_terminal_metric_config_fingerprint": terminal_evaluations[
            "metric_config_fingerprint"
        ],
        "terminal_truth_record_count": len(labels),
        "negative_hard_gate_label_count": negative,
        "continuous_interface_label_count": continuous,
        "labels": labels,
        "value_supervision_record_count": len(labels),
        "policy_supervision_record_count": 0,
        "rl_replay_record_count": 0,
        "native_terminal_tree_backup_count": 0,
        "terminal_truth_status": "COMPLETE",
        "native_backup_receipt_contract_status": "READY",
        "production_mcts_runner_status": "PENDING_SEARCH_PATH_INTEGRATION",
        "training_readiness": "VALUE_WARM_START_ONLY_POLICY_TARGETS_PENDING",
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "ledger_fingerprint": _sha(core)}
