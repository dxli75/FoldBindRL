#!/usr/bin/env bash
# FoldBindRL_next Stage 10AT: complete terminal values for the MCTS candidate portfolio.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/105_initialize_mcts_portfolio_terminal_evaluations.log"
    local payload="${log_root}/foldbindrl_stage10at_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AT_STATUS=FAIL\nRC=1051\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1051
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/production_terminal_evaluator.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/portfolio_anchor_realization.py" ]; then
        printf 'STAGE_10AT_STATUS=FAIL\nRC=1052\nREASON=STAGE_87_OR_104_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1052
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AT_STATUS=FAIL\nRC=1053\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1053
    fi
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 1053

    cat >"$payload/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" <<'PY'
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
        "backup_value": backup_value, "backup_ready": True, "backup_applied": False,
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
    }
    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    return {
        **core, "decision_fingerprint": fingerprint,
        "pending_backup_payload": {
            "candidate_id": candidate_id, "root_id": candidate["root_id"],
            "task_id": candidate["task_id"], "terminal_node_id": path[-1],
            "search_path_node_ids": path, "path_fingerprint": candidate["path_fingerprint"],
            "target_value": backup_value,
            "source_terminal_decision_fingerprint": fingerprint,
        },
    }
PY

    cat >"$payload/scripts/data/cache_mcts_portfolio_terminal_evaluations.py" <<'PY'
