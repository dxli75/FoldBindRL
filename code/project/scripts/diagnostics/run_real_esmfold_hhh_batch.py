#!/usr/bin/env python3
"""Predict a small real root batch once, then cache pLDDT and DSSP/HHH evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import (
    ESMFoldBatchError, ESMFoldRecordStore, ca_plddt_from_pdb,
    esmfold_config_fingerprint, validate_sequence,
)


def _write_run(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "esmfold_batch_runs"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ESMFoldBatchError("content-addressed ESMFold run collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return digest, output, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--esm-fold", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--work-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--sample-limit", type=int, default=2)
    parser.add_argument("--num-recycles", type=int, default=4)
    parser.add_argument("--chunk-size", type=int, default=128)
    parser.add_argument("--max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--timeout", type=int, default=1800)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)]:
            raise ESMFoldBatchError("CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU")
        if args.sample_limit < 1 or not args.esm_fold.is_file() or not os.access(args.esm_fold, os.X_OK) \
                or not args.mkdssp.is_file() or not os.access(args.mkdssp, os.X_OK):
            raise ESMFoldBatchError("ESMFold executable, mkdssp, or sample limit is invalid")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        _, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise ESMFoldBatchError("seed roots do not bind the supplied contexts")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected, seen_contexts = [], set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected.append(root); seen_contexts.add(context_id)
                if len(selected) >= args.sample_limit:
                    break
        config_fingerprint = esmfold_config_fingerprint(
            model_version="esmfold_v1", num_recycles=args.num_recycles,
            chunk_size=args.chunk_size, max_tokens=args.max_tokens_per_batch,
        )
        store = ESMFoldRecordStore(args.project_root)
        requests, cache_hits, pending = [], 0, []
        for root in selected:
            sequence = validate_sequence(root["initial_mcts_state"]["sequence"])
            key = store.request_key(sequence, config_fingerprint)
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            request = {
                "request_cache_key": key, "root_id": root["root_id"],
                "context_id": root["context_id"], "scaffold_id": static["scaffold_id"],
                "sequence": sequence, "reference_sequence": static["sequence"],
                "reference_secondary_structure": static["secondary_structure"],
            }
            cached = store.load(key)
            if cached is None:
                pending.append(request)
            else:
                cache_hits += 1
            requests.append(request)
        work_root = args.work_root.resolve()
        work_root.mkdir(parents=True, exist_ok=True)
        if str(work_root) != "/tmp/a_x" and not str(work_root).startswith("/tmp/a_x/"):
            raise ESMFoldBatchError("ESMFold work root must remain inside /tmp/a_x")
        work = Path(tempfile.mkdtemp(prefix="esmfold_batch.", dir=work_root))
        process_called, stdout_tail, stderr_tail = False, "", ""
        if pending:
            fasta = work / "requests.fasta"
            fasta.write_text("".join(
                f">{item['request_cache_key']}\n{item['sequence']}\n" for item in pending
            ), "utf-8")
            output_root = work / "pdb"; output_root.mkdir()
            environment = os.environ.copy(); environment.pop("PYTHONPATH", None)
            command = [
                str(args.esm_fold), "-i", str(fasta), "-o", str(output_root),
                "--num-recycles", str(args.num_recycles),
                "--chunk-size", str(args.chunk_size),
                "--max-tokens-per-batch", str(args.max_tokens_per_batch),
            ]
            completed = subprocess.run(
                command, capture_output=True, text=True, timeout=args.timeout,
                env=environment, check=False,
            )
            process_called = True
            stdout_tail, stderr_tail = completed.stdout[-4000:], completed.stderr[-4000:]
            if completed.returncode != 0:
                raise ESMFoldBatchError(
                    f"esm-fold failed with rc={completed.returncode}; work={work}; stderr={stderr_tail}",
                )
            dssp, adapter = DsspRunner(args.mkdssp), HHHAdapter()
            for request in pending:
                predicted = output_root / f"{request['request_cache_key']}.pdb"
                if not predicted.is_file():
                    raise ESMFoldBatchError(f"esm-fold did not produce expected PDB: {predicted}")
                mean_plddt, ca_count = ca_plddt_from_pdb(predicted)
                annotation = dssp.annotate(predicted)
                candidate_sequence = annotation.sequence_for_chain("A")
                candidate_secondary = annotation.secondary_structure_for_chain("A")
                reference = adapter.parse(
                    request["reference_sequence"], request["reference_secondary_structure"],
                )
                retention = adapter.evaluate_retention(reference, candidate_sequence, candidate_secondary)
                document = {
                    "contract": "esmfold-monomer-evidence-v1",
                    "provider_id": store.provider_id, "model_version": store.model_version,
                    "config_fingerprint": config_fingerprint,
                    "request_cache_key": request["request_cache_key"],
                    "sequence": request["sequence"], "sequence_sha256": hashlib.sha256(request["sequence"].encode()).hexdigest(),
                    "pdb_sha256": sha256_file(predicted), "mean_plddt": mean_plddt,
                    "ca_count": ca_count, "dssp_annotation_sha256": annotation.annotation_sha256,
                    "candidate_sequence": candidate_sequence,
                    "candidate_secondary_structure": candidate_secondary,
                    "hhh_retention": {
                        "length_preserved": retention.length_preserved,
                        "helix_count_preserved": retention.helix_count_preserved,
                        "mean_helix_iou": retention.mean_helix_iou,
                        "max_boundary_shift": retention.max_boundary_shift,
                        "retained": retention.retained,
                        "failure_reason": retention.failure_reason,
                    },
                    "evidence_scope": "PLDDT_AND_DSSP_HHH_RETENTION_ONLY",
                    "full_monomer_gate_ready": False,
                    "terminal_reward_ready": False,
                    "mcts_backup_allowed": False, "rl_replay_allowed": False,
                }
                store.store(
                    request_cache_key=request["request_cache_key"],
                    source_pdb=predicted, document=document,
                )
        records = [store.load(item["request_cache_key"]) for item in requests]
        if any(item is None for item in records):
            raise ESMFoldBatchError("one or more ESMFold records remain absent after batch")
        plddt = [float(item["mean_plddt"]) for item in records]
        retained_count = sum(bool(item["hhh_retention"]["retained"]) for item in records)
        run_document = {
            "contract": "esmfold-real-hhh-batch-run-v1",
            "target_id": contexts["target_id"], "physical_gpu_id": args.physical_gpu_id,
            "cuda_visible_devices": os.environ.get("CUDA_VISIBLE_DEVICES"),
            "provider_id": store.provider_id, "model_version": store.model_version,
            "config_fingerprint": config_fingerprint, "request_count": len(requests),
            "cache_hit_count": cache_hits, "prediction_count": len(pending),
            "model_process_count": 1 if process_called else 0,
            "mean_plddt_minimum": min(plddt), "mean_plddt_maximum": max(plddt),
            "hhh_retained_count": retained_count,
            "hhh_failed_count": len(records) - retained_count,
            "record_cache_keys": [item["request_cache_key"] for item in requests],
            "work_directory": str(work), "esmfold_stdout_tail": stdout_tail,
            "esmfold_stderr_tail": stderr_tail,
            "real_esmfold_called": process_called,
            "full_monomer_gate_ready": False, "terminal_truth_ready": False,
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write_run(args.project_root, run_document)
        print(json.dumps({
            "status": "PASS", **{key: value for key, value in run_document.items()
                                    if key not in {"esmfold_stdout_tail", "esmfold_stderr_tail"}},
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (ESMFoldBatchError, OSError, TypeError, ValueError, KeyError, RuntimeError,
            subprocess.SubprocessError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
