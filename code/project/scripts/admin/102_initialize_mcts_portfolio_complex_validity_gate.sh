#!/usr/bin/env bash
# FoldBindRL_next Stage 10AQ: frozen candidate-level complex-validity gate for MCTS portfolio evidence.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/102_initialize_mcts_portfolio_complex_validity_gate.log"
    local payload="${log_root}/foldbindrl_stage10aq_payload.$$"
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AQ_STATUS=FAIL\nRC=1021\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1021
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/complex_validity_gate.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/portfolio_complex_interface.py" ]; then
        printf 'STAGE_10AQ_STATUS=FAIL\nRC=1022\nREASON=STAGE_83_OR_101_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1022
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AQ_STATUS=FAIL\nRC=1023\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1023
    fi

    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 1023

    cat >"$payload/src/foldbindrl/mcts/portfolio_complex_validity.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_mcts_portfolio_complex_validity_gate.py" <<'PY'
#!/usr/bin/env python3
"""Apply frozen non-compensatory complex validity to MCTS portfolio candidates."""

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
from foldbindrl.evaluators.complex_validity_gate import ComplexValidityGateConfig
from foldbindrl.mcts.portfolio_complex_interface import (
    MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
)
from foldbindrl.mcts.portfolio_complex_validity import (
    MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
    MCTSPortfolioComplexValidityError,
    evaluate_candidate_complex_validity,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_complex_validity_gates"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioComplexValidityError("content-addressed portfolio validity collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        source_path, source = load_content_addressed(
            args.interface_evidence_artifact,
            MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
        )
        records = source.get("results")
        if not isinstance(records, list) \
                or len(records) != int(source.get("candidate_count", -1)) \
                or source.get("complex_interface_geometry_status") != "COMPLETE" \
                or source.get("candidate_provenance_status") != "CURRENT_MCTS_WORKPLAN_BOUND":
            raise MCTSPortfolioComplexValidityError("portfolio interface evidence is incomplete")
        if len(records) != args.expected_candidate_count:
            raise MCTSPortfolioComplexValidityError("portfolio candidate count differs")
        if int(source.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(source.get("rl_replay_record_count", -1)) != 0:
            raise MCTSPortfolioComplexValidityError("interface evidence contains learning state")

        config = ComplexValidityGateConfig()
        config.validate()
        decisions = [
            evaluate_candidate_complex_validity(value, config=config) for value in records
        ]
        candidate_ids = [str(value["candidate_id"]) for value in decisions]
        fingerprints = [str(value["decision_fingerprint"]) for value in decisions]
        if len(set(candidate_ids)) != len(decisions) \
                or len(set(fingerprints)) != len(decisions):
            raise MCTSPortfolioComplexValidityError("candidate validity identity is duplicated")
        failures = Counter(
            reason for value in decisions for reason in value["failure_reasons"]
        )
        passing = [value for value in decisions if value["validity_status"] == "PASS"]
        interface_confidences = [float(value["interface_confidence"]) for value in decisions]
        document = {
            "contract": MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
            "target_id": source["target_id"],
            "source_interface_evidence_sha256": source_path.stem,
            "source_boltz_run_sha256": source["source_boltz_run_sha256"],
            "source_boltz_workplan_sha256": source["source_boltz_workplan_sha256"],
            "source_monomer_gate_sha256": source["source_monomer_gate_sha256"],
            "source_portfolio_sha256": source["source_portfolio_sha256"],
            "target_registry_fingerprint": source["target_registry_fingerprint"],
            "target_patch_fingerprint": source["target_patch_fingerprint"],
            "gate_config": asdict(config),
            "gate_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "validity_pass_count": len(passing),
            "validity_fail_count": len(decisions) - len(passing),
            "failure_reason_counts": dict(sorted(failures.items())),
            "interface_confidence_minimum": min(interface_confidences),
            "interface_confidence_median": statistics.median(interface_confidences),
            "interface_confidence_maximum": max(interface_confidences),
            "eligible_candidate_ids": sorted(value["candidate_id"] for value in passing),
            "decisions": decisions,
            "threshold_policy": "FROZEN_INSTALLED_STRUCTURE_REWARD_VALIDITY_THRESHOLDS",
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_recalibrated_on_current_portfolio": False,
            "gate_semantics": "NON_COMPENSATORY_CANDIDATE_COMPLEX_VALIDITY_NOT_AFFINITY",
            "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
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
            "candidate_count": document["candidate_count"],
            "validity_pass_count": document["validity_pass_count"],
            "validity_fail_count": document["validity_fail_count"],
            "failure_reason_counts": document["failure_reason_counts"],
            "interface_confidence_minimum": document["interface_confidence_minimum"],
            "interface_confidence_median": document["interface_confidence_median"],
            "interface_confidence_maximum": document["interface_confidence_maximum"],
            "thresholds_frozen_for_validity_gate": True,
            "thresholds_recalibrated_on_current_portfolio": False,
            "interface_chemistry_status": "PENDING_FOR_VALID_CANDIDATES",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSPortfolioComplexValidityError, KeyError, OSError, TypeError,
            ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_complex_validity.py" <<'PY'
from foldbindrl.mcts.portfolio_complex_validity import evaluate_candidate_complex_validity


def _evidence(candidate="a", root="b"):
    return {
        "candidate_id": candidate * 64, "root_id": root * 64,
        "task_id": "c" * 64, "context_id": "d" * 64,
        "scaffold_static_id": "e" * 64, "scaffold_id": "scaffold",
        "pose_id": "f" * 64, "sequence": "ACDE",
        "search_path_node_ids": ["1" * 64], "path_fingerprint": "2" * 64,
        "terminal_compatible_packing_fingerprints": ["3" * 64],
        "runtime_request_key": "4" * 64,
        "confidence_summary": {
            "confidence_score": 0.8, "iptm": 0.7, "protein_iptm": 0.75,
        },
        "geometry": {
            "contact_residue_pair_count": 20,
            "severe_inter_chain_clash_atom_pair_count": 0,
            "contacted_target_patch_residue_count": 2,
            "target_patch_coverage": 2 / 18,
        },
    }


def test_candidate_validity_preserves_search_identity():
    result = evaluate_candidate_complex_validity(_evidence())
    assert result["validity_status"] == "PASS"
    assert result["candidate_id"] == "a" * 64
    assert result["native_terminal_backup_status"] == "PENDING_INTERFACE_CHEMISTRY"


def test_shared_structure_keeps_distinct_candidate_decisions():
    left = evaluate_candidate_complex_validity(_evidence(candidate="a", root="b"))
    right = evaluate_candidate_complex_validity(_evidence(candidate="5", root="6"))
    assert left["runtime_request_key"] == right["runtime_request_key"]
    assert left["decision_fingerprint"] != right["decision_fingerprint"]


def test_hard_gate_failure_remains_non_compensatory():
    evidence = _evidence()
    evidence["geometry"]["severe_inter_chain_clash_atom_pair_count"] = 1
    result = evaluate_candidate_complex_validity(evidence)
    assert result["validity_status"] == "FAIL"
    assert result["native_terminal_backup_status"] == "PENDING_HARD_GATE_BACKUP"
PY

    cat >"$payload/docs/architecture/mcts_portfolio_complex_validity_gate.md" <<'MD'
# MCTS portfolio candidate-level complex-validity gate

This stage applies the already installed production validity thresholds to the
current MCTS terminal-candidate portfolio. Thresholds are inherited from the
immutable StructureRewardConfig and are not recalibrated on the current batch.

The gate is non-compensatory: low prediction/interface confidence, insufficient
interface contacts, a severe inter-chain clash or no requested target-patch
contact each independently fails a candidate. These are physical-validity rules,
not affinity estimates and not soft reward terms.

Decision identity includes candidate, root, context and search-path identity in
addition to the Boltz runtime request. Therefore candidates sharing a sequence
and cached complex structure remain separate MCTS terminal decisions. This stage
does not yet evaluate interface chemistry, write a native tree backup or emit RL
replay.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_complex_validity.py" \
        "$project/src/foldbindrl/mcts/portfolio_complex_validity.py" >>"$log_file" 2>&1 || return 1024
    install -m 0750 "$payload/scripts/data/cache_mcts_portfolio_complex_validity_gate.py" \
        "$project/scripts/data/cache_mcts_portfolio_complex_validity_gate.py" >>"$log_file" 2>&1 || return 1024
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_complex_validity.py" \
        "$project/tests/unit/mcts/test_portfolio_complex_validity.py" >>"$log_file" 2>&1 || return 1024
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_complex_validity_gate.md" \
        "$project/docs/architecture/mcts_portfolio_complex_validity_gate.md" >>"$log_file" 2>&1 || return 1024

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AQ_STATUS=FAIL\nRC=1025\nTEST_RC=%s\nREASON=PORTFOLIO_VALIDITY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1025
    fi

    printf '%s\n' \
        'STAGE_10AQ_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'CANDIDATE_LEVEL_COMPLEX_VALIDITY_READY=true' \
        'FROZEN_PRODUCTION_THRESHOLDS_REUSED=true' \
        'CURRENT_PORTFOLIO_RECALIBRATION_PREVENTED=true' \
        'NON_COMPENSATORY_HARD_GATES_READY=true' \
        'SHARED_STRUCTURE_CANDIDATE_IDENTITY_PRESERVED=true' \
        'REAL_VALIDITY_GATE_BUILD_PENDING=true' \
        'INTERFACE_CHEMISTRY_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
