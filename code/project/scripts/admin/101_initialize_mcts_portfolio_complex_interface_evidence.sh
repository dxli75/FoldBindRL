#!/usr/bin/env bash
# FoldBindRL_next Stage 10AP: candidate-bound MCTS portfolio complex-interface evidence.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/101_initialize_mcts_portfolio_complex_interface_evidence.log"
    local payload="${log_root}/foldbindrl_stage10ap_payload.$$"
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AP_STATUS=FAIL\nRC=1011\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1011
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/boltz2_complex_interface.py" ] \
            || [ ! -f "$project/src/foldbindrl/workers/boltz2_cli_complex.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/portfolio_monomer_gate.py" ]; then
        printf 'STAGE_10AP_STATUS=FAIL\nRC=1012\nREASON=STAGE_82_80_OR_95_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1012
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AP_STATUS=FAIL\nRC=1013\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1013
    fi

    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 1013

    cat >"$payload/src/foldbindrl/mcts/portfolio_complex_interface.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py" <<'PY'
#!/usr/bin/env python3
"""Bind complete Boltz2 structures to current MCTS candidates and cache interface evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.boltz2_complex_interface import (
    ComplexInterfaceError, InterfaceGeometryConfig, evaluate_interface_geometry,
)
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.mcts.portfolio_complex_interface import (
    MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
    MCTSPortfolioComplexInterfaceError,
    candidate_task_bindings,
)
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_complex_interface_evidence"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioComplexInterfaceError("content-addressed portfolio interface collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _summary(values):
    return min(values), statistics.median(values), max(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--boltz-run-artifact", required=True, type=Path)
    parser.add_argument("--boltz-workplan", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        run_path, run = load_content_addressed(
            args.boltz_run_artifact, "boltz2-complex-batch-run-v1",
        )
        workplan_path, workplan = load_content_addressed(
            args.boltz_workplan, "boltz2-complex-execution-workplan-v1",
        )
        gate_path, gate = load_content_addressed(
            args.monomer_gate_artifact, MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
        )
        if run.get("boltz2_workplan_sha256") != workplan_path.stem \
                or workplan.get("mcts_portfolio_monomer_gate_sha256") != gate_path.stem:
            raise MCTSPortfolioComplexInterfaceError("run/workplan/monomer-gate provenance differs")
        total = int(run.get("total_workplan_task_count", -1))
        if run.get("execution_scope") != "FULL" \
                or run.get("complex_prediction_stage_status") != "COMPLETE" \
                or int(run.get("selected_task_count", -1)) != total \
                or int(run.get("verified_record_count", -1)) != total \
                or total != int(workplan.get("task_count", -1)):
            raise MCTSPortfolioComplexInterfaceError("Boltz2 portfolio batch is incomplete")
        if int(run.get("mcts_backup_count", -1)) != 0 \
                or int(run.get("rl_replay_record_count", -1)) != 0 \
                or int(workplan.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(gate.get("native_terminal_tree_backup_count", -1)) != 0:
            raise MCTSPortfolioComplexInterfaceError("portfolio artifacts already contain learning state")

        bindings = candidate_task_bindings(workplan, gate)
        if len(bindings) != args.expected_candidate_count \
                or len(bindings) != int(workplan.get("eligible_candidate_count", -1)):
            raise MCTSPortfolioComplexInterfaceError("candidate count differs from expected inventory")
        target = TargetRegistryLoader(
            ProjectPaths.from_project_root(args.project_root)
        ).load(manifest_path=args.target_manifest, patch_path=args.target_patch)
        if len({run.get("target_id"), workplan.get("target_id"), gate.get("target_id"), target.target_id}) != 1 \
                or workplan.get("receptor_sha256") != target.receptor.sha256:
            raise MCTSPortfolioComplexInterfaceError("target or receptor identity differs")

        store = Boltz2EvidenceStore(args.project_root)
        runtime_keys = tuple(sorted(str(value) for value in run.get("runtime_request_keys", [])))
        if len(runtime_keys) != total or len(set(runtime_keys)) != total:
            raise MCTSPortfolioComplexInterfaceError("runtime-request inventory is incomplete")
        record_by_base = {}
        for runtime_key in runtime_keys:
            record = store.load(runtime_key)
            if record is None or record.get("prediction_status") != "COMPLETE" \
                    or record.get("real_model_called") is not True:
                raise MCTSPortfolioComplexInterfaceError("verified Boltz evidence record is absent")
            base_key = str(record.get("base_request_cache_key", ""))
            if len(base_key) != 64 or base_key in record_by_base:
                raise MCTSPortfolioComplexInterfaceError("base-request evidence identity is invalid")
            record_by_base[base_key] = (runtime_key, record)
        task_by_id = {str(value["task_id"]): value for value in workplan["tasks"]}
        if set(record_by_base) != set(task_by_id):
            raise MCTSPortfolioComplexInterfaceError("Boltz evidence does not cover current workplan tasks")

        config = InterfaceGeometryConfig()
        patch_labels = tuple(value.label() for value in target.patch.residues)
        geometry_by_task = {}
        evidence_by_task = {}
        for task_id, task in sorted(task_by_id.items()):
            runtime_key, record = record_by_base[task_id]
            sequence = str(task["binder_resource"]["sequence"])
            if record.get("target_id") != target.target_id \
                    or record.get("receptor_sha256") != target.receptor.sha256 \
                    or record.get("binder_sequence") != sequence:
                raise MCTSPortfolioComplexInterfaceError("cached structure sequence or target differs")
            structure = store.structure_root / f"{runtime_key}.cif"
            if sha256_file(structure) != record.get("structure_sha256"):
                raise MCTSPortfolioComplexInterfaceError("cached Boltz structure hash differs")
            geometry_by_task[task_id] = evaluate_interface_geometry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            evidence_by_task[task_id] = (runtime_key, record)

        results = []
        for task, candidate in bindings:
            task_id = str(task["task_id"])
            runtime_key, record = evidence_by_task[task_id]
            results.append({
                "candidate_id": candidate["candidate_id"],
                "root_id": candidate["root_id"],
                "task_id": candidate["task_id"],
                "context_id": candidate["context_id"],
                "scaffold_static_id": candidate["scaffold_static_id"],
                "scaffold_id": candidate["scaffold_id"],
                "pose_id": candidate["pose_id"],
                "sequence": candidate["sequence"],
                "mutation_history": candidate["mutation_history"],
                "search_path_node_ids": candidate["search_path_node_ids"],
                "path_fingerprint": candidate["path_fingerprint"],
                "terminal_compatible_packing_fingerprints": candidate[
                    "terminal_compatible_packing_fingerprints"
                ],
                "runtime_request_key": runtime_key,
                "base_request_cache_key": record["base_request_cache_key"],
                "historical_cached_root_ids": sorted(str(value) for value in record.get("root_ids", [])),
                "structure_sha256": record["structure_sha256"],
                "confidence_sha256": record["confidence_sha256"],
                "confidence_summary": record["confidence_summary"],
                "geometry": geometry_by_task[task_id],
                "native_terminal_backup_status": "PENDING_COMPLEX_VALIDITY_GATE",
                "native_terminal_tree_backup_count": 0,
                "rl_replay_record_count": 0,
            })

        contacts = [int(value["geometry"]["contact_residue_pair_count"]) for value in results]
        coverage = [float(value["geometry"]["target_patch_coverage"]) for value in results]
        clashes = [int(value["geometry"]["severe_inter_chain_clash_atom_pair_count"]) for value in results]
        confidence = [float(value["confidence_summary"]["confidence_score"]) for value in results]
        contact_min, contact_median, contact_max = _summary(contacts)
        coverage_min, coverage_median, coverage_max = _summary(coverage)
        confidence_min, confidence_median, confidence_max = _summary(confidence)
        document = {
            "contract": MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
            "target_id": target.target_id,
            "source_boltz_run_sha256": run_path.stem,
            "source_boltz_workplan_sha256": workplan_path.stem,
            "source_monomer_gate_sha256": gate_path.stem,
            "source_portfolio_sha256": workplan["source_portfolio_sha256"],
            "runtime_policy_fingerprint": run["runtime_policy_fingerprint"],
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "receptor_sha256": target.receptor.sha256,
            "geometry_config_fingerprint": config.fingerprint,
            "prediction_task_count": total,
            "candidate_count": len(results),
            "results": results,
            "contact_residue_pair_count_minimum": contact_min,
            "contact_residue_pair_count_median": contact_median,
            "contact_residue_pair_count_maximum": contact_max,
            "target_patch_coverage_minimum": coverage_min,
            "target_patch_coverage_median": coverage_median,
            "target_patch_coverage_maximum": coverage_max,
            "confidence_score_minimum": confidence_min,
            "confidence_score_median": confidence_median,
            "confidence_score_maximum": confidence_max,
            "candidate_with_severe_inter_chain_clash_count": sum(value > 0 for value in clashes),
            "complex_interface_geometry_status": "COMPLETE",
            "candidate_provenance_status": "CURRENT_MCTS_WORKPLAN_BOUND",
            "metric_semantics": "OBSERVED_GEOMETRY_AND_NATIVE_CONFIDENCE_NOT_AFFINITY",
            "complex_validity_gate_status": "PENDING",
            "terminal_reward_status": "PENDING",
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
            "prediction_task_count": total, "candidate_count": len(results),
            "contact_residue_pair_count_minimum": contact_min,
            "contact_residue_pair_count_median": contact_median,
            "contact_residue_pair_count_maximum": contact_max,
            "target_patch_coverage_minimum": coverage_min,
            "target_patch_coverage_median": coverage_median,
            "target_patch_coverage_maximum": coverage_max,
            "confidence_score_minimum": confidence_min,
            "confidence_score_median": confidence_median,
            "confidence_score_maximum": confidence_max,
            "candidate_with_severe_inter_chain_clash_count": document[
                "candidate_with_severe_inter_chain_clash_count"
            ],
            "complex_interface_geometry_status": "COMPLETE",
            "candidate_provenance_status": "CURRENT_MCTS_WORKPLAN_BOUND",
            "complex_validity_gate_status": "PENDING",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ComplexInterfaceError, MCTSPortfolioComplexInterfaceError, KeyError,
            OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_complex_interface.py" <<'PY'
import pytest

from foldbindrl.mcts.portfolio_complex_interface import candidate_task_bindings


def _records():
    candidate = {
        "candidate_id": "a" * 64, "root_id": "b" * 64, "sequence": "ACDE",
    }
    gate = {
        "contract": "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
        "boltz_eligible_candidates": [candidate],
    }
    workplan = {
        "contract": "boltz2-complex-execution-workplan-v1",
        "bridge_contract": "mcts-portfolio-boltz2-workplan-bridge-v1",
        "tasks": [{
            "candidate_ids": ["a" * 64], "root_ids": ["b" * 64],
            "binder_resource": {"sequence": "ACDE"},
        }],
    }
    return workplan, gate, candidate


def test_candidate_binding_uses_current_workplan_provenance():
    workplan, gate, candidate = _records()
    bindings = candidate_task_bindings(workplan, gate)
    assert len(bindings) == 1
    assert bindings[0][1] is candidate


def test_candidate_binding_rejects_root_drift():
    workplan, gate, _ = _records()
    workplan["tasks"][0]["root_ids"] = ["c" * 64]
    with pytest.raises(ValueError, match="sequence or root binding differs"):
        candidate_task_bindings(workplan, gate)


def test_candidate_binding_rejects_incomplete_coverage():
    workplan, gate, _ = _records()
    workplan["tasks"] = []
    with pytest.raises(ValueError, match="do not cover"):
        candidate_task_bindings(workplan, gate)
PY

    cat >"$payload/docs/architecture/mcts_portfolio_complex_interface_evidence.md" <<'MD'
# MCTS portfolio complex-interface evidence

This stage binds a completed Boltz2 batch to the current MCTS terminal-candidate
portfolio. Boltz structures are sequence-keyed and may legitimately come from a
content-addressed cache created by an earlier workplan. Cached historical root
identifiers are therefore evidence provenance, not current search authority.

Current candidate, root, context, scaffold, pose and search-path identities are
loaded from the Stage 97 MCTS portfolio Boltz2 workplan and its monomer gate.
Each structure is hash-verified, its receptor/binder identity is checked, and
the target-patch interface geometry is evaluated once per prediction task. The
geometry is then bound to every explicitly listed current candidate sharing that
sequence. This prevents stale cached root identifiers from being backed up into
the active MCTS tree.

The artifact records observed contacts, target-patch coverage, severe inter-chain
clashes and native Boltz confidence. These are structural evidence, not affinity
measurements and not yet a terminal reward. No MCTS backup or RL replay is written
by this stage.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_complex_interface.py" \
        "$project/src/foldbindrl/mcts/portfolio_complex_interface.py" >>"$log_file" 2>&1 || return 1014
    install -m 0750 "$payload/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py" \
        "$project/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py" >>"$log_file" 2>&1 || return 1014
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_complex_interface.py" \
        "$project/tests/unit/mcts/test_portfolio_complex_interface.py" >>"$log_file" 2>&1 || return 1014
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_complex_interface_evidence.md" \
        "$project/docs/architecture/mcts_portfolio_complex_interface_evidence.md" >>"$log_file" 2>&1 || return 1014

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AP_STATUS=FAIL\nRC=1015\nTEST_RC=%s\nREASON=PORTFOLIO_INTERFACE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1015
    fi

    printf '%s\n' \
        'STAGE_10AP_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'CURRENT_MCTS_CANDIDATE_PROVENANCE_READY=true' \
        'CACHED_STRUCTURE_ROOT_ID_IS_NONAUTHORITATIVE=true' \
        'HASH_BOUND_COMPLEX_INTERFACE_GEOMETRY_READY=true' \
        'TARGET_PATCH_COVERAGE_AUDIT_READY=true' \
        'REAL_INTERFACE_EVIDENCE_BUILD_PENDING=true' \
        'COMPLEX_VALIDITY_GATE_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
