"""Exactly-once, event-sourced native terminal backup for persisted MCTS paths."""

from __future__ import annotations

import hashlib
import math
from collections import Counter, defaultdict
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.mcts.production_workplan import PRODUCTION_MCTS_WORKPLAN_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
)
from foldbindrl.terminal.terminal_truth_ledger import native_backup_receipt


NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT = "mcts-native-terminal-backup-ledger-v1"
NATIVE_TERMINAL_LABEL_CONTRACT = "mcts-portfolio-native-terminal-label-v1"
NATIVE_TERMINAL_COMMIT_CONTRACT = "mcts-portfolio-native-terminal-backup-commit-v1"


class NativeTerminalBackupError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _unique(rows: Sequence[Mapping[str, Any]], key: str, label: str) -> dict[str, Mapping[str, Any]]:
    result: dict[str, Mapping[str, Any]] = {}
    for row in rows:
        identity = str(row.get(key, ""))
        if len(identity) != 64 or identity in result:
            raise NativeTerminalBackupError(f"{label} identity is invalid or duplicated")
        result[identity] = row
    return result


def _label(decision: Mapping[str, Any], *, source_terminal_sha256: str) -> dict[str, Any]:
    value = float(decision.get("backup_value", float("nan")))
    decision_fingerprint = str(decision.get("decision_fingerprint", ""))
    candidate_id = str(decision.get("candidate_id", ""))
    if not math.isfinite(value) or not -1.0 <= value <= 1.0 \
            or len(decision_fingerprint) != 64 or len(candidate_id) != 64:
        raise NativeTerminalBackupError("terminal label identity or value is invalid")
    identity = {
        "contract": "mcts-portfolio-native-terminal-label-identity-v1",
        "source_terminal_evaluation_sha256": source_terminal_sha256,
        "candidate_id": candidate_id,
        "terminal_decision_fingerprint": decision_fingerprint,
    }
    core = {
        **identity,
        "contract": NATIVE_TERMINAL_LABEL_CONTRACT,
        "label_id": _sha(identity),
        "root_id": str(decision["root_id"]),
        "task_id": str(decision["task_id"]),
        "terminal_status": str(decision["terminal_status"]),
        "target_value": value,
    }
    return {**core, "label_fingerprint": _sha(core)}


def _candidate_edge_history(
    *, candidate: Mapping[str, Any], task: Mapping[str, Any], path: Sequence[str],
) -> list[tuple[int, str, str]]:
    initial = [tuple(value) for value in task["initial_state"].get("mutation_history", [])]
    complete = [tuple(value) for value in candidate.get("mutation_history", [])]
    if complete[:len(initial)] != initial:
        raise NativeTerminalBackupError("candidate mutation history does not extend the search root")
    edges = complete[len(initial):]
    if len(edges) != len(path) - 1:
        raise NativeTerminalBackupError("candidate mutation edges differ from persisted search path")
    normalized: list[tuple[int, str, str]] = []
    for edge in edges:
        if len(edge) != 3:
            raise NativeTerminalBackupError("candidate mutation edge is invalid")
        position, previous, amino_acid = int(edge[0]), str(edge[1]), str(edge[2])
        if position < 0 or len(previous) != 1 or len(amino_acid) != 1 or previous == amino_acid:
            raise NativeTerminalBackupError("candidate mutation edge contents are invalid")
        normalized.append((position, previous, amino_acid))
    return normalized


def _updated_policy_target(
    result: Mapping[str, Any], action_updates: Sequence[tuple[int, str, float]],
) -> list[dict[str, Any]]:
    rows = [dict(value) for value in result.get("root_policy_target", [])]
    by_action = {(int(value["position"]), str(value["amino_acid"])): value for value in rows}
    if len(by_action) != len(rows):
        raise NativeTerminalBackupError("root policy target contains duplicate actions")
    grouped: dict[tuple[int, str], list[float]] = defaultdict(list)
    for position, amino_acid, target_value in action_updates:
        grouped[(position, amino_acid)].append(float(target_value))
    for action, values in grouped.items():
        if action not in by_action:
            raise NativeTerminalBackupError("native path first action is absent from the root policy target")
        row = by_action[action]
        old_visits = int(row["visit_count"])
        old_mean = float(row["mean_value"])
        new_visits = old_visits + len(values)
        row["visit_count"] = new_visits
        row["mean_value"] = (old_mean * old_visits + sum(values)) / new_visits
        row["native_terminal_visit_increment"] = len(values)
        row["native_terminal_value_sum_increment"] = sum(values)
    total = sum(int(value["visit_count"]) for value in rows)
    if total < 1:
        raise NativeTerminalBackupError("updated root child visits are empty")
    for row in rows:
        row.setdefault("native_terminal_visit_increment", 0)
        row.setdefault("native_terminal_value_sum_increment", 0.0)
        row["visit_probability"] = int(row["visit_count"]) / total
    return rows


