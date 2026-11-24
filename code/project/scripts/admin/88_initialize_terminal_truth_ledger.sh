#!/usr/bin/env bash
# FoldBindRL_next Stage 10AG: immutable terminal truth ledger and backup receipt contract.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/88_initialize_terminal_truth_ledger.log"
    local payload="${log_root}/foldbindrl_stage10ag_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AG_STATUS=FAIL\nRC=881\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 881
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AG_STATUS=FAIL\nRC=882\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 882
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/production_terminal_evaluator.py" ]; then
        printf 'STAGE_10AG_STATUS=FAIL\nRC=883\nREASON=STAGE_10AF_TERMINAL_EVALUATOR_MISSING\nLOG=%s\n' "$log_file"; return 883
    fi
    mkdir -p "$project/src/foldbindrl/terminal" "$project/scripts/data" \
        "$project/tests/unit/terminal" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 884
    if [ -e "$payload" ]; then
        printf 'STAGE_10AG_STATUS=FAIL\nRC=884\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"; return 884
    fi
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 884

    cat >"$payload/src/foldbindrl/terminal/terminal_truth_ledger.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_terminal_truth_ledger.py" <<'PY'
#!/usr/bin/env python3
"""Cache immutable value labels from completed production terminal evaluations."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.terminal.terminal_truth_ledger import (
    TerminalTruthLedgerError, build_terminal_truth_ledger,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "terminal_truth_ledgers"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise TerminalTruthLedgerError("content-addressed terminal-truth collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-evaluation-artifact", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = load_content_addressed(
            args.terminal_evaluation_artifact,
            "production-structure-terminal-evaluation-collection-v1",
        )
        document = build_terminal_truth_ledger(source, source_sha256=source_path.stem)
        if args.expected_record_count > 0 \
                and document["terminal_truth_record_count"] != args.expected_record_count:
            raise TerminalTruthLedgerError("terminal truth count differs from expectation")
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "terminal_truth_record_count": document["terminal_truth_record_count"],
            "negative_hard_gate_label_count": document["negative_hard_gate_label_count"],
            "continuous_interface_label_count": document["continuous_interface_label_count"],
            "value_supervision_record_count": document["value_supervision_record_count"],
            "policy_supervision_record_count": 0,
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "terminal_truth_status": "COMPLETE",
            "native_backup_receipt_contract_status": "READY",
            "production_mcts_runner_status": document["production_mcts_runner_status"],
            "training_readiness": document["training_readiness"],
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (TerminalTruthLedgerError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_terminal_truth_ledger.py" <<'PY'
from foldbindrl.terminal.terminal_truth_ledger import (
    native_backup_receipt, terminal_truth_label,
)


def test_terminal_truth_is_value_only_and_receipt_identity_is_idempotent():
    decision = {
        "root_id": "a" * 64, "terminal_key": "b" * 64,
        "decision_fingerprint": "c" * 64, "sequence": "AAAA",
        "context_id": "d" * 64, "scaffold_id": "HHH", "pose_id": "e" * 64,
        "terminal_status": "PASS_REWARD_READY", "failure_stage": None,
        "terminal_reward": 0.75, "backup_value": 0.5,
        "backup_ready": True, "backup_applied": False,
        "mcts_backup_count": 0, "rl_replay_record_count": 0,
    }
    label = terminal_truth_label(decision, source_terminal_evaluation_sha256="f" * 64)
    assert label["value_supervision_eligible"] is True
    assert label["policy_supervision_eligible"] is False
    first = native_backup_receipt(
        search_id="1" * 64, simulation_id="sim-0",
        path_node_ids=["2" * 64, "3" * 64],
        terminal_label_id=label["label_id"],
        terminal_decision_fingerprint=decision["decision_fingerprint"],
        target_value=label["value_target"],
    )
    second = native_backup_receipt(
        search_id="1" * 64, simulation_id="sim-0",
        path_node_ids=["2" * 64, "3" * 64],
        terminal_label_id=label["label_id"],
        terminal_decision_fingerprint=decision["decision_fingerprint"],
        target_value=label["value_target"],
    )
    assert first == second
    assert first["expected_visit_increment_per_path_node"] == 1
PY

    cat >"$payload/docs/architecture/terminal_truth_and_native_backup_receipts.md" <<'MD'
# Terminal truth ledger and native backup receipts

Stage 10AG stores immutable scalar value labels for every completed terminal
decision. These labels can supervise a value-head warm start, but are not RL
replay because no MCTS visit-count policy target exists yet.

A native backup receipt identity is also defined from search ID and simulation
ID, and binds the full node path, terminal label and target value. This makes a
future production runner capable of rejecting duplicate simulation backup.
No current label is falsely counted as a tree-path backup: production search
path integration remains pending.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/terminal_truth_ledger.py" \
        "$project/src/foldbindrl/terminal/terminal_truth_ledger.py" >>"$log_file" 2>&1 || return 885
    install -m 0750 "$payload/scripts/data/cache_terminal_truth_ledger.py" \
        "$project/scripts/data/cache_terminal_truth_ledger.py" >>"$log_file" 2>&1 || return 885
    install -m 0644 "$payload/tests/unit/terminal/test_terminal_truth_ledger.py" \
        "$project/tests/unit/terminal/test_terminal_truth_ledger.py" >>"$log_file" 2>&1 || return 885
    install -m 0644 "$payload/docs/architecture/terminal_truth_and_native_backup_receipts.md" \
        "$project/docs/architecture/terminal_truth_and_native_backup_receipts.md" >>"$log_file" 2>&1 || return 885
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AG_STATUS=FAIL\nRC=886\nTEST_RC=%s\nREASON=TERMINAL_TRUTH_LEDGER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 886
    fi
    printf '%s\n' \
        'STAGE_10AG_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'IMMUTABLE_TERMINAL_TRUTH_LABEL_READY=true' \
        'VALUE_WARM_START_LABEL_READY=true' 'POLICY_TARGET_PRESENT=false' \
        'NATIVE_BACKUP_RECEIPT_CONTRACT_READY=true' \
        'DUPLICATE_SIMULATION_BACKUP_IDENTITY_PREVENTION_READY=true' \
        'REAL_TREE_PATH_BACKUP_PENDING=true' 'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' 'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
exit $?
