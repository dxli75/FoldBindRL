#!/usr/bin/env python3
"""Compute full observe-only monomer metrics from cached real ESMFold PDBs."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.terminal.monomer_metrics import (
    align_candidate_to_reference, core_contact_retention, eligible_helix_count,
    exposed_hydrophobic_fraction, helix_continuity, severe_heavy_atom_clash_count,
)
from foldbindrl.terminal.structure_reward import (
    EvaluationStatus, InterfaceFirstStructureReward, MonomerGateMetrics,
)
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import ESMFoldBatchError, ESMFoldRecordStore


def _residues_and_ca(loaded, chain_id):
    residues, ca = [], []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        residues.append(residue)
        ca.append([float(value) for value in residue["CA"].coord])
    return residues, ca


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "monomer_gate_audits"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ESMFoldBatchError("content-addressed monomer audit collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return digest, output, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--esmfold-run-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        run_path, run = load_content_addressed(
            args.esmfold_run_artifact, "esmfold-real-hhh-batch-run-v1",
        )
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        roots_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem \
                or run.get("target_id") != contexts.get("target_id"):
            raise ESMFoldBatchError("monomer audit source artifacts have different provenance")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected, seen = [], set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen:
                selected.append(root); seen.add(context_id)
                if len(selected) >= int(run["request_count"]):
                    break
        store, loader, dssp, adapter = (
            ESMFoldRecordStore(args.project_root), StructureLoader(), DsspRunner(args.mkdssp), HHHAdapter(),
        )
        scaffold_root = args.scaffold_root.resolve()
        results = []
        for root, request_key in zip(selected, run["record_cache_keys"], strict=True):
            record = store.load(str(request_key))
            if record is None:
                raise ESMFoldBatchError(f"ESMFold record is missing: {request_key}")
            sequence = str(root["initial_mcts_state"]["sequence"])
            expected_key = store.request_key(sequence, str(run["config_fingerprint"]))
            if str(request_key) != expected_key or str(record.get("sequence")) != sequence:
                raise ESMFoldBatchError("ESMFold record is not bound to the reconstructed seed root")
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            reference_path = (scaffold_root / str(static["relative_path"])).resolve()
            if not reference_path.is_relative_to(scaffold_root) or not reference_path.is_file() \
                    or sha256_file(reference_path) != static["structure_sha256"]:
                raise ESMFoldBatchError("reference scaffold is unsafe or content-mismatched")
            predicted_path = store.pdb_root / f"{request_key}.pdb"
            reference_loaded, predicted_loaded = loader.load(reference_path), loader.load(predicted_path)
            reference_residues, reference_ca = _residues_and_ca(reference_loaded, str(static["chain_id"]))
            predicted_residues, predicted_ca = _residues_and_ca(predicted_loaded, "A")
            aligned_metrics, predicted_aligned = align_candidate_to_reference(reference_ca, predicted_ca)
            contact_fraction, reference_contacts, retained_contacts = core_contact_retention(
                reference_ca, predicted_aligned, static["residue_roles"],
            )
            annotation = dssp.annotate(predicted_path)
            candidate_secondary = annotation.secondary_structure_for_chain("A")
            reference_topology = adapter.parse(static["sequence"], static["secondary_structure"])
            continuity = helix_continuity(reference_topology.helix_segments, candidate_secondary)
            helix_count = eligible_helix_count(
                candidate_secondary, minimum_length=adapter.config.min_helix_length,
            )
            exposed_fraction, hydrophobic_count, exposed_count = exposed_hydrophobic_fraction(
                annotation.for_chain("A"),
            )
            clash_count = severe_heavy_atom_clash_count(predicted_residues)
            topology = record["hhh_retention"]
            metrics = MonomerGateMetrics(
                mean_plddt=float(record["mean_plddt"]),
                topology_retention=float(topology["mean_helix_iou"]),
                helix_continuity=continuity,
                core_contact_retention=contact_fraction,
                backbone_similarity=aligned_metrics.aligned_tm_like,
                predicted_helix_count=helix_count,
                severe_clash_count=clash_count,
            )
            decision = InterfaceFirstStructureReward().evaluate(
                terminal_key=f"observe:{root['root_id']}", legality_passed=True,
                sequence_passed=True, monomer=metrics, complex_metrics=None,
            )
            results.append({
                "request_cache_key": request_key, "root_id": root["root_id"],
                "context_id": root["context_id"], "scaffold_id": static["scaffold_id"],
                "sequence": sequence,
                "mean_plddt": metrics.mean_plddt, "ca_rmsd": aligned_metrics.ca_rmsd,
                "aligned_tm_like": aligned_metrics.aligned_tm_like,
                "maximum_ca_deviation": aligned_metrics.maximum_ca_deviation,
                "topology_retention": metrics.topology_retention,
                "hhh_retained": bool(topology["retained"]),
                "hhh_failure_reason": topology["failure_reason"],
                "predicted_helix_count": helix_count,
                "candidate_secondary_structure": candidate_secondary,
                "reference_secondary_structure": static["secondary_structure"],
                "helix_continuity": continuity,
                "core_contact_retention": contact_fraction,
                "reference_core_contact_count": reference_contacts,
                "retained_core_contact_count": retained_contacts,
                "severe_heavy_atom_clash_count": clash_count,
                "hydrophobic_residue_count": hydrophobic_count,
                "exposed_hydrophobic_residue_count": exposed_count,
                "exposed_hydrophobic_fraction": exposed_fraction,
                "provisional_gate_status": decision.monomer_status.value,
                "provisional_failure_stage": decision.failure_stage.value if decision.failure_stage else None,
                "production_gate_decision": "NOT_ALLOWED_THRESHOLDS_UNFROZEN",
            })
        document = {
            "contract": "cached-esmfold-full-monomer-metric-audit-v1",
            "target_id": contexts["target_id"],
            "source_esmfold_run_sha256": run_path.stem,
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": roots_path.stem,
            "candidate_count": len(results), "results": results,
            "provisional_pass_count": sum(item["provisional_gate_status"] == "PASS" for item in results),
            "provisional_fail_count": sum(item["provisional_gate_status"] == "FAIL" for item in results),
            "metrics_complete": True, "real_esmfold_called": False,
            "production_thresholds_frozen": False, "production_gate_ready": False,
            "terminal_truth_ready": False, "mcts_backup_count": 0,
            "rl_replay_record_count": 0, "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write(args.project_root, document)
        summary = [{
            key: item[key] for key in (
                "request_cache_key", "scaffold_id", "mean_plddt", "ca_rmsd",
                "aligned_tm_like", "topology_retention", "predicted_helix_count",
                "helix_continuity", "core_contact_retention",
                "severe_heavy_atom_clash_count", "exposed_hydrophobic_fraction",
                "hhh_retained", "hhh_failure_reason", "provisional_gate_status",
            )
        } for item in results]
        print(json.dumps({
            "status": "PASS", **{key: value for key, value in document.items() if key != "results"},
            "candidate_summaries": summary, "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (ESMFoldBatchError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
