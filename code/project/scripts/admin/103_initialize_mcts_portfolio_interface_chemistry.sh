#!/usr/bin/env bash
# FoldBindRL_next Stage 10AR: observed interface chemistry for validity-passing MCTS candidates.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/103_initialize_mcts_portfolio_interface_chemistry.log"
    local payload="${log_root}/foldbindrl_stage10ar_payload.$$"
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AR_STATUS=FAIL\nRC=1031\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1031
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/complex_interface_chemistry.py" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/portfolio_complex_validity.py" ]; then
        printf 'STAGE_10AR_STATUS=FAIL\nRC=1032\nREASON=STAGE_85_OR_102_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1032
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AR_STATUS=FAIL\nRC=1033\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1033
    fi
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 1033

    cat >"$payload/src/foldbindrl/mcts/portfolio_interface_chemistry.py" <<'PY'
"""Candidate bindings between portfolio validity decisions and complex evidence."""

from __future__ import annotations

from typing import Any, Mapping, Sequence

from foldbindrl.mcts.portfolio_complex_interface import MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT


MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT = "mcts-portfolio-interface-chemistry-v1"


class MCTSPortfolioInterfaceChemistryError(ValueError):
    pass


def valid_candidate_bindings(
    interface: Mapping[str, Any], gate: Mapping[str, Any],
) -> tuple[tuple[Mapping[str, Any], Mapping[str, Any]], ...]:
    if interface.get("contract") != MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT \
            or gate.get("contract") != MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT:
        raise MCTSPortfolioInterfaceChemistryError("portfolio interface or gate contract differs")
    sources = interface.get("results")
    decisions = gate.get("decisions")
    eligible = gate.get("eligible_candidate_ids")
    if not isinstance(sources, Sequence) or isinstance(sources, (str, bytes)) \
            or not isinstance(decisions, Sequence) or isinstance(decisions, (str, bytes)) \
            or not isinstance(eligible, Sequence) or isinstance(eligible, (str, bytes)):
        raise MCTSPortfolioInterfaceChemistryError("candidate evidence inventory is absent")
    source_by_id = {str(value.get("candidate_id", "")): value for value in sources}
    decision_by_id = {str(value.get("candidate_id", "")): value for value in decisions}
    eligible_ids = {str(value) for value in eligible}
    if "" in source_by_id or "" in decision_by_id \
            or len(source_by_id) != len(sources) or len(decision_by_id) != len(decisions):
        raise MCTSPortfolioInterfaceChemistryError("candidate identity is empty or duplicated")
    passing_ids = {
        candidate_id for candidate_id, value in decision_by_id.items()
        if value.get("validity_status") == "PASS"
    }
    if eligible_ids != passing_ids:
        raise MCTSPortfolioInterfaceChemistryError("eligible candidate inventory differs from decisions")
    bindings = []
    for candidate_id in sorted(eligible_ids):
        source = source_by_id.get(candidate_id)
        decision = decision_by_id[candidate_id]
        if source is None \
                or source.get("root_id") != decision.get("root_id") \
                or source.get("context_id") != decision.get("context_id") \
                or source.get("runtime_request_key") != decision.get("runtime_request_key") \
                or source.get("path_fingerprint") != decision.get("path_fingerprint"):
            raise MCTSPortfolioInterfaceChemistryError("valid candidate provenance differs")
        bindings.append((source, decision))
    return tuple(bindings)
PY

    cat >"$payload/scripts/data/cache_mcts_portfolio_interface_chemistry.py" <<'PY'
