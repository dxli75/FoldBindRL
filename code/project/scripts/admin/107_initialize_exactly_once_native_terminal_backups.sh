#!/usr/bin/env bash
# FoldBindRL_next Stage 10AU: commit MCTS portfolio terminal truth to search paths exactly once.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/107_initialize_exactly_once_native_terminal_backups.log"
    local payload="${log_root}/foldbindrl_stage10au_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AU_STATUS=FAIL\nRC=1071\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1071
    fi
    if [ ! -f "$project/src/foldbindrl/mcts/packing_puct_executor.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/production_workplan.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/terminal_candidate_portfolio.py" ] \
            || [ ! -f "$project/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" ] \
            || [ ! -f "$project/src/foldbindrl/terminal/terminal_truth_ledger.py" ]; then
        printf 'STAGE_10AU_STATUS=FAIL\nRC=1072\nREASON=STAGE_88_92_93_OR_105_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1072
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AU_STATUS=FAIL\nRC=1073\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1073
    fi
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        "$project/src/foldbindrl/mcts" "$project/scripts/data" \
        "$project/tests/unit/mcts" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1073

    cat >"$payload/src/foldbindrl/mcts/native_terminal_backup.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/commit_mcts_portfolio_terminal_backups.py" <<'PY'
#!/usr/bin/env python3
"""Commit evaluated MCTS portfolio terminals to persisted search paths exactly once."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.native_terminal_backup import (
    NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
    NativeTerminalBackupError,
    build_native_terminal_backup_ledger,
)
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.mcts.production_workplan import PRODUCTION_MCTS_WORKPLAN_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "native_terminal_backup_ledgers"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    for existing_path in sorted(root.glob("*.json")):
        existing = json.loads(existing_path.read_text(encoding="utf-8"))
        if existing.get("contract") != NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT:
            continue
        if existing.get("source_search_run_sha256") == document["source_search_run_sha256"]:
            if existing_path.read_bytes() == payload:
                return existing_path, digest, sha256_file(existing_path) == digest
            raise NativeTerminalBackupError(
                "source search already has a different native terminal backup ledger"
            )
    if output.exists() and output.read_bytes() != payload:
        raise NativeTerminalBackupError("content-addressed native backup ledger collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--portfolio-artifact", required=True, type=Path)
    parser.add_argument("--terminal-evaluation-artifact", required=True, type=Path)
    parser.add_argument("--expected-backup-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        search_path, search = load_content_addressed(
            args.search_run, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
        )
        workplan_path, workplan = load_content_addressed(
            args.search_workplan, PRODUCTION_MCTS_WORKPLAN_CONTRACT,
        )
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio_artifact, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        terminal_path, terminal = load_content_addressed(
            args.terminal_evaluation_artifact, MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
        )
        document = build_native_terminal_backup_ledger(
            search=search,
            search_sha256=search_path.stem,
            workplan=workplan,
            workplan_sha256=workplan_path.stem,
            portfolio=portfolio,
            portfolio_sha256=portfolio_path.stem,
            terminal=terminal,
            terminal_sha256=terminal_path.stem,
        )
        if document["native_terminal_tree_backup_count"] != args.expected_backup_count:
            raise NativeTerminalBackupError("native terminal backup count differs from expectation")
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "ledger_fingerprint": document["ledger_fingerprint"],
            "candidate_count": document["candidate_count"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
            "distinct_backed_up_search_count": document["distinct_backed_up_search_count"],
            "distinct_backed_up_root_count": document["distinct_backed_up_root_count"],
            "distinct_backed_up_node_count": document["distinct_backed_up_node_count"],
            "terminal_status_counts": document["terminal_status_counts"],
            "negative_hard_gate_backup_count": document["negative_hard_gate_backup_count"],
            "continuous_reward_backup_count": document["continuous_reward_backup_count"],
            "exactly_once_backup_status": document["exactly_once_backup_status"],
            "native_terminal_search_path_backup_status": document[
                "native_terminal_search_path_backup_status"
            ],
            "policy_supervision_record_count": document["policy_supervision_record_count"],
            "rl_replay_record_count": 0,
            "production_mcts_eligible": document["production_mcts_eligible"],
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (NativeTerminalBackupError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_native_terminal_backup.py" <<'PY'
from foldbindrl.mcts.native_terminal_backup import build_native_terminal_backup_ledger


def _documents():
    root_node = "1" * 64
    child_node = "2" * 64
    task_id = "3" * 64
    root_id = "4" * 64
    request_id = "5" * 64
    candidate_id = "6" * 64
    path = [root_node, child_node]
    from foldbindrl.context.generalized_multi_scaffold import canonical
    import hashlib
    path_fingerprint = hashlib.sha256(canonical(path)).hexdigest()
    candidate = {
        "candidate_id": candidate_id, "source_request_id": request_id,
        "root_id": root_id, "task_id": task_id, "context_id": "7" * 64,
        "scaffold_id": "HHH", "pose_id": "8" * 64, "sequence": "CAAA",
        "mutation_history": [[0, "A", "C"]],
        "terminal_compatible_packing_fingerprints": ["9" * 64],
        "search_path_node_ids": path, "path_fingerprint": path_fingerprint,
    }
    request = {
        **candidate, "request_id": request_id,
        "contract": "mcts-novel-terminal-structure-request-v1",
    }
    decision = {
        **candidate, "terminal_status": "PASS_REWARD_READY", "terminal_reward": 0.75,
        "backup_value": 0.5, "backup_ready": True, "backup_applied": False,
        "decision_fingerprint": "a" * 64, "native_terminal_tree_backup_count": 0,
        "rl_replay_record_count": 0,
    }
    decision["pending_backup_payload"] = {
        "candidate_id": candidate_id, "root_id": root_id, "task_id": task_id,
        "terminal_node_id": child_node, "search_path_node_ids": path,
        "path_fingerprint": path_fingerprint, "target_value": 0.5,
        "source_terminal_decision_fingerprint": "a" * 64,
    }
    search = {
        "contract": "production-packing-puct-search-run-v1", "target_id": "target",
        "source_workplan_sha256": "b" * 64, "search_execution_status": "COMPLETE",
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
        "search_count": 1, "novel_terminal_request_count": 1,
        "results": [{
            "task_id": task_id, "root_id": root_id, "search_id": "c" * 64,
            "root_node_id": root_node, "root_visit_count": 4,
            "root_policy_target": [{
                "position": 0, "amino_acid": "C", "visit_count": 3,
                "visit_probability": 1.0, "mean_value": 0.2,
            }],
        }],
        "terminal_requests": [request],
    }
    workplan = {
        "contract": "production-mcts-workplan-v1", "target_id": "target",
        "task_count": 1, "tasks": [{
            "task_id": task_id, "root_id": root_id,
            "initial_state": {"sequence": "AAAA", "mutation_history": []},
        }],
    }
    portfolio = {
        "contract": "mcts-terminal-candidate-portfolio-v1", "target_id": "target",
        "source_search_run_sha256": "d" * 64,
        "selected_candidate_count": 1, "candidates": [candidate],
    }
    terminal = {
        "contract": "mcts-portfolio-terminal-evaluation-v1", "target_id": "target",
        "source_search_run_sha256": "d" * 64, "source_portfolio_sha256": "e" * 64,
        "production_terminal_evaluator_status": "COMPLETE",
        "terminal_metric_mapping_status": "FROZEN",
        "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
        "candidate_count": 1, "backup_ready_count": 1, "decisions": [decision],
    }
    return search, workplan, portfolio, terminal


def test_exactly_once_backup_materializes_path_deltas_and_policy_update():
    search, workplan, portfolio, terminal = _documents()
    result = build_native_terminal_backup_ledger(
        search=search, search_sha256="d" * 64,
        workplan=workplan, workplan_sha256="b" * 64,
        portfolio=portfolio, portfolio_sha256="e" * 64,
        terminal=terminal, terminal_sha256="f" * 64,
    )
    assert result["native_terminal_tree_backup_count"] == 1
    assert result["distinct_backed_up_node_count"] == 2
    assert result["exactly_once_backup_status"] == "COMPLETE"
    assert result["policy_supervision_record_count"] == 1
    update = result["search_result_updates"][0]
    assert update["backed_up_root_visit_count"] == 5
    policy = update["backed_up_root_policy_target"][0]
    assert policy["visit_count"] == 4
    assert abs(policy["mean_value"] - 0.275) < 1e-12


def test_repeated_build_has_identical_receipt_identity():
    search, workplan, portfolio, terminal = _documents()
    kwargs = dict(
        search=search, search_sha256="d" * 64,
        workplan=workplan, workplan_sha256="b" * 64,
        portfolio=portfolio, portfolio_sha256="e" * 64,
        terminal=terminal, terminal_sha256="f" * 64,
    )
    first = build_native_terminal_backup_ledger(**kwargs)
    second = build_native_terminal_backup_ledger(**kwargs)
    assert first == second
    assert first["receipts"][0]["native_backup_receipt"]["backup_id"] == \
        second["receipts"][0]["native_backup_receipt"]["backup_id"]
PY

    cat >"$payload/docs/architecture/mcts_portfolio_native_terminal_backups.md" <<'MD'
# Exactly-once native terminal backup

Stage 10AU converts every completed Stage 105 terminal decision into one native
backup receipt. The receipt binds source search, source terminal request, full
node path, terminal label, decision fingerprint and scalar target value. The
source request identity is used as the deterministic simulation identity, so a
second conflicting commit to the same search is rejected.

The original content-addressed search artifact remains immutable. Tree mutation
is represented as an event-sourced ledger containing per-node visit increments
and value-sum increments. Root child visit and mean-value statistics are also
materialized into native-terminal-augmented policy targets. This is sufficient
to create audited policy supervision without pretending that the original
in-memory Python tree still exists.

This stage completes production MCTS path integration but does not yet create RL
replay records. Replay assembly remains a separate stage so state tensors,
post-backup policy targets and value targets can be hash-bound together.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/native_terminal_backup.py" \
        "$project/src/foldbindrl/mcts/native_terminal_backup.py" >>"$log_file" 2>&1 || return 1074
    install -m 0750 "$payload/scripts/data/commit_mcts_portfolio_terminal_backups.py" \
        "$project/scripts/data/commit_mcts_portfolio_terminal_backups.py" >>"$log_file" 2>&1 || return 1074
    install -m 0644 "$payload/tests/unit/mcts/test_native_terminal_backup.py" \
        "$project/tests/unit/mcts/test_native_terminal_backup.py" >>"$log_file" 2>&1 || return 1074
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_native_terminal_backups.md" \
        "$project/docs/architecture/mcts_portfolio_native_terminal_backups.md" >>"$log_file" 2>&1 || return 1074
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 160 "$log_file"
        printf 'STAGE_10AU_STATUS=FAIL\nRC=1075\nTEST_RC=%s\nREASON=NATIVE_TERMINAL_BACKUP_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1075
    fi
    printf '%s\n' \
        'STAGE_10AU_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'EXACTLY_ONCE_NATIVE_BACKUP_CONTRACT_READY=true' \
        'EVENT_SOURCED_FULL_PATH_TREE_UPDATE_READY=true' \
        'ROOT_POLICY_TARGET_UPDATE_READY=true' \
        'CONFLICTING_SECOND_LEDGER_REJECTED=true' \
        'SOURCE_SEARCH_ARTIFACT_IMMUTABLE=true' \
        'REAL_42_PATH_BACKUP_COMMIT_PENDING=true' \
        'RL_REPLAY_ASSEMBLY_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
