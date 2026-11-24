#!/usr/bin/env python3
"""Build the 29-request provider-neutral Boltz2 workplan after monomer gating."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from Bio.Data.PDBData import protein_letters_3to1

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.workers.boltz2_complex import (
    Boltz2ComplexError,
    Boltz2ComplexWorkplanStore,
    build_boltz2_complex_workplan,
)


def _chain_sequence(loaded, chain_id: str) -> str:
    if chain_id not in loaded.first_model:
        raise Boltz2ComplexError(f"normalized receptor chain is absent: {chain_id}")
    values = []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip():
            continue
        value = protein_letters_3to1.get(str(residue.resname).strip().upper())
        if value is None:
            raise Boltz2ComplexError(f"unsupported receptor residue: {residue.resname}")
        values.append(value)
    if not values:
        raise Boltz2ComplexError("normalized receptor sequence is empty")
    return "".join(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        gate_path, gate = load_content_addressed(
            args.monomer_gate_artifact, "production-scaffold-conditioned-monomer-gate-v1",
        )
        terminal_path, terminal = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        manifest_bytes = args.target_manifest.resolve().read_bytes()
        if sha256_file(args.target_manifest) != terminal.get("target_manifest_sha256"):
            raise Boltz2ComplexError("target manifest differs from terminal workplan")
        manifest = json.loads(manifest_bytes)
        normalized = manifest["normalized_receptor"]
        resources = args.project_root.resolve() / "resources"
        receptor = (resources / str(normalized["path"])).resolve()
        if not receptor.is_relative_to(resources):
            raise Boltz2ComplexError("normalized receptor path escapes resources")
        sequence = _chain_sequence(StructureLoader().load(receptor), str(normalized["chain_id"]))
        document = build_boltz2_complex_workplan(
            monomer_gate=gate,
            monomer_gate_sha256=gate_path.stem,
            terminal_workplan=terminal,
            terminal_workplan_sha256=terminal_path.stem,
            receptor_path=receptor,
            receptor_sha256=str(normalized["sha256"]),
            receptor_chain_id=str(normalized["chain_id"]),
            receptor_sequence=sequence,
        )
        cache_path = artifact_sha = None
        verified = False
        if args.write:
            cache_path, artifact_sha, verified = Boltz2ComplexWorkplanStore(
                args.project_root
            ).write(document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "task_count": document["task_count"],
            "eligible_root_count": document["eligible_root_count"],
            "receptor_sequence_length": len(sequence),
            "provider_id": document["provider_id"],
            "model_version": document["model_version"],
            "input_schema_status": document["input_schema_status"],
            "execution_status": document["execution_status"],
            "real_boltz_called": False,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": verified,
        }, sort_keys=True))
        return 0
    except (Boltz2ComplexError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
