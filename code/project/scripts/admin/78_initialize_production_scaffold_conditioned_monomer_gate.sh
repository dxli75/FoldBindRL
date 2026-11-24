#!/usr/bin/env bash
# FoldBindRL_next Stage 10Y: production scaffold-conditioned full monomer hard gate.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/78_initialize_production_scaffold_conditioned_monomer_gate.log"
    local payload="${log_root}/foldbindrl_stage10y_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10Y_STATUS=FAIL\nRC=781\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 781
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10Y_STATUS=FAIL\nRC=782\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 782
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/monomer_metrics.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/production_workplan.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/terminal_esmfold.py" ]; then
        printf 'STAGE_10Y_STATUS=FAIL\nRC=783\nREASON=STAGE_10C_10W_OR_10X_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 783
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10Y_STATUS=FAIL\nRC=784\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 784
    fi
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 784

    cat >"$payload/src/foldbindrl/terminal/production_monomer_gate.py" <<'PY'
"""Frozen production monomer-gate decisions and content-addressed storage."""

from __future__ import annotations

import hashlib
import os
from dataclasses import asdict
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import MonomerGateMetrics, StructureRewardConfig


PRODUCTION_MONOMER_GATE_CONTRACT = "production-scaffold-conditioned-monomer-gate-v1"


class ProductionMonomerGateError(ValueError):
    pass


def frozen_monomer_config(workplan: Mapping[str, Any]) -> StructureRewardConfig:
    value = workplan.get("metric_config")
    if not isinstance(value, Mapping):
        raise ProductionMonomerGateError("terminal workplan metric configuration is absent")
    try:
        config = StructureRewardConfig(**dict(value))
    except (TypeError, ValueError) as error:
        raise ProductionMonomerGateError(f"invalid frozen metric configuration: {error}") from error
    fingerprint = hashlib.sha256(canonical({
        "contract": "interface-first-structure-metric-config-v1",
        "config": asdict(config),
    })).hexdigest()
    if fingerprint != workplan.get("metric_config_fingerprint"):
        raise ProductionMonomerGateError("frozen metric configuration fingerprint differs")
    return config


def monomer_gate_failures(
    metrics: MonomerGateMetrics, config: StructureRewardConfig,
) -> tuple[str, ...]:
    checks = (
        ("MEAN_PLDDT_BELOW_MINIMUM", metrics.mean_plddt >= config.monomer_mean_plddt_minimum),
        (
            "TOPOLOGY_RETENTION_BELOW_MINIMUM",
            metrics.topology_retention >= config.monomer_topology_retention_minimum,
        ),
        (
            "HELIX_CONTINUITY_BELOW_MINIMUM",
            metrics.helix_continuity >= config.monomer_helix_continuity_minimum,
        ),
        (
            "CORE_CONTACT_RETENTION_BELOW_MINIMUM",
            metrics.core_contact_retention >= config.monomer_core_contact_retention_minimum,
        ),
        (
            "BACKBONE_SIMILARITY_BELOW_MINIMUM",
            metrics.backbone_similarity >= config.monomer_backbone_similarity_minimum,
        ),
        (
            "PREDICTED_HELIX_COUNT_MISMATCH",
            metrics.predicted_helix_count == config.monomer_required_helix_count,
        ),
        (
            "SEVERE_HEAVY_ATOM_CLASH",
            metrics.severe_clash_count <= config.monomer_severe_clash_maximum,
        ),
    )
    return tuple(name for name, passed in checks if not passed)


class ProductionMonomerGateStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "production_monomer_gates"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str, bool]:
        if document.get("contract") != PRODUCTION_MONOMER_GATE_CONTRACT:
            raise ProductionMonomerGateError("unsupported production monomer-gate contract")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise ProductionMonomerGateError("content-addressed monomer-gate collision")
        if not output.exists():
            temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return output, digest, sha256_file(output) == digest
PY

    cat >"$payload/scripts/data/evaluate_production_monomer_gate.py" <<'PY'
