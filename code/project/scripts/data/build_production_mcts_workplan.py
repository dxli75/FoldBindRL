#!/usr/bin/env python3
"""Bind audited value inference, packing roots and terminal truth into search tasks."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.production_workplan import (
    ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
    BOOTSTRAP_AUDIT_CONTRACT,
    PACKING_ROOT_CONTRACT,
    PRODUCTION_MCTS_WORKPLAN_CONTRACT,
    TERMINAL_LEDGER_CONTRACT,
    ProductionMCTSWorkplanError,
    ProductionSearchConfig,
    build_production_mcts_workplan,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "production_mcts_workplans"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ProductionMCTSWorkplanError("content-addressed MCTS workplan collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--provider-audit", required=True, type=Path)
    parser.add_argument("--terminal-truth-ledger", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--simulations-per-root", type=int, default=256)
    parser.add_argument("--maximum-branching", type=int, default=16)
    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument(
        "--root-dirichlet-enabled",
        choices=("true", "false"),
        default="false",
    )
    parser.add_argument("--root-dirichlet-alpha", type=float, default=0.3)
    parser.add_argument("--root-dirichlet-epsilon", type=float, default=0.25)
    parser.add_argument("--root-dirichlet-seed", type=int, default=20260812)
    parser.add_argument("--inference-batch-size", type=int, default=32)
    parser.add_argument("--maximum-pending-terminal-requests-per-root", type=int, default=8)
    parser.add_argument("--physical-gpu-id", type=int, default=3)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        requested_audit = args.provider_audit.resolve()
        if not requested_audit.is_file() or requested_audit.suffix != ".json" \
                or sha256_file(requested_audit) != requested_audit.stem:
            raise ProductionMCTSWorkplanError("provider audit is missing or not content-addressed")
        audit = json.loads(requested_audit.read_text(encoding="utf-8"))
        if audit.get("contract") not in {
            BOOTSTRAP_AUDIT_CONTRACT, ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
        }:
            raise ProductionMCTSWorkplanError("provider audit contract is unsupported")
        audit_path = requested_audit
        ledger_path, ledger = load_content_addressed(args.terminal_truth_ledger, TERMINAL_LEDGER_CONTRACT)
        roots_path, roots = load_content_addressed(args.packing_root_artifact, PACKING_ROOT_CONTRACT)
        relative = audit.get("checkpoint_relative_path")
        checkpoint = (
            (args.project_root.resolve() / str(relative)).resolve()
            if relative
            else args.project_root.resolve() / "checkpoints" / "value_warm_start" / f"{audit['checkpoint_sha256']}.pt"
        )
        try:
            checkpoint.relative_to(args.project_root.resolve())
        except ValueError as error:
            raise ProductionMCTSWorkplanError("audited checkpoint escapes project root") from error
        if not checkpoint.is_file() or sha256_file(checkpoint) != audit["checkpoint_sha256"]:
            raise ProductionMCTSWorkplanError("audited checkpoint is missing or changed")
        config = ProductionSearchConfig(
            simulations_per_root=args.simulations_per_root,
            maximum_branching=args.maximum_branching,
            c_puct=args.c_puct,
            root_dirichlet_enabled=(args.root_dirichlet_enabled == "true"),
            root_dirichlet_alpha=args.root_dirichlet_alpha,
            root_dirichlet_epsilon=args.root_dirichlet_epsilon,
            root_dirichlet_seed=args.root_dirichlet_seed,
            inference_batch_size=args.inference_batch_size,
            maximum_pending_terminal_requests_per_root=args.maximum_pending_terminal_requests_per_root,
            physical_gpu_id=args.physical_gpu_id,
        )
        document = build_production_mcts_workplan(
            provider_audit=audit,
            provider_audit_sha256=audit_path.stem,
            terminal_ledger=ledger,
            terminal_ledger_sha256=ledger_path.stem,
            packing_roots=roots,
            packing_roots_sha256=roots_path.stem,
            config=config,
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "task_count": document["task_count"],
            "root_count": document["root_count"],
            "context_count": document["context_count"],
            "scaffold_count": document["scaffold_count"],
            "planned_simulation_count": document["planned_simulation_count"],
            "checkpoint_sha256": document["checkpoint_sha256"],
            "workplan_status": "READY",
            "execution_status": "PENDING",
            "dynamic_packing_transition_status": "REQUIRED_BY_EXECUTOR",
            "novel_terminal_structure_evaluation_status": "REQUIRED_BY_EXECUTOR",
            "native_terminal_tree_backup_count": 0,
            "policy_supervision_record_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ProductionMCTSWorkplanError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
