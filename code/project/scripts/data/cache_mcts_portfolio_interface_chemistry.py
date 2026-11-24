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
        support_summary = {
            "minimum": min(support) if support else None,
            "median": statistics.median(support) if support else None,
            "maximum": max(support) if support else None,
        }
        patch_coverage_summary = {
            "minimum": min(patch_coverage) if patch_coverage else None,
            "median": statistics.median(patch_coverage) if patch_coverage else None,
            "maximum": max(patch_coverage) if patch_coverage else None,
        }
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
            "chemical_support_fraction_minimum": support_summary["minimum"],
            "chemical_support_fraction_median": support_summary["median"],
            "chemical_support_fraction_maximum": support_summary["maximum"],
            "target_patch_chemical_coverage_minimum": patch_coverage_summary["minimum"],
            "target_patch_chemical_coverage_median": patch_coverage_summary["median"],
            "target_patch_chemical_coverage_maximum": patch_coverage_summary["maximum"],
            "observed_interface_chemistry_status": (
                "COMPLETE" if results else "COMPLETE_EMPTY_VALIDITY_PASS_SET"
            ),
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
            "observed_interface_chemistry_status": document["observed_interface_chemistry_status"],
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