#!/usr/bin/env python3
"""Cache observed heavy-atom chemistry for validity-passing MCTS candidates."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.complex_interface_chemistry import (
    InterfaceChemistryConfig, InterfaceChemistryError, evaluate_interface_chemistry,
)
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.mcts.portfolio_complex_interface import MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import (
    MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
    MCTSPortfolioInterfaceChemistryError,
    valid_candidate_bindings,
)
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_portfolio_interface_chemistry"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSPortfolioInterfaceChemistryError("content-addressed portfolio chemistry collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-passing-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact, MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
        )
        if gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or gate.get("target_id") != interface.get("target_id"):
            raise MCTSPortfolioInterfaceChemistryError("gate/interface provenance differs")
        if int(gate.get("native_terminal_tree_backup_count", -1)) != 0 \
                or int(gate.get("rl_replay_record_count", -1)) != 0:
            raise MCTSPortfolioInterfaceChemistryError("validity gate contains learning state")
        bindings = valid_candidate_bindings(interface, gate)
        if len(bindings) != args.expected_passing_count \
                or len(bindings) != int(gate.get("validity_pass_count", -1)):
            raise MCTSPortfolioInterfaceChemistryError("passing candidate count differs")

        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.target_manifest, patch_path=args.target_patch,
        )
        if target.target_id != gate.get("target_id") \
                or target.registry_fingerprint != gate.get("target_registry_fingerprint") \
                or target.patch.patch_fingerprint != gate.get("target_patch_fingerprint"):
            raise MCTSPortfolioInterfaceChemistryError("target registry differs from validity gate")
        patch_labels = tuple(value.label() for value in target.patch.residues)
        store = Boltz2EvidenceStore(args.project_root)
        config = InterfaceChemistryConfig()
        chemistry_by_runtime = {}
        for source, _ in bindings:
            runtime_key = str(source["runtime_request_key"])
            if runtime_key in chemistry_by_runtime:
                continue
            record = store.load(runtime_key)
            structure = store.structure_root / f"{runtime_key}.cif"
            if record is None or sha256_file(structure) != source.get("structure_sha256") \
                    or record.get("structure_sha256") != source.get("structure_sha256"):
                raise MCTSPortfolioInterfaceChemistryError("Boltz chemistry structure hash differs")
            chemistry = evaluate_interface_chemistry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            if chemistry["contact_residue_pair_count"] != source["geometry"]["contact_residue_pair_count"]:
                raise MCTSPortfolioInterfaceChemistryError("chemistry/contact geometry inventory differs")
            chemistry_by_runtime[runtime_key] = chemistry

        results = []
        for source, decision in bindings:
            results.append({
                "candidate_id": source["candidate_id"], "root_id": source["root_id"],
                "task_id": source["task_id"], "context_id": source["context_id"],
                "scaffold_static_id": source["scaffold_static_id"],
                "scaffold_id": source["scaffold_id"], "pose_id": source["pose_id"],
                "sequence": source["sequence"], "mutation_history": source["mutation_history"],
                "search_path_node_ids": source["search_path_node_ids"],
                "path_fingerprint": source["path_fingerprint"],
                "terminal_compatible_packing_fingerprints": source[
                    "terminal_compatible_packing_fingerprints"
                ],
                "runtime_request_key": source["runtime_request_key"],
                "structure_sha256": source["structure_sha256"],
                "confidence_summary": source["confidence_summary"],
                "geometry_fingerprint": source["geometry"]["geometry_fingerprint"],
                "validity_decision_fingerprint": decision["decision_fingerprint"],
                "chemistry": chemistry_by_runtime[str(source["runtime_request_key"])],
                "native_terminal_backup_status": "PENDING_ANCHOR_REALIZATION",
                "native_terminal_tree_backup_count": 0,
                "rl_replay_record_count": 0,
            })
        support = [float(value["chemistry"]["chemical_support_fraction"]) for value in results]
        patch_coverage = [float(value["chemistry"]["target_patch_chemical_coverage"]) for value in results]
        kinds = Counter(
            kind for value in results
            for kind, count in value["chemistry"]["interaction_kind_counts"].items()
            for _ in range(int(count))
        )
        document = {
            "contract": MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
            "target_id": target.target_id,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_boltz_run_sha256": interface["source_boltz_run_sha256"],
            "source_boltz_workplan_sha256": interface["source_boltz_workplan_sha256"],
            "source_portfolio_sha256": interface["source_portfolio_sha256"],
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "chemistry_config_fingerprint": config.fingerprint,
            "candidate_count": len(results),
            "unique_runtime_structure_count": len(chemistry_by_runtime),
            "results": results,
            "interaction_kind_counts": dict(sorted(kinds.items())),
            "chemical_support_fraction_minimum": min(support),
            "chemical_support_fraction_median": statistics.median(support),
            "chemical_support_fraction_maximum": max(support),
            "target_patch_chemical_coverage_minimum": min(patch_coverage),
            "target_patch_chemical_coverage_median": statistics.median(patch_coverage),
            "target_patch_chemical_coverage_maximum": max(patch_coverage),
            "observed_interface_chemistry_status": "COMPLETE",
            "hydrogen_bond_semantics": "HEAVY_ATOM_DIRECTIONAL_CANDIDATE_NOT_EXPLICIT_HYDROGEN",
            "score_semantics": "OBSERVED_INTERFACE_CHEMISTRY_NOT_AFFINITY",
            "anchor_realization_status": "PENDING",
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
            "unique_runtime_structure_count": document["unique_runtime_structure_count"],
            "interaction_kind_counts": document["interaction_kind_counts"],
            "chemical_support_fraction_minimum": document["chemical_support_fraction_minimum"],
            "chemical_support_fraction_median": document["chemical_support_fraction_median"],
            "chemical_support_fraction_maximum": document["chemical_support_fraction_maximum"],
            "target_patch_chemical_coverage_minimum": document["target_patch_chemical_coverage_minimum"],
            "target_patch_chemical_coverage_median": document["target_patch_chemical_coverage_median"],
            "target_patch_chemical_coverage_maximum": document["target_patch_chemical_coverage_maximum"],
            "observed_interface_chemistry_status": "COMPLETE",
            "anchor_realization_status": "PENDING",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (InterfaceChemistryError, MCTSPortfolioInterfaceChemistryError, KeyError,
            OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_interface_chemistry.py" <<'PY'
import pytest

from foldbindrl.mcts.portfolio_interface_chemistry import valid_candidate_bindings


def _records():
    source = {
        "candidate_id": "a" * 64, "root_id": "b" * 64,
        "context_id": "c" * 64, "runtime_request_key": "d" * 64,
        "path_fingerprint": "e" * 64,
    }
    decision = {**source, "validity_status": "PASS"}
    interface = {
        "contract": "mcts-portfolio-complex-interface-evidence-v1",
        "results": [source],
    }
    gate = {
        "contract": "mcts-portfolio-complex-validity-gate-v1",
        "decisions": [decision], "eligible_candidate_ids": ["a" * 64],
    }
    return interface, gate, source, decision


def test_valid_candidate_binding_preserves_identity():
    interface, gate, source, decision = _records()
    assert valid_candidate_bindings(interface, gate) == ((source, decision),)


def test_valid_candidate_binding_rejects_root_drift():
    interface, gate, _, _ = _records()
    gate["decisions"][0]["root_id"] = "f" * 64
    with pytest.raises(ValueError, match="provenance differs"):
        valid_candidate_bindings(interface, gate)


def test_failed_candidate_cannot_enter_chemistry():
    interface, gate, _, _ = _records()
    gate["decisions"][0]["validity_status"] = "FAIL"
    with pytest.raises(ValueError, match="inventory differs"):
        valid_candidate_bindings(interface, gate)
PY

    cat >"$payload/docs/architecture/mcts_portfolio_interface_chemistry.md" <<'MD'
# MCTS portfolio interface chemistry

This stage evaluates only candidates that passed the frozen non-compensatory
complex-validity gate. It observes heavy-atom donor/base directional hydrogen-
bond candidates, salt bridges, hydrophobic contacts and aromatic contacts in the
Boltz2 predicted complexes.

Hydrogen atoms are not explicit, so hydrogen-bond records are directional heavy-
atom candidates rather than proof of a hydrogen bond. No chemistry metric is an
affinity measurement. A shared cached structure is evaluated once, while each
candidate/root/context/search-path binding remains separate for later terminal
truth and MCTS backup.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_interface_chemistry.py" \
        "$project/src/foldbindrl/mcts/portfolio_interface_chemistry.py" >>"$log_file" 2>&1 || return 1034
    install -m 0750 "$payload/scripts/data/cache_mcts_portfolio_interface_chemistry.py" \
        "$project/scripts/data/cache_mcts_portfolio_interface_chemistry.py" >>"$log_file" 2>&1 || return 1034
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_interface_chemistry.py" \
        "$project/tests/unit/mcts/test_portfolio_interface_chemistry.py" >>"$log_file" 2>&1 || return 1034
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_interface_chemistry.md" \
        "$project/docs/architecture/mcts_portfolio_interface_chemistry.md" >>"$log_file" 2>&1 || return 1034
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AR_STATUS=FAIL\nRC=1035\nTEST_RC=%s\nREASON=PORTFOLIO_CHEMISTRY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1035
    fi
    printf '%s\n' \
        'STAGE_10AR_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'VALIDITY_PASSING_CANDIDATE_CHEMISTRY_READY=true' \
        'HEAVY_ATOM_DIRECTIONAL_HBOND_READY=true' \
        'SALT_BRIDGE_HYDROPHOBIC_AROMATIC_READY=true' \
        'SHARED_STRUCTURE_SINGLE_EVALUATION_READY=true' \
        'CANDIDATE_SEARCH_IDENTITY_PRESERVED=true' \
        'REAL_CHEMISTRY_BUILD_PENDING=true' 'ANCHOR_REALIZATION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