#!/usr/bin/env python3
"""Map all MCTS portfolio candidates to frozen terminal values without tree mutation."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from dataclasses import asdict
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.portfolio_anchor_realization import MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT
from foldbindrl.mcts.portfolio_complex_interface import MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.portfolio_terminal_evaluator import (
    MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
    MCTSPortfolioTerminalEvaluationError,
    evaluate_portfolio_candidate,
)
from foldbindrl.terminal.production_terminal_evaluator import ProductionTerminalMetricConfig


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_terminal_evaluations"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioTerminalEvaluationError("content-addressed terminal evaluation collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _by_candidate(rows, label):
    result = {str(value.get("candidate_id", "")): value for value in rows}
    if "" in result or len(result) != len(rows):
        raise MCTSPortfolioTerminalEvaluationError(f"{label} candidate identity is duplicated")
    return result


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--portfolio-artifact", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--anchor-realization-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio_artifact, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        monomer_path, monomer = load_content_addressed(
            args.monomer_gate_artifact, MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
        )
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact, MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
        )
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact, MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
        )
        anchor_path, anchor = load_content_addressed(
            args.anchor_realization_artifact, MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,
        )
        if monomer.get("source_portfolio_sha256") != portfolio_path.stem \
                or interface.get("source_monomer_gate_sha256") != monomer_path.stem \
                or gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or chemistry.get("source_validity_gate_sha256") != gate_path.stem \
                or anchor.get("source_chemistry_artifact_sha256") != chemistry_path.stem \
                or anchor.get("source_validity_gate_sha256") != gate_path.stem:
            raise MCTSPortfolioTerminalEvaluationError("portfolio terminal provenance differs")
        sources = (portfolio, monomer, interface, gate, chemistry, anchor)
        if len({value.get("target_id") for value in sources}) != 1:
            raise MCTSPortfolioTerminalEvaluationError("portfolio terminal targets differ")
        for source in sources:
            backup = source.get("native_terminal_tree_backup_count", 0)
            if int(backup) != 0 or int(source.get("rl_replay_record_count", -1)) != 0:
                raise MCTSPortfolioTerminalEvaluationError("terminal source contains learning state")

        candidates = portfolio.get("candidates")
        if not isinstance(candidates, list) \
                or len(candidates) != int(portfolio.get("selected_candidate_count", -1)) \
                or len(candidates) != args.expected_candidate_count:
            raise MCTSPortfolioTerminalEvaluationError("portfolio candidate inventory differs")
        candidate_by_id = _by_candidate(candidates, "portfolio")
        monomer_by_id = _by_candidate(monomer["results"], "monomer")
        interface_by_id = _by_candidate(interface["results"], "interface")
        validity_by_id = _by_candidate(gate["decisions"], "validity")
        chemistry_by_id = _by_candidate(chemistry["results"], "chemistry")
        anchor_by_id = _by_candidate(anchor["results"], "anchor")
        if set(candidate_by_id) != set(monomer_by_id):
            raise MCTSPortfolioTerminalEvaluationError("portfolio/monomer candidates differ")
        monomer_pass = {
            value for value, row in monomer_by_id.items() if row["gate_status"] == "PASS"
        }
        validity_pass = {
            value for value, row in validity_by_id.items() if row["validity_status"] == "PASS"
        }
        if set(interface_by_id) != monomer_pass or set(validity_by_id) != monomer_pass \
                or set(chemistry_by_id) != validity_pass or set(anchor_by_id) != validity_pass:
            raise MCTSPortfolioTerminalEvaluationError("terminal stage candidate coverage differs")

        config = ProductionTerminalMetricConfig()
        config.validate()
        decisions = []
        for candidate_id in sorted(candidate_by_id):
            monomer_row = monomer_by_id[candidate_id]
            interface_row = interface_by_id.get(candidate_id)
            validity_row = validity_by_id.get(candidate_id)
            decisions.append(evaluate_portfolio_candidate(
                candidate=candidate_by_id[candidate_id], monomer=monomer_row,
                interface=interface_row, validity=validity_row,
                chemistry=chemistry_by_id.get(candidate_id), anchor=anchor_by_id.get(candidate_id),
                config=config,
            ))
        if len({value["decision_fingerprint"] for value in decisions}) != len(decisions):
            raise MCTSPortfolioTerminalEvaluationError("terminal decision identity is duplicated")
        status_counts = Counter(value["terminal_status"] for value in decisions)
        rewarded = [value for value in decisions if value["terminal_status"] == "PASS_REWARD_READY"]
        rewards = [float(value["terminal_reward"]) for value in rewarded]
        if not rewarded or len(decisions) != len(candidates):
            raise MCTSPortfolioTerminalEvaluationError("terminal evaluation is incomplete")
        document = {
            "contract": MCTS_PORTFOLIO_TERMINAL_EVALUATION_CONTRACT,
            "target_id": portfolio["target_id"],
            "source_search_run_sha256": portfolio["source_search_run_sha256"],
            "source_portfolio_sha256": portfolio_path.stem,
            "source_monomer_gate_sha256": monomer_path.stem,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_anchor_realization_sha256": anchor_path.stem,
            "metric_config": asdict(config), "metric_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "terminal_status_counts": dict(sorted(status_counts.items())),
            "rewarded_candidate_count": len(rewarded),
            "backup_ready_count": sum(bool(value["backup_ready"]) for value in decisions),
            "terminal_reward_minimum": min(rewards),
            "terminal_reward_median": statistics.median(rewards),
            "terminal_reward_maximum": max(rewards),
            "decisions": decisions,
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "reward_semantics": "HARD_GATES_THEN_NON_COMPENSATORY_INTERFACE_REWARD",
            "score_is_affinity": False,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "terminal_status_counts": document["terminal_status_counts"],
            "rewarded_candidate_count": document["rewarded_candidate_count"],
            "backup_ready_count": document["backup_ready_count"],
            "terminal_reward_minimum": document["terminal_reward_minimum"],
            "terminal_reward_median": document["terminal_reward_median"],
            "terminal_reward_maximum": document["terminal_reward_maximum"],
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSPortfolioTerminalEvaluationError, KeyError, OSError, TypeError,
            ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_portfolio_terminal_evaluator.py" <<'PY'
from foldbindrl.terminal.portfolio_terminal_evaluator import evaluate_portfolio_candidate


def _candidate():
    return {
        "candidate_id": "a" * 64, "root_id": "b" * 64, "task_id": "c" * 64,
        "context_id": "d" * 64, "scaffold_id": "s", "pose_id": "e" * 64,
        "sequence": "ACDE", "mutation_history": [],
        "terminal_compatible_packing_fingerprints": ["f" * 64],
        "search_path_node_ids": ["1" * 64, "2" * 64], "path_fingerprint": "3" * 64,
    }


def test_monomer_failure_is_negative_terminal_value():
    candidate = _candidate()
    monomer = {**candidate, "gate_status": "FAIL", "failure_reasons": ["MONOMER"]}
    result = evaluate_portfolio_candidate(candidate=candidate, monomer=monomer)
    assert result["terminal_status"] == "FAIL_MONOMER_GATE"
    assert result["backup_value"] == -1.0
    assert result["pending_backup_payload"]["search_path_node_ids"] == candidate[
        "search_path_node_ids"
    ]


def test_complex_failure_is_negative_terminal_value():
    candidate = _candidate()
    monomer = {**candidate, "gate_status": "PASS", "failure_reasons": []}
    interface = {**candidate, "runtime_request_key": "4" * 64}
    validity = {
        **candidate, "runtime_request_key": "4" * 64,
        "validity_status": "FAIL", "failure_reasons": ["CLASH"],
    }
    result = evaluate_portfolio_candidate(
        candidate=candidate, monomer=monomer, interface=interface, validity=validity,
    )
    assert result["terminal_status"] == "FAIL_COMPLEX_VALIDITY_GATE"
    assert result["backup_value"] == -1.0
PY

    cat >"$payload/docs/architecture/mcts_portfolio_terminal_evaluations.md" <<'MD'
# MCTS portfolio terminal evaluations

This stage resolves all selected MCTS candidates under one immutable terminal
mapping. Monomer-gate and complex-validity failures receive backup value -1.
Only candidates passing both hard gates receive the frozen interface-first
continuous reward from Stage 87. Monomer metrics gate structural viability but
do not contribute a compensatory reward term.

Every pending backup payload binds candidate, root, task, terminal node, complete
search path, path fingerprint, target value and terminal-decision fingerprint.
This stage is observe-only with respect to the search tree: it does not increment
node statistics, claim a native backup receipt or emit RL replay. Those mutations
require the subsequent exactly-once ledger commit.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" \
        "$project/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" >>"$log_file" 2>&1 || return 1054
    install -m 0750 "$payload/scripts/data/cache_mcts_portfolio_terminal_evaluations.py" \
        "$project/scripts/data/cache_mcts_portfolio_terminal_evaluations.py" >>"$log_file" 2>&1 || return 1054
    install -m 0644 "$payload/tests/unit/terminal/test_portfolio_terminal_evaluator.py" \
        "$project/tests/unit/terminal/test_portfolio_terminal_evaluator.py" >>"$log_file" 2>&1 || return 1054
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_terminal_evaluations.md" \
        "$project/docs/architecture/mcts_portfolio_terminal_evaluations.md" >>"$log_file" 2>&1 || return 1054
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AT_STATUS=FAIL\nRC=1055\nTEST_RC=%s\nREASON=PORTFOLIO_TERMINAL_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1055
    fi
    printf '%s\n' \
        'STAGE_10AT_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'COMPLETE_42_CANDIDATE_TERMINAL_MAPPING_READY=true' \
        'MONOMER_AND_COMPLEX_FAILURE_NEGATIVE_VALUE_READY=true' \
        'FROZEN_INTERFACE_FIRST_REWARD_READY=true' \
        'FULL_SEARCH_PATH_BACKUP_PAYLOAD_READY=true' \
        'TREE_MUTATION_NOT_PERFORMED=true' \
        'REAL_TERMINAL_EVALUATION_BUILD_PENDING=true' \
        'EXACTLY_ONCE_BACKUP_LEDGER_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
