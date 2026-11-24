#!/usr/bin/env python3
"""Build the real Stage 120F21 expanded interleaved-root workplan."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile

from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    build_expanded_interleaved_root_workplan,
)
from foldbindrl.context.generalized_multi_scaffold import load_content_addressed


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    path = root / f"{digest}.json"
    if path.exists():
        if path.read_bytes() != payload:
            raise ValueError("expanded workplan content-addressed collision")
    else:
        handle, temporary = tempfile.mkstemp(prefix=".tmp.", dir=root)
        try:
            with os.fdopen(handle, "wb") as stream:
                stream.write(payload); stream.flush(); os.fsync(stream.fileno())
            os.replace(temporary, path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
    return path, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--packing-roots", required=True, type=Path)
    parser.add_argument("--terminal-truth", required=True, type=Path)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--wave0-manifest", required=True, type=Path)
    parser.add_argument("--source-workplan", required=True, type=Path)
    parser.add_argument("--active-pointer", required=True, type=Path)
    parser.add_argument("--task-limit", default=8, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        roots_path, roots = load_content_addressed(
            args.packing_roots, "packing-bound-mcts-seed-root-collection-v1"
        )
        truth_path, truth = load_content_addressed(
            args.terminal_truth, "terminal-truth-value-label-ledger-v1"
        )
        commit_path, commit = load_content_addressed(
            args.backup_commit, "interleaved-native-terminal-backup-commit-v1"
        )
        wave_path, wave = load_content_addressed(
            args.wave0_manifest, "content-addressed-interleaved-wave-artifact-v1"
        )
        workplan_path, source_workplan = load_content_addressed(
            args.source_workplan, "interleaved-mcts-canary-workplan-v1"
        )
        ledger_path, _ = load_content_addressed(
            Path(str(wave["terminal_candidate_ledger_cache_path"])),
            "interleaved-terminal-candidate-ledger-v1",
        )
        active = json.loads(args.active_pointer.read_text(encoding="utf-8"))
        if active.get("status") != "ACTIVE" or active.get("target_id") != "pdl1_generic_v1":
            raise ValueError("active model pointer differs")
        document = dict(build_expanded_interleaved_root_workplan(
            target_id="pdl1_generic_v1",
            checkpoint_sha256=str(active["checkpoint_sha256"]),
            packing_roots=roots, packing_roots_sha256=roots_path.stem,
            terminal_truth=truth, terminal_truth_sha256=truth_path.stem,
            backup_commit=commit, backup_commit_sha256=commit_path.stem,
            wave0=wave, wave0_sha256=wave_path.stem,
            source_workplan=source_workplan,
            source_workplan_sha256=workplan_path.stem,
            candidate_ledger_sha256=ledger_path.stem,
            task_limit=args.task_limit,
        ))
        path = digest = None
        if args.write:
            path, digest = _write(
                project / "cache" / "interleaved_mcts_expanded_root_workplans",
                document,
            )
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "checkpoint_sha256": document["checkpoint_sha256"],
            "saturated_root_count": len(document["saturated_root_ids"]),
            "saturated_context_count": len(document["saturated_context_ids"]),
            "expanded_root_count": document["expanded_root_count"],
            "expanded_context_count": document["expanded_context_count"],
            "expanded_scaffold_count": document["expanded_scaffold_count"],
            "preserved_native_terminal_backup_count": (
                document["preserved_native_terminal_backup_count"]
            ),
            "candidate_ledger_reset": document["candidate_ledger_reset"],
            "reward_transfer_to_new_roots": document["reward_transfer_to_new_roots"],
            "selected_root_ids": [value["root_id"] for value in document["tasks"]],
            "selected_context_ids": sorted({
                value["context_id"] for value in document["tasks"]
            }),
            "artifact_sha256": digest,
            "cache_path": None if path is None else str(path),
            "roundtrip_verified": bool(
                path and digest and hashlib.sha256(path.read_bytes()).hexdigest() == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
