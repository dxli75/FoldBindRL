#!/usr/bin/env python3
"""Evaluate every MCTS portfolio candidate against its immutable source HHH scaffold."""

from __future__ import annotations

import argparse
import json
import sys
from dataclasses import asdict
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.mcts.portfolio_esmfold_bridge import MCTS_PORTFOLIO_ESMFOLD_BRIDGE_CONTRACT
from foldbindrl.mcts.portfolio_monomer_gate import (
    MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
    MCTSPortfolioMonomerGateError,
    MCTSPortfolioMonomerGateStore,
    candidate_request_bindings,
    resolve_verified_source_context,
)
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.terminal.monomer_metrics import (
    align_candidate_to_reference,
    core_contact_retention,
    eligible_helix_count,
    exposed_hydrophobic_fraction,
    helix_continuity,
    severe_heavy_atom_clash_count,
)
from foldbindrl.terminal.production_monomer_gate import (
    ProductionMonomerGateError,
    frozen_monomer_config,
    monomer_gate_failures,
)
from foldbindrl.terminal.structure_reward import MonomerGateMetrics
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import ESMFoldBatchError, ESMFoldRecordStore


def _residues_and_ca(loaded, chain_id: str):
    if chain_id not in loaded.first_model:
        raise MCTSPortfolioMonomerGateError(f"structure chain is absent: {chain_id}")
    residues, ca = [], []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip() or "CA" not in residue:
            continue
        residues.append(residue)
        ca.append([float(value) for value in residue["CA"].coord])
    if not residues:
        raise MCTSPortfolioMonomerGateError("structure chain has no canonical CA residues")
    return residues, ca


