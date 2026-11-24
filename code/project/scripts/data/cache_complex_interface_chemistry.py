#!/usr/bin/env python3
"""Cache observed chemistry for Stage 10AC validity-passing complexes."""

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
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


CONTRACT = "boltz2-validity-passing-interface-chemistry-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "complex_interface_chemistry"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterfaceChemistryError("content-addressed interface-chemistry collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-passing-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact,
            "boltz2-complex-interface-evidence-collection-v1",
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, "boltz2-complex-validity-gate-collection-v1",
        )
        if gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or gate.get("target_id") != interface.get("target_id"):
            raise InterfaceChemistryError("validity gate and interface evidence provenance differ")
        keys = tuple(sorted(str(value) for value in gate.get("eligible_runtime_request_keys", [])))
        if len(keys) != int(gate.get("validity_pass_count", -1)) or len(set(keys)) != len(keys):
            raise InterfaceChemistryError("validity-passing request inventory differs")
        if args.expected_passing_count > 0 and len(keys) != args.expected_passing_count:
            raise InterfaceChemistryError("validity-passing count differs from expectation")
        if int(gate.get("mcts_backup_count", -1)) != 0 \
                or int(gate.get("rl_replay_record_count", -1)) != 0:
            raise InterfaceChemistryError("validity gate unexpectedly contains learning state")
        source_by_key = {str(value["runtime_request_key"]): value for value in interface["results"]}
        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.target_manifest, patch_path=args.target_patch,
        )
        if target.target_id != gate["target_id"] \
                or target.patch.patch_fingerprint != gate["target_patch_fingerprint"]:
            raise InterfaceChemistryError("target registry differs from validity gate")
        patch_labels = tuple(value.label() for value in target.patch.residues)
        store, config = Boltz2EvidenceStore(args.project_root), InterfaceChemistryConfig()
        results = []
        for key in keys:
            source = source_by_key.get(key)
            record = store.load(key)
            if source is None or record is None:
                raise InterfaceChemistryError(f"passing complex evidence is missing: {key}")
            structure = store.structure_root / f"{key}.cif"
            chemistry = evaluate_interface_chemistry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            if chemistry["contact_residue_pair_count"] != source["geometry"]["contact_residue_pair_count"]:
                raise InterfaceChemistryError("chemistry and Stage 10AB contact inventories differ")
            results.append({
                "runtime_request_key": key,
                "root_ids": source["root_ids"],
                "binder_sequence": source["binder_sequence"],
                "structure_sha256": source["structure_sha256"],
                "confidence_summary": source["confidence_summary"],
                "geometry_fingerprint": source["geometry"]["geometry_fingerprint"],
                "chemistry": chemistry,
            })
        support = [value["chemistry"]["chemical_support_fraction"] for value in results]
        patch_coverage = [value["chemistry"]["target_patch_chemical_coverage"] for value in results]
        kinds = Counter(
            kind for value in results for kind, count in value["chemistry"]["interaction_kind_counts"].items()
            for _ in range(int(count))
        )
        document = {
            "contract": CONTRACT,
            "target_id": target.target_id,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "chemistry_config_fingerprint": config.fingerprint,
            "candidate_count": len(results),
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
            "anchor_realization_status": "PENDING_PREDICTED_COMPLEX_TO_DESIGN_ANCHOR_RECONCILIATION",
            "terminal_reward_status": "PENDING_ANCHOR_RECONCILIATION_AND_METRIC_MAPPING",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "interaction_kind_counts": document["interaction_kind_counts"],
            "chemical_support_fraction_minimum": document["chemical_support_fraction_minimum"],
            "chemical_support_fraction_median": document["chemical_support_fraction_median"],
            "chemical_support_fraction_maximum": document["chemical_support_fraction_maximum"],
            "target_patch_chemical_coverage_minimum": document["target_patch_chemical_coverage_minimum"],
            "target_patch_chemical_coverage_median": document["target_patch_chemical_coverage_median"],
            "target_patch_chemical_coverage_maximum": document["target_patch_chemical_coverage_maximum"],
            "observed_interface_chemistry_status": "COMPLETE",
            "anchor_realization_status": document["anchor_realization_status"],
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (InterfaceChemistryError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