#!/usr/bin/env python3
"""Evaluate all packing-bound terminal candidates against their source HHH scaffolds."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from dataclasses import asdict
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.terminal.monomer_metrics import (
    align_candidate_to_reference,
    core_contact_retention,
    eligible_helix_count,
    exposed_hydrophobic_fraction,
    helix_continuity,
    severe_heavy_atom_clash_count,
)
from foldbindrl.terminal.production_monomer_gate import (
    PRODUCTION_MONOMER_GATE_CONTRACT,
    ProductionMonomerGateError,
    ProductionMonomerGateStore,
    frozen_monomer_config,
    monomer_gate_failures,
)
from foldbindrl.terminal.structure_reward import (
    EvaluationStatus,
    InterfaceFirstStructureReward,
    MonomerGateMetrics,
)
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import ESMFoldBatchError, ESMFoldRecordStore


def _residues_and_ca(loaded, chain_id: str):
    if chain_id not in loaded.first_model:
        raise ProductionMonomerGateError(f"structure chain is absent: {chain_id}")
    residues, ca = [], []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip() or "CA" not in residue:
            continue
        residues.append(residue)
        ca.append([float(value) for value in residue["CA"].coord])
    if not residues:
        raise ProductionMonomerGateError("structure chain has no canonical CA residues")
    return residues, ca


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--esmfold-run-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        workplan_path, workplan = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        run_path, run = load_content_addressed(
            args.esmfold_run_artifact, "terminal-workplan-esmfold-batch-run-v1",
        )
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        if run.get("terminal_workplan_sha256") != workplan_path.stem \
                or run.get("monomer_prediction_stage_status") != "COMPLETE" \
                or int(run.get("verified_record_count", -1)) != int(
                    workplan.get("monomer_prediction_request_count", -2)
                ):
            raise ProductionMonomerGateError("ESMFold run is incomplete or bound to another workplan")
        if context_path.stem != workplan.get("source_context_artifact_sha256") \
                or contexts.get("target_id") != workplan.get("target_id"):
            raise ProductionMonomerGateError("source context provenance differs from workplan")
        request_keys = {str(value["request_cache_key"]) for value in workplan["monomer_requests"]}
        if request_keys != set(str(value) for value in run.get("request_cache_keys", [])):
            raise ProductionMonomerGateError("ESMFold run request inventory differs from workplan")
        config = frozen_monomer_config(workplan)
        reward = InterfaceFirstStructureReward(config)
        loader, dssp, adapter = StructureLoader(), DsspRunner(args.mkdssp), HHHAdapter()
        prediction_store = ESMFoldRecordStore(args.project_root)
        static_by_id = {
            str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]
        }
        source_context_by_id = {
            str(value["context_id"]): value for value in contexts["contexts"]
        }
        scaffold_root = args.scaffold_root.resolve()
        if not scaffold_root.is_dir() or not args.mkdssp.is_file():
            raise ProductionMonomerGateError("scaffold root or mkdssp executable is absent")
        results = []
        for candidate in sorted(workplan["candidates"], key=lambda value: str(value["root_id"])):
            root_id = str(candidate["root_id"])
            static = static_by_id.get(str(candidate["scaffold_static_id"]))
            source_context = source_context_by_id.get(str(candidate["source_context_id"]))
            if static is None or source_context is None \
                    or source_context.get("scaffold_static_id") != candidate["scaffold_static_id"]:
                raise ProductionMonomerGateError("candidate lacks its source scaffold/context")
            request_key = str(candidate["monomer_prediction_cache_key"])
            sequence = str(candidate["sequence"])
            expected_key = prediction_store.request_key(
                sequence, str(workplan["esmfold_config_fingerprint"]),
            )
            record = prediction_store.load(request_key)
            if request_key != expected_key or record is None \
                    or record.get("sequence") != sequence:
                raise ProductionMonomerGateError("candidate ESMFold evidence identity differs")
            reference_path = (scaffold_root / str(static["relative_path"])).resolve()
            predicted_path = prediction_store.pdb_root / f"{request_key}.pdb"
            if not reference_path.is_relative_to(scaffold_root) \
                    or not reference_path.is_file() \
                    or sha256_file(reference_path) != static["structure_sha256"]:
                raise ProductionMonomerGateError("reference scaffold is unsafe or content-mismatched")
            reference_loaded = loader.load(reference_path)
            predicted_loaded = loader.load(predicted_path)
            reference_residues, reference_ca = _residues_and_ca(
                reference_loaded, str(static["chain_id"]),
            )
            predicted_residues, predicted_ca = _residues_and_ca(predicted_loaded, "A")
            if len(reference_ca) != len(sequence) or len(predicted_ca) != len(sequence):
                raise ProductionMonomerGateError("candidate/reference CA inventory is not sequence-aligned")
            aligned_metrics, predicted_aligned = align_candidate_to_reference(
                reference_ca, predicted_ca,
            )
            contact_fraction, reference_contacts, retained_contacts = core_contact_retention(
                reference_ca, predicted_aligned, static["residue_roles"],
            )
            candidate_secondary = str(record["predicted_secondary_structure"])
            if len(candidate_secondary) != len(sequence):
                raise ProductionMonomerGateError("aligned candidate secondary structure has wrong length")
            reference_topology = adapter.parse(
                str(static["sequence"]), str(static["secondary_structure"]),
            )
            retention = adapter.evaluate_retention(
                reference_topology, sequence, candidate_secondary,
            )
            continuity = helix_continuity(
                reference_topology.helix_segments, candidate_secondary,
            )
            helix_count = eligible_helix_count(
                candidate_secondary, minimum_length=adapter.config.min_helix_length,
            )
            annotation = dssp.annotate(predicted_path)
            exposed_fraction, hydrophobic_count, exposed_count = exposed_hydrophobic_fraction(
                annotation.for_chain(annotation.chain_ids[0]),
            )
            clash_count = severe_heavy_atom_clash_count(predicted_residues)
            metrics = MonomerGateMetrics(
                mean_plddt=float(record["mean_ca_plddt"]),
                topology_retention=float(retention.mean_helix_iou),
                helix_continuity=continuity,
                core_contact_retention=contact_fraction,
                backbone_similarity=aligned_metrics.aligned_tm_like,
                predicted_helix_count=helix_count,
                severe_clash_count=clash_count,
            )
            failures = monomer_gate_failures(metrics, config)
            decision = reward.evaluate(
                terminal_key=str(candidate["terminal_key"]),
                legality_passed=True,
                sequence_passed=True,
                monomer=metrics,
                complex_metrics=None,
            )
            passed = not failures
            if (decision.monomer_status == EvaluationStatus.PASS) != passed:
                raise ProductionMonomerGateError("reward engine and explicit monomer checks differ")
            results.append({
                "root_id": root_id,
                "terminal_key": candidate["terminal_key"],
                "context_id": candidate["context_id"],
                "source_context_id": candidate["source_context_id"],
                "scaffold_static_id": candidate["scaffold_static_id"],
                "scaffold_id": candidate["scaffold_id"],
                "pose_id": candidate["pose_id"],
                "sequence": sequence,
                "monomer_prediction_cache_key": request_key,
                "monomer_evaluation_key": candidate["monomer_evaluation_key"],
                "complex_prediction_cache_key": candidate["complex_prediction_cache_key"],
                "complex_evaluation_key": candidate["complex_evaluation_key"],
                "metrics": asdict(metrics),
                "ca_rmsd": aligned_metrics.ca_rmsd,
                "maximum_ca_deviation": aligned_metrics.maximum_ca_deviation,
                "reference_core_contact_count": reference_contacts,
                "retained_core_contact_count": retained_contacts,
                "topology_length_preserved": retention.length_preserved,
                "topology_helix_count_preserved": retention.helix_count_preserved,
                "topology_max_boundary_shift": retention.max_boundary_shift,
                "topology_adapter_retained": retention.retained,
                "candidate_secondary_structure": candidate_secondary,
                "dssp_missing_annotation_count": int(
                    record.get("dssp_missing_annotation_count", 0)
                ),
                "dssp_missing_annotation_positions": record.get(
                    "dssp_missing_annotation_positions", []
                ),
                "hydrophobic_residue_count": hydrophobic_count,
                "exposed_hydrophobic_residue_count": exposed_count,
                "exposed_hydrophobic_fraction": exposed_fraction,
                "gate_status": "PASS" if passed else "FAIL",
                "failure_reasons": list(failures),
                "boltz_submission_eligible": passed,
                "terminal_status": "PENDING_COMPLEX" if passed else "FAILED_MONOMER_GATE",
                "mcts_backup_count": 0,
                "rl_replay_record_count": 0,
            })
        passed_roots = {value["root_id"] for value in results if value["gate_status"] == "PASS"}
        eligible_complex_requests = []
        for request in sorted(workplan["complex_requests"], key=lambda value: str(value["request_cache_key"])):
            eligible_roots = sorted(passed_roots.intersection(str(value) for value in request["root_ids"]))
            if eligible_roots:
                eligible_complex_requests.append({
                    **request,
                    "root_ids": eligible_roots,
                    "submission_status": "READY_AFTER_MONOMER_GATE",
                })
        failure_counts = {}
        for result in results:
            for reason in result["failure_reasons"]:
                failure_counts[reason] = failure_counts.get(reason, 0) + 1
        document = {
            "contract": PRODUCTION_MONOMER_GATE_CONTRACT,
            "target_id": workplan["target_id"],
            "terminal_workplan_sha256": workplan_path.stem,
            "esmfold_run_artifact_sha256": run_path.stem,
            "source_context_artifact_sha256": context_path.stem,
            "metric_config": asdict(config),
            "metric_config_fingerprint": workplan["metric_config_fingerprint"],
            "candidate_count": len(results),
            "monomer_gate_pass_count": len(passed_roots),
            "monomer_gate_fail_count": len(results) - len(passed_roots),
            "failure_reason_counts": dict(sorted(failure_counts.items())),
            "results": results,
            "boltz_eligible_root_ids": sorted(passed_roots),
            "boltz_eligible_complex_requests": eligible_complex_requests,
            "boltz_prediction_request_count": len(eligible_complex_requests),
            "real_esmfold_called": False,
            "real_boltz_called": False,
            "production_monomer_gate_status": "COMPLETE",
            "real_boltz_execution_status": (
                "READY_AFTER_MONOMER_GATE" if eligible_complex_requests else "NO_ELIGIBLE_CANDIDATES"
            ),
            "score_semantics": "MONOMER_STABILITY_HARD_GATE_NOT_REWARD",
            "aligned_tm_like_semantics": "INTERNAL_KABSCH_CA_TM_LIKE_NOT_TMALIGN",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = ProductionMonomerGateStore(
                args.project_root
            ).write(document)
        plddt = sorted(float(value["metrics"]["mean_plddt"]) for value in results)
        rmsd = sorted(float(value["ca_rmsd"]) for value in results)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "monomer_gate_pass_count": document["monomer_gate_pass_count"],
            "monomer_gate_fail_count": document["monomer_gate_fail_count"],
            "failure_reason_counts": document["failure_reason_counts"],
            "boltz_prediction_request_count": document["boltz_prediction_request_count"],
            "mean_plddt_minimum": plddt[0],
            "mean_plddt_median": plddt[len(plddt) // 2],
            "mean_plddt_maximum": plddt[-1],
            "ca_rmsd_minimum": rmsd[0],
            "ca_rmsd_median": rmsd[len(rmsd) // 2],
            "ca_rmsd_maximum": rmsd[-1],
            "production_monomer_gate_status": "COMPLETE",
            "real_boltz_execution_status": document["real_boltz_execution_status"],
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (
        ESMFoldBatchError, ProductionMonomerGateError, KeyError, OSError,
        RuntimeError, TypeError, ValueError,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_production_monomer_gate.py" <<'PY'
from foldbindrl.terminal.production_monomer_gate import monomer_gate_failures
from foldbindrl.terminal.structure_reward import MonomerGateMetrics, StructureRewardConfig


def _passing():
    return MonomerGateMetrics(
        mean_plddt=0.90,
        topology_retention=0.90,
        helix_continuity=0.90,
        core_contact_retention=0.90,
        backbone_similarity=0.90,
        predicted_helix_count=3,
        severe_clash_count=0,
    )


def test_all_frozen_monomer_checks_pass_together():
    assert monomer_gate_failures(_passing(), StructureRewardConfig()) == ()


def test_monomer_failure_reasons_are_non_compensatory():
    metrics = MonomerGateMetrics(
        mean_plddt=0.99,
        topology_retention=0.74,
        helix_continuity=0.99,
        core_contact_retention=0.99,
        backbone_similarity=0.99,
        predicted_helix_count=2,
        severe_clash_count=1,
    )
    assert monomer_gate_failures(metrics, StructureRewardConfig()) == (
        "TOPOLOGY_RETENTION_BELOW_MINIMUM",
        "PREDICTED_HELIX_COUNT_MISMATCH",
        "SEVERE_HEAVY_ATOM_CLASH",
    )
PY

    cat >"$payload/docs/architecture/production_scaffold_conditioned_monomer_gate.md" <<'MD'
# Production scaffold-conditioned full monomer gate

The sequence-deduplicated ESMFold PDB is evaluated separately for every
packing-bound candidate because each candidate binds the sequence to a source
HHH scaffold. Kabsch-aligned CA geometry, topology overlap, helix continuity,
core-contact retention, predicted helix count, pLDDT, and severe clashes are
non-compensatory hard gates under the frozen terminal-workplan configuration.

Monomer stability contributes no positive reward. Passing candidates merely
become eligible for Boltz complex prediction. Failed candidates never reach
Boltz. This stage performs no MCTS backup and writes no RL replay experience.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/production_monomer_gate.py" \
        "$project/src/foldbindrl/terminal/production_monomer_gate.py" >>"$log_file" 2>&1 || return 785
    install -m 0750 "$payload/scripts/data/evaluate_production_monomer_gate.py" \
        "$project/scripts/data/evaluate_production_monomer_gate.py" >>"$log_file" 2>&1 || return 785
    install -m 0644 "$payload/tests/unit/terminal/test_production_monomer_gate.py" \
        "$project/tests/unit/terminal/test_production_monomer_gate.py" >>"$log_file" 2>&1 || return 785
    install -m 0644 "$payload/docs/architecture/production_scaffold_conditioned_monomer_gate.md" \
        "$project/docs/architecture/production_scaffold_conditioned_monomer_gate.md" \
        >>"$log_file" 2>&1 || return 785

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10Y_STATUS=FAIL\nRC=786\nTEST_RC=%s\nREASON=PRODUCTION_MONOMER_GATE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 786
    fi
    printf '%s\n' \
        'STAGE_10Y_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'SCAFFOLD_CONDITIONED_FULL_MONOMER_GATE_READY=true' \
        'FROZEN_NON_COMPENSATORY_MONOMER_THRESHOLDS_READY=true' \
        'KABSCH_CA_GEOMETRY_READY=true' \
        'HHH_TOPOLOGY_AND_CONTINUITY_GATE_READY=true' \
        'CORE_CONTACT_AND_CLASH_GATE_READY=true' \
        'BOLTZ_ELIGIBILITY_ARTIFACT_READY=true' \
        'REAL_MONOMER_GATE_EXECUTION_PENDING=true' \
        'REAL_BOLTZ_EXECUTION_BLOCKED_UNTIL_GATE=true' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