def build_native_terminal_backup_ledger(
    *,
    search: Mapping[str, Any],
    search_sha256: str,
    workplan: Mapping[str, Any],
    workplan_sha256: str,
    portfolio: Mapping[str, Any],
    portfolio_sha256: str,
    terminal: Mapping[str, Any],
    terminal_sha256: str,
) -> dict[str, Any]:
    if any(len(value) != 64 for value in (
        search_sha256, workplan_sha256, portfolio_sha256, terminal_sha256,
    )):
        raise NativeTerminalBackupError("source artifact digest is invalid")
    if search.get("contract") != PRODUCTION_MCTS_SEARCH_RUN_CONTRACT \
            or search.get("search_execution_status") != "COMPLETE" \
            or int(search.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(search.get("rl_replay_record_count", -1)) != 0:
        raise NativeTerminalBackupError("source search is incomplete or already contains learning state")
    if workplan.get("contract") != PRODUCTION_MCTS_WORKPLAN_CONTRACT \
            or str(search.get("source_workplan_sha256")) != workplan_sha256:
        raise NativeTerminalBackupError("search/workplan provenance differs")
    if portfolio.get("contract") != TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT \
            or str(portfolio.get("source_search_run_sha256")) != search_sha256:
        raise NativeTerminalBackupError("portfolio/search provenance differs")
    if terminal.get("contract") != MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT \
            or terminal.get("production_terminal_evaluator_status") != "COMPLETE" \
            or terminal.get("terminal_metric_mapping_status") != "FROZEN" \
            or terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT" \
            or str(terminal.get("source_search_run_sha256")) != search_sha256 \
            or str(terminal.get("source_portfolio_sha256")) != portfolio_sha256 \
            or int(terminal.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(terminal.get("rl_replay_record_count", -1)) != 0:
        raise NativeTerminalBackupError("terminal evaluations are incomplete or already committed")
    if len({str(value.get("target_id")) for value in (search, workplan, portfolio, terminal)}) != 1:
        raise NativeTerminalBackupError("backup source target identities differ")

    results = search.get("results")
    requests = search.get("terminal_requests")
    tasks = workplan.get("tasks")
    candidates = portfolio.get("candidates")
    decisions = terminal.get("decisions")
    inventories = (results, requests, tasks, candidates, decisions)
    if any(not isinstance(value, list) for value in inventories):
        raise NativeTerminalBackupError("backup source inventory is invalid")
    if len(results) != int(search.get("search_count", -1)) \
            or len(requests) != int(search.get("novel_terminal_request_count", -1)) \
            or len(tasks) != int(workplan.get("task_count", -1)) \
            or len(candidates) != int(portfolio.get("selected_candidate_count", -1)) \
            or len(decisions) != int(terminal.get("candidate_count", -1)) \
            or len(decisions) != int(terminal.get("backup_ready_count", -1)):
        raise NativeTerminalBackupError("backup source inventory count differs")

    result_by_task = _unique(results, "task_id", "search result")
    request_by_id = _unique(requests, "request_id", "terminal request")
    task_by_id = _unique(tasks, "task_id", "search task")
    candidate_by_id = _unique(candidates, "candidate_id", "portfolio candidate")
    decision_by_id = _unique(decisions, "candidate_id", "terminal decision")
    if set(result_by_task) != set(task_by_id) or set(candidate_by_id) != set(decision_by_id):
        raise NativeTerminalBackupError("search task or portfolio terminal coverage differs")

    commits: list[dict[str, Any]] = []
    commits_by_task: dict[str, list[dict[str, Any]]] = defaultdict(list)
    node_accumulator: dict[tuple[str, str], dict[str, Any]] = {}
    for candidate_id in sorted(candidate_by_id):
        candidate = candidate_by_id[candidate_id]
        decision = decision_by_id[candidate_id]
        request_id = str(candidate.get("source_request_id", ""))
        task_id = str(candidate.get("task_id", ""))
        if request_id not in request_by_id or task_id not in result_by_task:
            raise NativeTerminalBackupError("portfolio candidate has no source request or search result")
        request = request_by_id[request_id]
        result = result_by_task[task_id]
        task = task_by_id[task_id]
        identity_keys = (
            "root_id", "task_id", "context_id", "scaffold_id", "pose_id", "sequence",
            "mutation_history", "terminal_compatible_packing_fingerprints", "path_fingerprint",
        )
        if any(candidate.get(key) != request.get(key) for key in identity_keys) \
                or any(decision.get(key) != candidate.get(key) for key in identity_keys):
            raise NativeTerminalBackupError("candidate, request and terminal decision identity differs")
        path = [str(value) for value in candidate.get("search_path_node_ids", [])]
        if not path or path != [str(value) for value in request.get("search_path_node_ids", [])] \
                or path != [str(value) for value in decision.get("search_path_node_ids", [])] \
                or path[0] != str(result.get("root_node_id", "")) \
                or str(candidate.get("path_fingerprint")) != _sha(path) \
                or len(set(path)) != len(path):
            raise NativeTerminalBackupError("candidate search path identity differs")
        pending = decision.get("pending_backup_payload")
        if not isinstance(pending, Mapping) \
                or pending.get("candidate_id") != candidate_id \
                or pending.get("root_id") != candidate.get("root_id") \
                or pending.get("task_id") != task_id \
                or pending.get("terminal_node_id") != path[-1] \
                or pending.get("search_path_node_ids") != path \
                or pending.get("path_fingerprint") != _sha(path) \
                or float(pending.get("target_value", float("nan"))) != float(decision["backup_value"]) \
                or pending.get("source_terminal_decision_fingerprint") != decision.get("decision_fingerprint") \
                or decision.get("backup_ready") is not True \
                or decision.get("backup_applied") is not False:
            raise NativeTerminalBackupError("pending native backup payload differs from terminal truth")

        label = _label(decision, source_terminal_sha256=terminal_sha256)
        receipt = native_backup_receipt(
            search_id=str(result["search_id"]),
            simulation_id=request_id,
            path_node_ids=path,
            terminal_label_id=label["label_id"],
            terminal_decision_fingerprint=str(decision["decision_fingerprint"]),
            target_value=float(decision["backup_value"]),
        )
        if receipt["path_fingerprint"] != _sha(path):
            raise NativeTerminalBackupError("native receipt path fingerprint differs")
        edges = _candidate_edge_history(candidate=candidate, task=task, path=path)
        commit_core = {
            "contract": NATIVE_TERMINAL_COMMIT_CONTRACT,
            "candidate_id": candidate_id,
            "source_request_id": request_id,
            "task_id": task_id,
            "root_id": str(candidate["root_id"]),
            "search_id": str(result["search_id"]),
            "terminal_status": str(decision["terminal_status"]),
            "terminal_label": label,
            "native_backup_receipt": receipt,
            "search_edge_history": [list(value) for value in edges],
            "commit_status": "APPLIED_TO_EVENT_SOURCED_TREE_STATE",
        }
        commit = {**commit_core, "commit_fingerprint": _sha(commit_core)}
        commits.append(commit)
        commits_by_task[task_id].append(commit)
        for node_id in path:
            key = (str(result["search_id"]), node_id)
            row = node_accumulator.setdefault(key, {
                "contract": "mcts-native-terminal-node-delta-v1",
                "search_id": str(result["search_id"]),
                "node_id": node_id,
                "native_visit_increment": 0,
                "native_value_sum_increment": 0.0,
                "backup_ids": [],
            })
            row["native_visit_increment"] += 1
            row["native_value_sum_increment"] += float(decision["backup_value"])
            row["backup_ids"].append(receipt["backup_id"])

    backup_ids = [value["native_backup_receipt"]["backup_id"] for value in commits]
    if len(set(backup_ids)) != len(backup_ids):
        raise NativeTerminalBackupError("duplicate native backup receipt identity was rejected")

    node_deltas = []
    for key in sorted(node_accumulator):
        row = node_accumulator[key]
        row["backup_ids"].sort()
        core = dict(row)
        node_deltas.append({**core, "delta_fingerprint": _sha(core)})

    search_updates = []
    policy_supervision_count = 0
    for task_id in sorted(result_by_task):
        result = result_by_task[task_id]
        task_commits = commits_by_task.get(task_id, [])
        actions: list[tuple[int, str, float]] = []
        for commit in task_commits:
            edges = commit["search_edge_history"]
            if edges:
                actions.append((
                    int(edges[0][0]), str(edges[0][2]),
                    float(commit["native_backup_receipt"]["target_value"]),
                ))
        updated_policy = _updated_policy_target(result, actions) if actions else [
            dict(value) for value in result.get("root_policy_target", [])
        ]
        policy_eligible = bool(actions)
        policy_supervision_count += int(policy_eligible)
        native_count = len(task_commits)
        update_core = {
            "contract": "mcts-native-terminal-search-result-update-v1",
            "task_id": task_id,
            "root_id": str(result["root_id"]),
            "search_id": str(result["search_id"]),
            "root_node_id": str(result["root_node_id"]),
            "original_root_visit_count": int(result["root_visit_count"]),
            "native_terminal_backup_count": native_count,
            "native_terminal_target_sum": sum(
                float(value["native_backup_receipt"]["target_value"]) for value in task_commits
            ),
            "backed_up_root_visit_count": int(result["root_visit_count"]) + native_count,
            "backed_up_root_policy_target": updated_policy,
            "root_policy_target_status": (
                "NATIVE_TERMINAL_AUGMENTED" if policy_eligible
                else "PROVISIONAL_NO_SELECTED_NATIVE_TERMINAL"
            ),
            "policy_supervision_eligible": policy_eligible,
            "backup_ids": sorted(
                value["native_backup_receipt"]["backup_id"] for value in task_commits
            ),
        }
        search_updates.append({**update_core, "update_fingerprint": _sha(update_core)})

    status_counts = Counter(str(value["terminal_status"]) for value in commits)
    native_count = len(commits)
    if native_count != int(terminal["candidate_count"]):
        raise NativeTerminalBackupError("not every terminal decision received a native backup")
    core = {
        "contract": NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
        "target_id": str(terminal["target_id"]),
        "source_search_run_sha256": search_sha256,
        "source_search_workplan_sha256": workplan_sha256,
        "source_portfolio_sha256": portfolio_sha256,
        "source_terminal_evaluation_sha256": terminal_sha256,
        "source_search_artifact_immutable": True,
        "backup_commit_mode": "EVENT_SOURCED_FULL_PATH_NODE_DELTAS",
        "simulation_identity_semantics": "SOURCE_TERMINAL_REQUEST_ID",
        "candidate_count": len(commits),
        "native_terminal_tree_backup_count": native_count,
        "distinct_backed_up_search_count": len(commits_by_task),
        "distinct_backed_up_root_count": len({value["root_id"] for value in commits}),
        "distinct_backed_up_node_count": len(node_deltas),
        "terminal_status_counts": dict(sorted(status_counts.items())),
        "negative_hard_gate_backup_count": sum(
            value["terminal_status"] != "PASS_REWARD_READY" for value in commits
        ),
        "continuous_reward_backup_count": sum(
            value["terminal_status"] == "PASS_REWARD_READY" for value in commits
        ),
        "receipts": commits,
        "node_deltas": node_deltas,
        "search_result_updates": search_updates,
        "exactly_once_backup_status": "COMPLETE",
        "native_terminal_search_path_backup_status": "COMPLETE",
        "policy_supervision_record_count": policy_supervision_count,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": native_count > 0 and policy_supervision_count > 0,
        "production_rl_training_eligible": False,
    }
    return {**core, "ledger_fingerprint": _sha(core)}