def _median(values):
    ordered = sorted(values)
    size = len(ordered)
    if size % 2:
        return ordered[size // 2]
    return (ordered[size // 2 - 1] + ordered[size // 2]) / 2.0


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--portfolio", required=True, type=Path)
    parser.add_argument("--esmfold-workplan", required=True, type=Path)
    parser.add_argument("--esmfold-run", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--metric-source-workplan", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        workplan_path, workplan = load_content_addressed(
            args.esmfold_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        run_path, run = load_content_addressed(
            args.esmfold_run, "terminal-workplan-esmfold-batch-run-v1",
        )
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        verified_path, verified_contexts = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        metric_path, metric_source = load_content_addressed(
            args.metric_source_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        if workplan.get("bridge_contract") != MCTS_PORTFOLIO_ESMFOLD_BRIDGE_CONTRACT \
                or workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_path.stem:
            raise MCTSPortfolioMonomerGateError("ESMFold workplan is not bound to this portfolio")
        if run.get("terminal_workplan_sha256") != workplan_path.stem \
                or run.get("monomer_prediction_stage_status") != "COMPLETE" \
                or int(run.get("verified_record_count", -1)) != int(
                    workplan.get("monomer_prediction_request_count", -2)
                ):
            raise MCTSPortfolioMonomerGateError("ESMFold run is incomplete or bound elsewhere")
        if contexts.get("target_id") != portfolio.get("target_id") \
                or verified_contexts.get("target_id") != portfolio.get("target_id") \
                or metric_source.get("target_id") != portfolio.get("target_id"):
            raise MCTSPortfolioMonomerGateError("target identity differs across artifacts")
        if verified_contexts.get("source_context_artifact_sha256") != context_path.stem:
            raise MCTSPortfolioMonomerGateError("verified contexts refer to another source context artifact")
        candidates = portfolio.get("candidates", [])
        if args.expected_candidate_count and len(candidates) != args.expected_candidate_count:
            raise MCTSPortfolioMonomerGateError("candidate count differs from expectation")
        if len(candidates) != int(portfolio.get("selected_candidate_count", -1)):
            raise MCTSPortfolioMonomerGateError("portfolio candidate inventory differs")
        bindings = candidate_request_bindings(candidates, workplan.get("monomer_requests", []))
        request_keys = {str(value["request_cache_key"]) for value in workplan["monomer_requests"]}
        if request_keys != set(str(value) for value in run.get("request_cache_keys", [])):
            raise MCTSPortfolioMonomerGateError("ESMFold run request inventory differs")

        config = frozen_monomer_config(metric_source)
        loader, dssp, adapter = StructureLoader(), DsspRunner(args.mkdssp), HHHAdapter()
        prediction_store = ESMFoldRecordStore(args.project_root)
        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
        source_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
        verified_by_id = {
            str(value["context_id"]): value for value in verified_contexts["contexts"]
        }
        scaffold_root = args.scaffold_root.resolve()
        if not scaffold_root.is_dir() or not args.mkdssp.is_file():
            raise MCTSPortfolioMonomerGateError("scaffold root or mkdssp executable is absent")

        results = []
        for candidate in sorted(candidates, key=lambda value: str(value["candidate_id"])):
            candidate_id = str(candidate["candidate_id"])
            verified_context, source_context, static = resolve_verified_source_context(
                candidate, verified_by_id=verified_by_id,
                source_by_id=source_by_id, static_by_id=static_by_id,
            )
            sequence = str(candidate["sequence"])
            request_key = bindings[candidate_id]
            expected_key = prediction_store.request_key(
                sequence, str(workplan["esmfold_config_fingerprint"]),
            )
            record = prediction_store.load(request_key)
            if request_key != expected_key or record is None or record.get("sequence") != sequence:
                raise MCTSPortfolioMonomerGateError("candidate ESMFold evidence identity differs")

            reference_path = (scaffold_root / str(static["relative_path"])).resolve()
            predicted_path = prediction_store.pdb_root / f"{request_key}.pdb"
            if not reference_path.is_relative_to(scaffold_root) \
                    or not reference_path.is_file() \
                    or sha256_file(reference_path) != static["structure_sha256"]:
                raise MCTSPortfolioMonomerGateError("reference scaffold is unsafe or content-mismatched")
            reference_loaded = loader.load(reference_path)
            predicted_loaded = loader.load(predicted_path)
            reference_residues, reference_ca = _residues_and_ca(
                reference_loaded, str(static["chain_id"]),
            )
            predicted_residues, predicted_ca = _residues_and_ca(predicted_loaded, "A")
            if len(reference_ca) != len(sequence) or len(predicted_ca) != len(sequence):
                raise MCTSPortfolioMonomerGateError("candidate/reference CA inventory is not sequence-aligned")
            aligned, predicted_aligned = align_candidate_to_reference(reference_ca, predicted_ca)
            core_fraction, reference_contacts, retained_contacts = core_contact_retention(
                reference_ca, predicted_aligned, static["residue_roles"],
            )
            candidate_secondary = str(record["predicted_secondary_structure"])
            if len(candidate_secondary) != len(sequence):
                raise MCTSPortfolioMonomerGateError("aligned secondary structure has wrong length")
            reference_topology = adapter.parse(
                str(static["sequence"]), str(static["secondary_structure"]),
            )
            retention = adapter.evaluate_retention(
                reference_topology, sequence, candidate_secondary,
            )
            continuity = helix_continuity(reference_topology.helix_segments, candidate_secondary)
            helix_count = eligible_helix_count(
                candidate_secondary, minimum_length=adapter.config.min_helix_length,
            )
            annotation = dssp.annotate(predicted_path)
            chain_ids = annotation.chain_ids
            if len(chain_ids) != 1:
                raise MCTSPortfolioMonomerGateError("predicted monomer must contain one DSSP chain")
            exposed_fraction, hydrophobic_count, exposed_count = exposed_hydrophobic_fraction(
                annotation.for_chain(chain_ids[0]),
            )
            clash_count = severe_heavy_atom_clash_count(predicted_residues)
            metrics = MonomerGateMetrics(
                mean_plddt=float(record["mean_ca_plddt"]),
                topology_retention=float(retention.mean_helix_iou),
                helix_continuity=continuity,
                core_contact_retention=core_fraction,
                backbone_similarity=aligned.aligned_tm_like,
                predicted_helix_count=helix_count,
                severe_clash_count=clash_count,
            )
            failures = monomer_gate_failures(metrics, config)
            passed = not failures
            results.append({
                "candidate_id": candidate_id,
                "root_id": candidate["root_id"], "task_id": candidate["task_id"],
                "context_id": candidate["context_id"],
                "scaffold_static_id": static["scaffold_static_id"],
                "scaffold_id": candidate["scaffold_id"], "pose_id": candidate["pose_id"],
                "sequence": sequence, "mutation_history": candidate["mutation_history"],
                "terminal_compatible_packing_fingerprints": candidate[
                    "terminal_compatible_packing_fingerprints"
                ],
                "search_path_node_ids": candidate["search_path_node_ids"],
                "path_fingerprint": candidate["path_fingerprint"],
                "monomer_prediction_cache_key": request_key,
                "metrics": asdict(metrics), "ca_rmsd": aligned.ca_rmsd,
                "maximum_ca_deviation": aligned.maximum_ca_deviation,
                "reference_core_contact_count": reference_contacts,
                "retained_core_contact_count": retained_contacts,
                "topology_length_preserved": retention.length_preserved,
                "topology_helix_count_preserved": retention.helix_count_preserved,
                "topology_max_boundary_shift": retention.max_boundary_shift,
                "topology_adapter_retained": retention.retained,
                "candidate_secondary_structure": candidate_secondary,
                "dssp_missing_annotation_count": int(record.get("dssp_missing_annotation_count", 0)),
                "dssp_missing_annotation_positions": record.get("dssp_missing_annotation_positions", []),
                "hydrophobic_residue_count": hydrophobic_count,
                "exposed_hydrophobic_residue_count": exposed_count,
                "exposed_hydrophobic_fraction": exposed_fraction,
                "gate_status": "PASS" if passed else "FAIL",
                "failure_reasons": list(failures),
                "boltz_submission_eligible": passed,
                "terminal_status": "PENDING_COMPLEX" if passed else "FAILED_MONOMER_GATE",
                "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH" if passed else "PENDING_HARD_GATE_BACKUP",
                "mcts_backup_count": 0, "rl_replay_record_count": 0,
            })

        eligible = [value for value in results if value["gate_status"] == "PASS"]
        failure_counts = {}
        for result in results:
            for reason in result["failure_reasons"]:
                failure_counts[reason] = failure_counts.get(reason, 0) + 1
        document = {
            "contract": MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
            "target_id": portfolio["target_id"],
            "source_portfolio_sha256": portfolio_path.stem,
            "esmfold_workplan_sha256": workplan_path.stem,
            "esmfold_run_sha256": run_path.stem,
            "source_context_artifact_sha256": context_path.stem,
            "verified_context_artifact_sha256": verified_path.stem,
            "metric_source_workplan_sha256": metric_path.stem,
            "metric_config": asdict(config),
            "metric_config_fingerprint": metric_source["metric_config_fingerprint"],
            "candidate_count": len(results),
            "monomer_gate_pass_count": len(eligible),
            "monomer_gate_fail_count": len(results) - len(eligible),
            "failure_reason_counts": dict(sorted(failure_counts.items())),
            "results": results,
            "boltz_eligible_candidates": eligible,
            "boltz_prediction_candidate_count": len(eligible),
            "production_monomer_gate_status": "COMPLETE",
            "real_boltz_execution_status": (
                "READY_AFTER_MONOMER_GATE" if eligible else "NO_ELIGIBLE_CANDIDATES"
            ),
            "score_semantics": "SCAFFOLD_CONDITIONED_MONOMER_HARD_GATE_NOT_REWARD",
            "aligned_tm_like_semantics": "INTERNAL_KABSCH_CA_TM_LIKE_NOT_TMALIGN",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = MCTSPortfolioMonomerGateStore(
                args.project_root,
            ).write(document)
        plddt = [float(value["metrics"]["mean_plddt"]) for value in results]
        rmsd = [float(value["ca_rmsd"]) for value in results]
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": len(results),
            "monomer_gate_pass_count": len(eligible),
            "monomer_gate_fail_count": len(results) - len(eligible),
            "failure_reason_counts": document["failure_reason_counts"],
            "boltz_prediction_candidate_count": len(eligible),
            "mean_plddt_minimum": min(plddt), "mean_plddt_median": _median(plddt),
            "mean_plddt_maximum": max(plddt),
            "ca_rmsd_minimum": min(rmsd), "ca_rmsd_median": _median(rmsd),
            "ca_rmsd_maximum": max(rmsd),
            "dssp_missing_annotation_record_count": sum(
                int(value["dssp_missing_annotation_count"]) > 0 for value in results
            ),
            "production_monomer_gate_status": "COMPLETE",
            "real_boltz_execution_status": document["real_boltz_execution_status"],
            "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except (
        ESMFoldBatchError, MCTSPortfolioMonomerGateError, ProductionMonomerGateError,
        KeyError, OSError, RuntimeError, TypeError, ValueError,
    ) as error:
        print(json.dumps({"reason": str(error), "status": "FAIL"}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
