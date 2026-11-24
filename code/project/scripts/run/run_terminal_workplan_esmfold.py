#!/usr/bin/env python3
"""Execute cache-missing ESMFold requests from a production terminal workplan."""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1
from Bio.PDB import PDBParser

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError,
    ESMFoldRecordStore,
    ca_plddt_from_pdb,
)
from foldbindrl.workers.terminal_esmfold import (
    TERMINAL_ESMFOLD_RUN_CONTRACT,
    prepare_terminal_esmfold_requests,
    reconcile_dssp_residue_view,
    validate_prediction_sequence_views,
    write_terminal_esmfold_run,
)


def _eligible_helix_count(secondary: str, minimum_length: int = 6) -> int:
    count = run = 0
    for value in secondary + "-":
        if value in {"H", "G", "I"}:
            run += 1
        else:
            count += int(run >= minimum_length)
            run = 0
    return count


def _pdb_chain_view(path: Path, chain_id: str) -> tuple[str, tuple[tuple[int, str], ...]]:
    try:
        structure = PDBParser(QUIET=True).get_structure(path.stem, str(path))
        models = list(structure.get_models())
        if len(models) != 1 or chain_id not in models[0]:
            raise ESMFoldBatchError("ESMFold PDB must contain one model and the DSSP chain")
        values, identities = [], []
        for residue in models[0][chain_id]:
            if residue.id[0] != " ":
                continue
            code = protein_letters_3to1.get(str(residue.resname).strip().upper())
            if code is None:
                raise ESMFoldBatchError(
                    f"ESMFold PDB contains unsupported residue name: {residue.resname}"
                )
            values.append(code)
            identities.append((int(residue.id[1]), str(residue.id[2]).strip()))
        if not values or len(set(identities)) != len(identities):
            raise ESMFoldBatchError("ESMFold PDB residue inventory is empty or duplicated")
        return "".join(values), tuple(identities)
    except ESMFoldBatchError:
        raise
    except (KeyError, OSError, ValueError) as error:
        raise ESMFoldBatchError(f"cannot derive authoritative PDB sequence: {error}") from error


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--esm-fold", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--work-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--request-limit", type=int, default=0)
    parser.add_argument("--timeout", type=int, default=7200)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [item.strip() for item in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if item.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise ESMFoldBatchError(
                "CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU"
            )
        if not args.esm_fold.is_file() or not os.access(args.esm_fold, os.X_OK):
            raise ESMFoldBatchError("esm-fold executable is absent or not executable")
        if not args.mkdssp.is_file() or not os.access(args.mkdssp, os.X_OK):
            raise ESMFoldBatchError("mkdssp executable is absent or not executable")
        if args.timeout < 1:
            raise ESMFoldBatchError("timeout must be positive")
        workplan_path, workplan = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        config_fingerprint, requests = prepare_terminal_esmfold_requests(
            workplan, project_root=args.project_root, request_limit=args.request_limit,
        )
        if not requests:
            raise ESMFoldBatchError("selected ESMFold request set is empty")
        store = ESMFoldRecordStore(args.project_root)
        cached_before = [request for request in requests if request.cached]
        pending = [request for request in requests if not request.cached]
        real_called = False
        model_process_count = 0
        args.work_root.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(
            prefix="terminal_esmfold.", dir=str(args.work_root.resolve()),
        ) as temporary_text:
            temporary = Path(temporary_text)
            output_root = temporary / "predictions"
            output_root.mkdir()
            if pending:
                fasta = temporary / "requests.fasta"
                fasta.write_text("".join(
                    f">{request.request_cache_key}\n{request.sequence}\n" for request in pending
                ), encoding="utf-8")
                config = workplan["config"]
                command = [
                    str(args.esm_fold), "-i", str(fasta), "-o", str(output_root),
                    "--num-recycles", str(config["esmfold_num_recycles"]),
                    "--chunk-size", str(config["esmfold_chunk_size"]),
                    "--max-tokens-per-batch", str(config["esmfold_max_tokens_per_batch"]),
                ]
                environment = dict(os.environ)
                environment.pop("PYTHONPATH", None)
                completed = subprocess.run(
                    command, capture_output=True, text=True, env=environment,
                    timeout=args.timeout, check=False,
                )
                model_process_count = 1
                real_called = True
                (args.work_root / "terminal_esmfold_cli.stdout").write_text(
                    completed.stdout, encoding="utf-8"
                )
                (args.work_root / "terminal_esmfold_cli.stderr").write_text(
                    completed.stderr, encoding="utf-8"
                )
                if completed.returncode != 0:
                    raise ESMFoldBatchError(
                        f"esm-fold failed with return code {completed.returncode}; "
                        f"see {args.work_root}/terminal_esmfold_cli.stderr"
                    )
                dssp = DsspRunner(args.mkdssp)
                for request in pending:
                    pdb = output_root / f"{request.request_cache_key}.pdb"
                    if not pdb.is_file():
                        raise ESMFoldBatchError(f"esm-fold output is absent for {request.request_cache_key}")
                    mean_plddt, ca_count = ca_plddt_from_pdb(pdb)
                    annotation = dssp.annotate(pdb)
                    chain_ids = sorted({record.chain_id for record in annotation.residues})
                    if len(chain_ids) != 1:
                        raise ESMFoldBatchError("ESMFold monomer output must contain exactly one DSSP chain")
                    chain = chain_ids[0]
                    pdb_sequence, pdb_residue_ids = _pdb_chain_view(pdb, chain)
                    aligned_dssp = reconcile_dssp_residue_view(
                        pdb_residue_ids,
                        tuple(
                            (
                                (record.sequence_number, record.insertion_code),
                                record.amino_acid,
                                record.secondary_structure,
                            )
                            for record in annotation.for_chain(chain)
                        ),
                        maximum_missing=1,
                    )
                    dssp_sequence = aligned_dssp.sequence
                    secondary = aligned_dssp.secondary_structure
                    dssp_difference_positions = validate_prediction_sequence_views(
                        request.sequence, pdb_sequence, dssp_sequence,
                    )
                    predicted_helix_count = _eligible_helix_count(secondary)
                    pdb_sha = sha256_file(pdb)
                    document = {
                        "contract": "esmfold-monomer-evidence-v1",
                        "request_cache_key": request.request_cache_key,
                        "provider_id": store.provider_id,
                        "model_version": store.model_version,
                        "config_fingerprint": config_fingerprint,
                        "sequence": request.sequence,
                        "sequence_length": len(request.sequence),
                        "root_ids": list(request.root_ids),
                        "pdb_sha256": pdb_sha,
                        "mean_ca_plddt": mean_plddt,
                        "ca_count": ca_count,
                        "dssp_annotation_sha256": annotation.annotation_sha256,
                        "pdb_sequence": pdb_sequence,
                        "dssp_sequence": dssp_sequence,
                        "dssp_sequence_difference_count": len(dssp_difference_positions),
                        "dssp_sequence_difference_positions": list(dssp_difference_positions),
                        "dssp_missing_annotation_count": len(aligned_dssp.missing_positions),
                        "dssp_missing_annotation_positions": list(aligned_dssp.missing_positions),
                        "dssp_missing_annotation_residue_labels": list(
                            aligned_dssp.missing_residue_labels
                        ),
                        "dssp_missing_annotation_policy": "MAXIMUM_ONE_FILL_UNKNOWN_COIL",
                        "predicted_secondary_structure": secondary,
                        "predicted_eligible_helix_count": predicted_helix_count,
                        "sequence_authority": "PDB_RESIDUE_NAMES",
                        "evidence_scope": "SEQUENCE_ONLY_PENDING_SCAFFOLD_CONDITIONED_MONOMER_GATE",
                        "hhh_retention": {
                            "length_preserved": len(pdb_sequence) == len(request.sequence),
                            "helix_count_preserved": predicted_helix_count == 3,
                            "retained": False,
                            "failure_reason": "DEFERRED_SCAFFOLD_CONDITIONED_EVALUATION",
                        },
                        "real_model_called": True,
                    }
                    store.store(
                        request_cache_key=request.request_cache_key,
                        source_pdb=pdb,
                        document=document,
                    )
        records = []
        for request in requests:
            record = store.load(request.request_cache_key)
            if record is None:
                raise ESMFoldBatchError("post-execution ESMFold cache verification failed")
            records.append(record)
        plddt_values = [float(record["mean_ca_plddt"]) for record in records]
        helix_counts = [int(record.get("predicted_eligible_helix_count", 0)) for record in records]
        dssp_missing_counts = [int(record.get("dssp_missing_annotation_count", 0)) for record in records]
        run_document = {
            "contract": TERMINAL_ESMFOLD_RUN_CONTRACT,
            "target_id": workplan["target_id"],
            "terminal_workplan_sha256": workplan_path.stem,
            "esmfold_config_fingerprint": config_fingerprint,
            "physical_gpu_id": args.physical_gpu_id,
            "selected_request_count": len(requests),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "model_process_count": model_process_count,
            "real_esmfold_called": real_called,
            "verified_record_count": len(records),
            "request_cache_keys": sorted(request.request_cache_key for request in requests),
            "mean_ca_plddt_minimum": min(plddt_values),
            "mean_ca_plddt_median": sorted(plddt_values)[len(plddt_values) // 2],
            "mean_ca_plddt_maximum": max(plddt_values),
            "sequence_only_three_helix_count": sum(value == 3 for value in helix_counts),
            "dssp_missing_annotation_count_total": sum(dssp_missing_counts),
            "dssp_missing_annotation_record_count": sum(value > 0 for value in dssp_missing_counts),
            "dssp_missing_annotation_count_maximum": max(dssp_missing_counts),
            "dssp_missing_annotation_policy": "MAXIMUM_ONE_PER_RECORD_FILL_UNKNOWN_COIL",
            "monomer_prediction_stage_status": "COMPLETE",
            "scaffold_conditioned_monomer_gate_status": "PENDING",
            "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
            "boltz_submission_count": 0,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        if args.write:
            cache_path, artifact_sha, verified = write_terminal_esmfold_run(
                args.project_root, run_document,
            )
        else:
            cache_path, artifact_sha, verified = Path(""), "", False
        summary = {
            "status": "PASS",
            "target_id": run_document["target_id"],
            "terminal_workplan_sha256": workplan_path.stem,
            "selected_request_count": len(requests),
            "cache_hit_count_before_execution": len(cached_before),
            "prediction_request_count_executed": len(pending),
            "verified_record_count": len(records),
            "real_esmfold_called": real_called,
            "physical_gpu_id": args.physical_gpu_id,
            "mean_ca_plddt_minimum": run_document["mean_ca_plddt_minimum"],
            "mean_ca_plddt_median": run_document["mean_ca_plddt_median"],
            "mean_ca_plddt_maximum": run_document["mean_ca_plddt_maximum"],
            "sequence_only_three_helix_count": run_document["sequence_only_three_helix_count"],
            "dssp_missing_annotation_count_total": run_document[
                "dssp_missing_annotation_count_total"
            ],
            "dssp_missing_annotation_record_count": run_document[
                "dssp_missing_annotation_record_count"
            ],
            "dssp_missing_annotation_count_maximum": run_document[
                "dssp_missing_annotation_count_maximum"
            ],
            "monomer_prediction_stage_status": "COMPLETE",
            "scaffold_conditioned_monomer_gate_status": "PENDING",
            "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if args.write else None,
            "roundtrip_verified": verified,
        }
        print(json.dumps(summary, sort_keys=True))
        return 0
    except (ESMFoldBatchError, KeyError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
