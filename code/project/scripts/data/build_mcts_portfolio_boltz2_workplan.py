#!/usr/bin/env python3
"""Build an offline Boltz2 workplan for passed MCTS portfolio candidates."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.mcts.portfolio_boltz2_workplan import (
    MCTSPortfolioBoltz2WorkplanError,
    build_mcts_portfolio_boltz2_workplan,
)
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.workers.boltz2_complex import Boltz2ComplexWorkplanStore


def _chain_sequence(loaded, chain_id: str) -> str:
    if chain_id not in loaded.first_model:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor chain is absent")
    values = []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip():
            continue
        value = protein_letters_3to1.get(str(residue.resname).strip().upper())
        if value is None:
            raise MCTSPortfolioBoltz2WorkplanError("normalized receptor has unsupported residue")
        values.append(value)
    if not values:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor sequence is empty")
    return "".join(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--metric-source-workplan", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        gate_path, gate = load_content_addressed(
            args.monomer_gate_artifact, MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT,
        )
        metric_path, metric_source = load_content_addressed(
            args.metric_source_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        manifest = json.loads(args.target_manifest.resolve().read_bytes())
        normalized = manifest["normalized_receptor"]
        resources = args.project_root.resolve() / "resources"
        receptor = (resources / str(normalized["path"])).resolve()
        if not receptor.is_relative_to(resources):
            raise MCTSPortfolioBoltz2WorkplanError("normalized receptor path escapes resources")
        sequence = _chain_sequence(StructureLoader().load(receptor), str(normalized["chain_id"]))
        document = build_mcts_portfolio_boltz2_workplan(
            gate=gate, gate_sha256=gate_path.stem,
            metric_source=metric_source, metric_source_sha256=metric_path.stem,
            receptor_path=receptor, receptor_sha256=str(normalized["sha256"]),
            receptor_chain_id=str(normalized["chain_id"]), receptor_sequence=sequence,
        )
        if args.expected_candidate_count \
                and document["eligible_candidate_count"] != args.expected_candidate_count:
            raise MCTSPortfolioBoltz2WorkplanError("eligible candidate count differs from expectation")
        cache_path = artifact_sha = None
        verified = False
        if args.write:
            cache_path, artifact_sha, verified = Boltz2ComplexWorkplanStore(
                args.project_root,
            ).write(document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "eligible_candidate_count": document["eligible_candidate_count"],
            "eligible_root_count": document["eligible_root_count"],
            "task_count": document["task_count"],
            "sequence_deduplication_count": (
                document["eligible_candidate_count"] - document["task_count"]
            ),
            "receptor_sequence_length": len(sequence),
            "input_schema_status": document["input_schema_status"],
            "execution_status": "PENDING_GPU3_OFFLINE_BOLTZ2",
            "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": verified,
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except (MCTSPortfolioBoltz2WorkplanError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"reason": str(error), "status": "FAIL"}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
