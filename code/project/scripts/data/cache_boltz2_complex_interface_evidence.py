#!/usr/bin/env python3
"""Validate a complete Boltz2 batch and cache observe-only interface geometry."""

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
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


CONTRACT = "boltz2-complex-interface-evidence-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "boltz2_complex_interface_evidence"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ComplexInterfaceError("content-addressed interface evidence collision")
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
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        run_path, run = load_content_addressed(
            args.boltz_run_artifact, "boltz2-complex-batch-run-v1",
        )
        total = int(run["total_workplan_task_count"])
        selected = int(run["selected_task_count"])
        verified = int(run["verified_record_count"])
        if run.get("execution_scope") != "FULL" \
                or run.get("complex_prediction_stage_status") != "COMPLETE" \
                or selected != total or verified != total:
            raise ComplexInterfaceError("Boltz2 full batch is incomplete")
        if args.expected_record_count > 0 and total != args.expected_record_count:
            raise ComplexInterfaceError("Boltz2 record count differs from the expected inventory")
        if int(run.get("mcts_backup_count", -1)) != 0 \
                or int(run.get("rl_replay_record_count", -1)) != 0:
            raise ComplexInterfaceError("Boltz run unexpectedly contains learning state")

        target = TargetRegistryLoader(
            ProjectPaths.from_project_root(args.project_root)
        ).load(manifest_path=args.target_manifest, patch_path=args.target_patch)
        if target.target_id != run.get("target_id"):
            raise ComplexInterfaceError("Boltz run target differs from target registry")
        patch_labels = tuple(value.label() for value in target.patch.residues)
        store = Boltz2EvidenceStore(args.project_root)
        config = InterfaceGeometryConfig()
        results = []
        keys = tuple(sorted(str(value) for value in run.get("runtime_request_keys", [])))
        if len(keys) != total or len(set(keys)) != total:
            raise ComplexInterfaceError("Boltz runtime-request inventory is incomplete or duplicated")
        for key in keys:
            record = store.load(key)
            if record is None:
                raise ComplexInterfaceError(f"Boltz evidence record is missing: {key}")
            if record.get("target_id") != target.target_id \
                    or record.get("receptor_sha256") != target.receptor.sha256 \
                    or record.get("prediction_status") != "COMPLETE" \
                    or not record.get("real_model_called"):
                raise ComplexInterfaceError("Boltz evidence target, receptor, or completion state differs")
            structure = store.structure_root / f"{key}.cif"
            if sha256_file(structure) != record.get("structure_sha256"):
                raise ComplexInterfaceError("Boltz structure hash differs during interface evaluation")
            geometry = evaluate_interface_geometry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            results.append({
                "runtime_request_key": key,
                "base_request_cache_key": record["base_request_cache_key"],
                "root_ids": sorted(str(value) for value in record["root_ids"]),
                "binder_sequence": record["binder_sequence"],
                "binder_sequence_length": int(record["binder_sequence_length"]),
                "structure_sha256": record["structure_sha256"],
                "confidence_sha256": record["confidence_sha256"],
                "confidence_summary": record["confidence_summary"],
                "geometry": geometry,
            })

        contacts = [int(value["geometry"]["contact_residue_pair_count"]) for value in results]
        coverage = [float(value["geometry"]["target_patch_coverage"]) for value in results]
        clashes = [int(value["geometry"]["severe_inter_chain_clash_atom_pair_count"]) for value in results]
        confidence = [float(value["confidence_summary"]["confidence_score"]) for value in results]
        contact_min, contact_median, contact_max = _summary(contacts)
        coverage_min, coverage_median, coverage_max = _summary(coverage)
        confidence_min, confidence_median, confidence_max = _summary(confidence)
        document = {
            "contract": CONTRACT,
            "target_id": target.target_id,
            "source_boltz_run_sha256": run_path.stem,
            "source_boltz_workplan_sha256": run["boltz2_workplan_sha256"],
            "runtime_policy_fingerprint": run["runtime_policy_fingerprint"],
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "receptor_sha256": target.receptor.sha256,
            "geometry_config_fingerprint": config.fingerprint,
            "record_count": len(results),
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
            "record_with_severe_inter_chain_clash_count": sum(value > 0 for value in clashes),
            "complex_interface_geometry_status": "COMPLETE",
            "metric_semantics": "OBSERVED_GEOMETRY_AND_NATIVE_CONFIDENCE_NOT_AFFINITY",
            "terminal_reward_status": "PENDING_METRIC_MAPPING_AND_THRESHOLD_FREEZE",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "record_count": document["record_count"],
            "contact_residue_pair_count_minimum": contact_min,
            "contact_residue_pair_count_median": contact_median,
            "contact_residue_pair_count_maximum": contact_max,
            "target_patch_coverage_minimum": coverage_min,
            "target_patch_coverage_median": coverage_median,
            "target_patch_coverage_maximum": coverage_max,
            "confidence_score_minimum": confidence_min,
            "confidence_score_median": confidence_median,
            "confidence_score_maximum": confidence_max,
            "record_with_severe_inter_chain_clash_count": document["record_with_severe_inter_chain_clash_count"],
            "complex_interface_geometry_status": "COMPLETE",
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ComplexInterfaceError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
