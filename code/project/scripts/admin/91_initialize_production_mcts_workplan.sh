#!/usr/bin/env bash
# FoldBindRL_next Stage 10AJ: production MCTS workplan and exactly-once path boundary.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/91_initialize_production_mcts_workplan.log"
    local payload="${log_root}/payload.91.$$"
    local import_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=911\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 911
    fi
    if [ ! -f "$project/src/foldbindrl/model/bootstrap_value_provider.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/terminal_truth_ledger.py" ] || \
       [ ! -f "$project/src/foldbindrl/seed/packing_bound.py" ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=912\nREASON=STAGE_10T_10AG_OR_10AI_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 912
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" "$python_bin" -c \
        'from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider; from foldbindrl.terminal.terminal_truth_ledger import native_backup_receipt' \
        >>"$log_file" 2>&1 || import_rc=$?
    if [ "$import_rc" -ne 0 ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=913\nREASON=PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$import_rc" "$log_file"
        return 913
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 914

    cat >"$payload/src/foldbindrl/mcts/production_workplan.py" <<'PY'
"""Immutable production-MCTS task planning without claiming search execution."""

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


PRODUCTION_MCTS_WORKPLAN_CONTRACT = "production-mcts-workplan-v1"
PRODUCTION_MCTS_TASK_CONTRACT = "production-mcts-search-task-v1"
BOOTSTRAP_AUDIT_CONTRACT = "bootstrap-value-provider-audit-v1"
TERMINAL_LEDGER_CONTRACT = "terminal-truth-value-label-ledger-v1"
PACKING_ROOT_CONTRACT = "packing-bound-mcts-seed-root-collection-v1"


class ProductionMCTSWorkplanError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class ProductionSearchConfig:
    simulations_per_root: int = 256
    maximum_branching: int = 16
    c_puct: float = 1.5
    inference_batch_size: int = 32
    maximum_pending_terminal_requests_per_root: int = 8
    physical_gpu_id: int = 3

    def validate(self) -> None:
        if min(
            self.simulations_per_root,
            self.maximum_branching,
            self.inference_batch_size,
            self.maximum_pending_terminal_requests_per_root,
        ) < 1:
            raise ProductionMCTSWorkplanError("production search counts must be positive")
        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0 or self.physical_gpu_id < 0:
            raise ProductionMCTSWorkplanError("production search scalar or GPU identity is invalid")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({"contract": "production-mcts-search-config-v1", **asdict(self)})


def build_production_mcts_workplan(
    *,
    provider_audit: Mapping[str, Any],
    provider_audit_sha256: str,
    terminal_ledger: Mapping[str, Any],
    terminal_ledger_sha256: str,
    packing_roots: Mapping[str, Any],
    packing_roots_sha256: str,
    config: ProductionSearchConfig,
) -> dict[str, Any]:
    config.validate()
    if provider_audit.get("contract") != BOOTSTRAP_AUDIT_CONTRACT \
            or provider_audit.get("bootstrap_puct_value_ready") is not True \
            or provider_audit.get("checkpoint_hash_verified") is not True \
            or provider_audit.get("model_state_fingerprint_verified") is not True \
            or provider_audit.get("fixed_opportunity_policy_verified") is not True:
        raise ProductionMCTSWorkplanError("bootstrap value provider audit is incomplete")
    if terminal_ledger.get("contract") != TERMINAL_LEDGER_CONTRACT \
            or terminal_ledger.get("terminal_truth_status") != "COMPLETE" \
            or terminal_ledger.get("native_backup_receipt_contract_status") != "READY":
        raise ProductionMCTSWorkplanError("terminal truth ledger is incomplete")
    if packing_roots.get("contract") != PACKING_ROOT_CONTRACT \
            or packing_roots.get("mcts_seed_root_upgrade_status") != "COMPLETE" \
            or packing_roots.get("packing_terminal_consistency_gate_ready") is not True:
        raise ProductionMCTSWorkplanError("packing-bound MCTS roots are incomplete")
    if any(len(value) != 64 for value in (
        provider_audit_sha256, terminal_ledger_sha256, packing_roots_sha256,
        str(provider_audit.get("checkpoint_sha256", "")),
    )):
        raise ProductionMCTSWorkplanError("workplan artifact identity is invalid")
    target_ids = {
        str(provider_audit.get("target_id")),
        str(terminal_ledger.get("target_id")),
        str(packing_roots.get("target_id")),
    }
    if len(target_ids) != 1:
        raise ProductionMCTSWorkplanError("workplan source targets differ")

    roots = packing_roots.get("roots")
    labels = terminal_ledger.get("labels")
    if not isinstance(roots, Sequence) or isinstance(roots, (str, bytes)) \
            or not isinstance(labels, Sequence) or isinstance(labels, (str, bytes)):
        raise ProductionMCTSWorkplanError("root or terminal-label inventory is invalid")
    if len(roots) != int(packing_roots.get("root_count", -1)) \
            or len(labels) != int(terminal_ledger.get("terminal_truth_record_count", -1)):
        raise ProductionMCTSWorkplanError("root or terminal-label count differs")
    label_by_root = {str(value["root_id"]): value for value in labels}
    if len(label_by_root) != len(labels):
        raise ProductionMCTSWorkplanError("terminal labels contain duplicate roots")
    root_ids = {str(value["root_id"]) for value in roots}
    if root_ids != set(label_by_root):
        raise ProductionMCTSWorkplanError("terminal truth and packing roots do not align")

    tasks = []
    for root in sorted(roots, key=lambda value: str(value["root_id"])):
        root_id = str(root["root_id"])
        state = root.get("initial_mcts_state")
        label = label_by_root[root_id]
        if not isinstance(state, Mapping) \
                or str(state.get("sequence")) != str(root.get("sequence")) \
                or str(state.get("context_id")) != str(root.get("context_id")) \
                or int(state.get("remaining_budget", -1)) < 1 \
                or not state.get("viable_packing_fingerprints"):
            raise ProductionMCTSWorkplanError("packing root has invalid dynamic initial state")
        if str(label.get("sequence")) != str(root.get("sequence")) \
                or str(label.get("context_id")) != str(root.get("context_id")) \
                or label.get("tree_path_backup_applied") is not False:
            raise ProductionMCTSWorkplanError("terminal label differs from initial root")
        identity = {
            "contract": "production-mcts-search-task-identity-v1",
            "target_id": next(iter(target_ids)),
            "root_id": root_id,
            "context_id": str(root["context_id"]),
            "checkpoint_sha256": str(provider_audit["checkpoint_sha256"]),
            "search_config_fingerprint": config.fingerprint,
        }
        task = {
            "contract": PRODUCTION_MCTS_TASK_CONTRACT,
            "task_id": _sha(identity),
            "root_id": root_id,
            "context_id": str(root["context_id"]),
            "scaffold_id": str(root["scaffold_id"]),
            "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_terminal_label_id": str(label["label_id"]),
            "known_root_terminal_decision_fingerprint": str(label["terminal_decision_fingerprint"]),
            "known_root_value_target": float(label["value_target"]),
            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",
            "leaf_value_source": "TRAINED_BOOTSTRAP_VALUE_OR_NATIVE_TERMINAL_TRUTH",
            "dynamic_packing_transition_required": True,
            "novel_terminal_structure_evaluation_required": True,
            "execution_status": "PENDING",
        }
        tasks.append(task)
    if len({value["task_id"] for value in tasks}) != len(tasks):
        raise ProductionMCTSWorkplanError("production search task identity collision")

    core = {
        "contract": PRODUCTION_MCTS_WORKPLAN_CONTRACT,
        "target_id": next(iter(target_ids)),
        "source_bootstrap_provider_audit_sha256": provider_audit_sha256,
        "source_terminal_truth_ledger_sha256": terminal_ledger_sha256,
        "source_packing_root_artifact_sha256": packing_roots_sha256,
        "checkpoint_sha256": str(provider_audit["checkpoint_sha256"]),
        "model_state_fingerprint": str(provider_audit["model_state_fingerprint"]),
        "search_config": asdict(config),
        "search_config_fingerprint": config.fingerprint,
        "task_count": len(tasks),
        "root_count": len(tasks),
        "context_count": len({value["context_id"] for value in tasks}),
        "scaffold_count": len({value["scaffold_id"] for value in tasks}),
        "planned_simulation_count": len(tasks) * config.simulations_per_root,
        "tasks": tasks,
        "leaf_evaluation_contract": {
            "neural_bootstrap_is_terminal_truth": False,
            "native_terminal_truth_requires_terminal_label": True,
            "novel_terminal_requires_structure_workplan": True,
        },
        "backup_commit_contract": {
            "identity": "SEARCH_ID_PLUS_SIMULATION_ID",
            "full_path_required": True,
            "duplicate_receipt_rejected": True,
            "neural_leaf_backup_is_not_native_terminal_backup": True,
        },
        "workplan_status": "READY",
        "execution_status": "PENDING",
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": _sha(core)}
PY

    cat >"$payload/scripts/data/build_production_mcts_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Bind audited value inference, packing roots and terminal truth into search tasks."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.production_workplan import (
    BOOTSTRAP_AUDIT_CONTRACT,
    PACKING_ROOT_CONTRACT,
    PRODUCTION_MCTS_WORKPLAN_CONTRACT,
    TERMINAL_LEDGER_CONTRACT,
    ProductionMCTSWorkplanError,
    ProductionSearchConfig,
    build_production_mcts_workplan,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "production_mcts_workplans"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ProductionMCTSWorkplanError("content-addressed MCTS workplan collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--provider-audit", required=True, type=Path)
    parser.add_argument("--terminal-truth-ledger", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--simulations-per-root", type=int, default=256)
    parser.add_argument("--maximum-branching", type=int, default=16)
    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument("--inference-batch-size", type=int, default=32)
    parser.add_argument("--maximum-pending-terminal-requests-per-root", type=int, default=8)
    parser.add_argument("--physical-gpu-id", type=int, default=3)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        audit_path, audit = load_content_addressed(args.provider_audit, BOOTSTRAP_AUDIT_CONTRACT)
        ledger_path, ledger = load_content_addressed(args.terminal_truth_ledger, TERMINAL_LEDGER_CONTRACT)
        roots_path, roots = load_content_addressed(args.packing_root_artifact, PACKING_ROOT_CONTRACT)
        checkpoint = args.project_root.resolve() / "checkpoints" / "value_warm_start" / f"{audit['checkpoint_sha256']}.pt"
        if not checkpoint.is_file() or sha256_file(checkpoint) != audit["checkpoint_sha256"]:
            raise ProductionMCTSWorkplanError("audited checkpoint is missing or changed")
        config = ProductionSearchConfig(
            simulations_per_root=args.simulations_per_root,
            maximum_branching=args.maximum_branching,
            c_puct=args.c_puct,
            inference_batch_size=args.inference_batch_size,
            maximum_pending_terminal_requests_per_root=args.maximum_pending_terminal_requests_per_root,
            physical_gpu_id=args.physical_gpu_id,
        )
        document = build_production_mcts_workplan(
            provider_audit=audit,
            provider_audit_sha256=audit_path.stem,
            terminal_ledger=ledger,
            terminal_ledger_sha256=ledger_path.stem,
            packing_roots=roots,
            packing_roots_sha256=roots_path.stem,
            config=config,
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "task_count": document["task_count"],
            "root_count": document["root_count"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "planned_simulation_count": document["planned_simulation_count"],
            "checkpoint_sha256": document["checkpoint_sha256"],
            "workplan_status": "READY",
            "execution_status": "PENDING",
            "dynamic_packing_transition_status": "REQUIRED_BY_EXECUTOR",
            "novel_terminal_structure_evaluation_status": "REQUIRED_BY_EXECUTOR",
            "native_terminal_tree_backup_count": 0,
            "policy_supervision_record_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ProductionMCTSWorkplanError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_production_workplan.py" <<'PY'
from foldbindrl.mcts.production_workplan import ProductionSearchConfig, build_production_mcts_workplan


def test_workplan_binds_root_truth_without_claiming_execution():
    root_id = "a" * 64
    context_id = "b" * 64
    audit = {
        "contract": "bootstrap-value-provider-audit-v1", "target_id": "T",
        "bootstrap_puct_value_ready": True, "checkpoint_hash_verified": True,
        "model_state_fingerprint_verified": True, "fixed_opportunity_policy_verified": True,
        "checkpoint_sha256": "c" * 64, "model_state_fingerprint": "d" * 64,
    }
    label = {
        "root_id": root_id, "label_id": "e" * 64,
        "terminal_decision_fingerprint": "f" * 64, "value_target": -1.0,
        "sequence": "AAA", "context_id": context_id, "tree_path_backup_applied": False,
    }
    ledger = {
        "contract": "terminal-truth-value-label-ledger-v1", "target_id": "T",
        "terminal_truth_status": "COMPLETE", "native_backup_receipt_contract_status": "READY",
        "terminal_truth_record_count": 1, "labels": [label],
    }
    root = {
        "root_id": root_id, "context_id": context_id, "scaffold_id": "HHH", "pose_id": "p",
        "sequence": "AAA", "initial_mcts_state": {
            "context_id": context_id, "sequence": "AAA", "mutation_history": [],
            "remaining_budget": 12, "viable_packing_fingerprints": ["1" * 64],
            "rotamer_assignments": [],
        },
    }
    roots = {
        "contract": "packing-bound-mcts-seed-root-collection-v1", "target_id": "T",
        "mcts_seed_root_upgrade_status": "COMPLETE", "packing_terminal_consistency_gate_ready": True,
        "root_count": 1, "roots": [root],
    }
    result = build_production_mcts_workplan(
        provider_audit=audit, provider_audit_sha256="2" * 64,
        terminal_ledger=ledger, terminal_ledger_sha256="3" * 64,
        packing_roots=roots, packing_roots_sha256="4" * 64,
        config=ProductionSearchConfig(simulations_per_root=8),
    )
    assert result["task_count"] == 1
    assert result["planned_simulation_count"] == 8
    assert result["native_terminal_tree_backup_count"] == 0
    assert result["production_mcts_eligible"] is False
PY

    cat >"$payload/docs/architecture/production_mcts_workplan.md" <<'MD'
# Production MCTS workplan boundary

Stage 10AJ creates immutable search tasks from four authoritative identities: an
audited bootstrap checkpoint, terminal truth labels, packing-bound roots and a
frozen search configuration. Each task retains dynamic viable packing state and
binds the known terminal label for its initial sequence.

A neural leaf value is a bootstrap estimate, never terminal truth. A mutated
budget-terminal sequence must enter the structure terminal pipeline before a native
terminal receipt can be committed. Exactly-once receipt identity is search ID plus
simulation ID and must bind the complete acyclic node path.

This CPU workplan creates no visits, backups, policy targets or replay records. The
next GPU executor must implement dynamic packing transitions, batched checkpoint
inference, PUCT selection and pending terminal request emission before production
MCTS can become eligible.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=915\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"
        return 915
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    chmod 750 "$project/scripts/data/build_production_mcts_workplan.py" >>"$log_file" 2>&1 || install_rc=1
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=916\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 916
    fi
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload" >>"$log_file" 2>&1
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AJ_STATUS=FAIL\nRC=917\nTEST_RC=%s\nREASON=PRODUCTION_MCTS_WORKPLAN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"
        return 917
    fi
    printf '%s\n' \
        'STAGE_10AJ_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'AUDITED_BOOTSTRAP_CHECKPOINT_BINDING_READY=true' \
        'PACKING_BOUND_SEARCH_TASK_READY=true' \
        'NATIVE_TERMINAL_LABEL_BINDING_READY=true' \
        'EXACTLY_ONCE_FULL_PATH_BACKUP_BOUNDARY_READY=true' \
        'REAL_PRODUCTION_MCTS_WORKPLAN_BUILD_PENDING=true' \
        'GPU3_PRODUCTION_MCTS_EXECUTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
