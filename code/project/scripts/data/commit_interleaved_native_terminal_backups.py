#!/usr/bin/env python3
"""Restore real wave trees, commit terminal truths exactly once, and persist snapshots."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.gpu3_wave_runtime import INTERLEAVED_WAVE_ARTIFACT_CONTRACT
from foldbindrl.mcts.interleaved_canary_workplan import INTERLEAVED_CANARY_WORKPLAN_CONTRACT
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
    InterleavedNativeBackupCommitError,
    commit_terminal_evaluations,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree, snapshot_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


TERMINAL_EVALUATION_CONTRACT = "mcts-portfolio-terminal-evaluation-v1"
BACKED_ROOT_COMMIT_CONTRACT = "interleaved-native-terminal-backup-commit-v1"
EXPANDED_ROOT_WORKPLAN_CONTRACT = "expanded-interleaved-root-workplan-v1"


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedNativeBackupCommitError("content-addressed backup collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedNativeBackupCommitError("written backup artifact hash differs")
    return output, digest


def _load_supported_workplan(path: Path):
    source = path.resolve()
    if not source.is_file():
        raise InterleavedNativeBackupCommitError("search workplan is absent")
    try:
        value = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedNativeBackupCommitError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(value.get("contract", ""))
    if contract not in {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        EXPANDED_ROOT_WORKPLAN_CONTRACT,
    }:
        raise InterleavedNativeBackupCommitError("search workplan contract is unsupported")
    return load_content_addressed(source, contract)


def _load_snapshot(record, project: Path):
    path = Path(str(record.get("cache_path", ""))).resolve()
    expected = str(record.get("artifact_sha256", ""))
    root = (project / "cache" / "interleaved_mcts_tree_snapshots").resolve()
    if path != root / f"{expected}.json" or not path.is_file() \
            or sha256_file(path) != expected:
        raise InterleavedNativeBackupCommitError("input tree snapshot binding differs")
    loaded_path, document = load_content_addressed(
        path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
    )
    if loaded_path.stem != expected \
            or document.get("snapshot_fingerprint") != record.get("snapshot_fingerprint") \
            or document.get("root_id") != record.get("root_id"):
        raise InterleavedNativeBackupCommitError("input snapshot manifest differs")
    return path, document


def _task_inventory(
    *,
    workplan,
    backed_workplan,
    backed_commit,
    wave_root_ids: set[str],
    wave_target_id: str,
    wave_checkpoint_sha256: str,
    backed_workplan_sha256: str | None,
):
    tasks = workplan.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise InterleavedNativeBackupCommitError("search workplan task inventory is absent")
    primary = {str(value["root_id"]): value for value in tasks}
    if len(primary) != len(tasks):
        raise InterleavedNativeBackupCommitError("search workplan root identity is duplicated")

    if backed_workplan is None and backed_commit is None:
        if set(primary) != wave_root_ids:
            raise InterleavedNativeBackupCommitError("workplan task inventory does not cover wave")
        return primary, set()

    if backed_workplan is None or backed_commit is None:
        raise InterleavedNativeBackupCommitError(
            "backed-root workplan and commit must be provided together"
        )
    if backed_workplan.get("contract") != INTERLEAVED_CANARY_WORKPLAN_CONTRACT:
        raise InterleavedNativeBackupCommitError("backed-root workplan contract differs")
    if backed_commit.get("contract") != BACKED_ROOT_COMMIT_CONTRACT \
            or backed_commit.get("exactly_once_backup_status") != "COMPLETE" \
            or backed_commit.get("next_wave_status") != "READY":
        raise InterleavedNativeBackupCommitError("backed-root commit is incomplete")
    if str(backed_workplan.get("target_id")) != wave_target_id \
            or str(backed_commit.get("target_id")) != wave_target_id:
        raise InterleavedNativeBackupCommitError("backed-root target identity differs")
    if str(backed_commit.get("checkpoint_sha256")) != wave_checkpoint_sha256:
        raise InterleavedNativeBackupCommitError("backed-root checkpoint identity differs")
    if backed_commit.get("source_search_workplan_sha256") != backed_workplan_sha256:
        raise InterleavedNativeBackupCommitError("backed-root workplan provenance differs")

    output_rows = backed_commit.get("output_tree_snapshots")
    if not isinstance(output_rows, list) or not output_rows:
        raise InterleavedNativeBackupCommitError("backed-root snapshot inventory is absent")
    backed_rows = {str(value["root_id"]): value for value in output_rows}
    if len(backed_rows) != len(output_rows):
        raise InterleavedNativeBackupCommitError("backed-root identity is duplicated")

    source_tasks = backed_workplan.get("tasks")
    if not isinstance(source_tasks, list) or not source_tasks:
        raise InterleavedNativeBackupCommitError("backed-root task inventory is absent")
    source_by_root = {str(value["root_id"]): value for value in source_tasks}
    if len(source_by_root) != len(source_tasks):
        raise InterleavedNativeBackupCommitError("backed-root task identity is duplicated")
    if not set(backed_rows) <= set(source_by_root):
        raise InterleavedNativeBackupCommitError("backed-root task runtime is absent")

    backed = {root_id: source_by_root[root_id] for root_id in backed_rows}
    if set(primary) & set(backed):
        raise InterleavedNativeBackupCommitError("primary and backed-root task authorities overlap")
    merged = {**primary, **backed}
    if set(merged) != wave_root_ids:
        raise InterleavedNativeBackupCommitError("merged task authority does not cover wave")
    return merged, set(backed)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--wave-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--backed-root-workplan", type=Path)
    parser.add_argument("--backed-root-commit", type=Path)
    parser.add_argument("--terminal-evaluations", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--expected-event-count", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)

    try:
        project = args.project_root.resolve()
        wave_path, wave = load_content_addressed(
            args.wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = _load_supported_workplan(args.search_workplan)
        terminal_path, terminal = load_content_addressed(
            args.terminal_evaluations, TERMINAL_EVALUATION_CONTRACT,
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )

        backed_workplan_path = None
        backed_workplan = None
        backed_commit = None
        if args.backed_root_workplan is not None or args.backed_root_commit is not None:
            if args.backed_root_workplan is None or args.backed_root_commit is None:
                raise InterleavedNativeBackupCommitError(
                    "backed-root workplan and commit must be provided together"
                )
            backed_workplan_path, backed_workplan = load_content_addressed(
                args.backed_root_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
            )
            _, backed_commit = load_content_addressed(
                args.backed_root_commit, BACKED_ROOT_COMMIT_CONTRACT,
            )

        if wave.get("target_id") != terminal.get("target_id") \
                or wave.get("target_id") != workplan.get("target_id") \
                or wave.get("search_workplan_sha256") != workplan_path.stem \
                or terminal.get("source_search_run_sha256") != wave_path.stem:
            raise InterleavedNativeBackupCommitError("wave/terminal provenance differs")
        wave_index = wave.get("wave_index")
        if isinstance(wave_index, bool) or not isinstance(wave_index, int) or wave_index < 0:
            raise InterleavedNativeBackupCommitError("wave index is invalid")

        records = wave.get("tree_snapshot_artifacts")
        if not isinstance(records, list) or not records \
                or len(records) != int(wave.get("root_count", -1)):
            raise InterleavedNativeBackupCommitError("wave snapshot inventory differs")
        wave_root_ids = {str(value["root_id"]) for value in records}
        if len(wave_root_ids) != len(records):
            raise InterleavedNativeBackupCommitError("wave snapshot root identity is duplicated")

        task_by_root, backed_root_ids = _task_inventory(
            workplan=workplan,
            backed_workplan=backed_workplan,
            backed_commit=backed_commit,
            wave_root_ids=wave_root_ids,
            wave_target_id=str(wave["target_id"]),
            wave_checkpoint_sha256=str(wave["checkpoint_sha256"]),
            backed_workplan_sha256=(
                None if backed_workplan_path is None else backed_workplan_path.stem
            ),
        )

        root_rows = roots.get("roots")
        if not isinstance(root_rows, list) or not root_rows:
            raise InterleavedNativeBackupCommitError("packing root inventory is absent")
        root_by_id = {str(value["root_id"]): value for value in root_rows}
        if len(root_by_id) != len(root_rows) or not wave_root_ids <= set(root_by_id):
            raise InterleavedNativeBackupCommitError("packing root runtime is incomplete")

        context_rows = verified.get("contexts")
        if not isinstance(context_rows, list) or not context_rows:
            raise InterleavedNativeBackupCommitError("verified context inventory is absent")
        context_by_id = {str(value["context_id"]): value for value in context_rows}
        if len(context_by_id) != len(context_rows):
            raise InterleavedNativeBackupCommitError("verified context identity is duplicated")
        required_context_ids = {
            str(task_by_root[root_id]["context_id"]) for root_id in wave_root_ids
        }
        if not required_context_ids <= set(context_by_id):
            raise InterleavedNativeBackupCommitError("verified context runtime is incomplete")

        backed_snapshot_by_root = {}
        if backed_commit is not None:
            backed_snapshot_by_root = {
                str(value["root_id"]): value
                for value in backed_commit["output_tree_snapshots"]
            }

        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            ),
        )
        provider = PersistentOnDemandPackingProvider(
            raw_provider, cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = {}
        input_records = []
        for record in sorted(records, key=lambda value: str(value["root_id"])):
            input_path, document = _load_snapshot(record, project)
            root_id = str(document["root_id"])
            task = task_by_root.get(root_id)
            root_record = root_by_id.get(root_id)
            if task is None or root_record is None:
                raise InterleavedNativeBackupCommitError("snapshot root runtime is absent")
            context_id = str(task["context_id"])
            context = context_by_id.get(context_id)
            if context is None:
                raise InterleavedNativeBackupCommitError("snapshot context runtime is absent")

            if root_id in backed_root_ids:
                backed_row = backed_snapshot_by_root[root_id]
                expected_events = set(backed_row.get("applied_terminal_event_ids", ()))
                observed_events = set(document.get("applied_terminal_event_ids", ()))
                if int(document["counters"]["native_terminal_backup_count"]) \
                        < int(backed_row.get("native_terminal_backup_count", -1)) \
                        or not expected_events <= observed_events:
                    raise InterleavedNativeBackupCommitError(
                        "backed-root native terminal state was not preserved"
                    )

            tree = restore_tree(
                document, task=task, root_record=root_record,
                verified_context=context,
                expected_search_workplan_sha256=workplan_path.stem,
                expected_checkpoint_sha256=str(wave["checkpoint_sha256"]),
                packing_provider=provider,
                static_geometry=resolver.resolve(context_id),
            )
            trees[root_id] = tree
            input_records.append({
                "root_id": root_id, "artifact_sha256": input_path.stem,
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            })

        commands, native_receipt = commit_terminal_evaluations(
            trees, terminal, terminal_evaluation_sha256=terminal_path.stem,
        )
        event_root_count = len({value.event.root_id for value in commands})
        continuous_reward_event_count = sum(
            value.event.terminal_status == "PASS_REWARD_READY" for value in commands
        )
        negative_hard_gate_event_count = len(commands) - continuous_reward_event_count
        if len(commands) != args.expected_event_count \
                or int(native_receipt.get("root_count", -1)) != event_root_count \
                or int(native_receipt.get("terminal_event_count", -1)) != len(commands) \
                or int(native_receipt.get("continuous_reward_event_count", -1)) \
                    != continuous_reward_event_count \
                or int(native_receipt.get("negative_hard_gate_event_count", -1)) \
                    != negative_hard_gate_event_count:
            raise InterleavedNativeBackupCommitError("native backup receipt differs")

        output_records = []
        for root_id in sorted(trees):
            tree = trees[root_id]
            document = snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )
            output_path = output_sha = None
            if args.write:
                output_path, output_sha = _write(
                    project / "cache" / "interleaved_mcts_tree_snapshots", document,
                )
            output_records.append({
                "root_id": root_id, "artifact_sha256": output_sha,
                "cache_path": None if output_path is None else str(output_path),
                "snapshot_fingerprint": document["snapshot_fingerprint"],
                "root_visits": tree.root.visits,
                "root_value_sum": tree.root.value_sum,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
                "applied_terminal_event_ids": sorted(tree.applied_terminal_event_ids),
            })

        fingerprints_before_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        duplicate_rejected = False
        try:
            from foldbindrl.mcts.multi_root_native_terminal import (
                apply_multi_root_native_terminal_microbatch,
            )
            apply_multi_root_native_terminal_microbatch(trees, commands)
        except ValueError:
            duplicate_rejected = True
        fingerprints_after_retry = {
            root_id: snapshot_tree(
                tree=tree, target_id=str(wave["target_id"]),
                cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
                wave_index=int(wave["wave_index"]),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=str(wave["checkpoint_sha256"]),
            )["snapshot_fingerprint"] for root_id, tree in trees.items()
        }
        if not duplicate_rejected or fingerprints_before_retry != fingerprints_after_retry:
            raise InterleavedNativeBackupCommitError("exactly-once duplicate guard differs")

        core = {
            "contract": INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
            "target_id": wave["target_id"], "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"], "wave_index": wave["wave_index"],
            "checkpoint_sha256": wave["checkpoint_sha256"],
            "source_wave_manifest_sha256": wave_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_terminal_evaluation_sha256": terminal_path.stem,
            "source_packing_roots_sha256": roots_path.stem,
            "root_count": len(trees), "terminal_event_count": len(commands),
            "continuous_reward_event_count": continuous_reward_event_count,
            "negative_hard_gate_event_count": negative_hard_gate_event_count,
            "input_tree_snapshots": input_records,
            "output_tree_snapshots": output_records,
            "event_ids": sorted(value.event.event_id for value in commands),
            "command_fingerprints": sorted(value.command_fingerprint for value in commands),
            "native_receipt": native_receipt,
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "cross_root_partial_commit_prevented": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
        }
        receipt_path = receipt_sha = None
        if args.write:
            receipt_path, receipt_sha = _write(
                project / "cache" / "interleaved_native_terminal_backup_commits", core,
            )
        print(json.dumps({
            "status": "PASS", "target_id": core["target_id"],
            "root_count": core["root_count"],
            "updated_root_count": event_root_count,
            "backed_root_task_count": len(backed_root_ids),
            "terminal_event_count": core["terminal_event_count"],
            "continuous_reward_event_count": core["continuous_reward_event_count"],
            "negative_hard_gate_event_count": core["negative_hard_gate_event_count"],
            "native_terminal_backup_count": sum(
                int(value["native_terminal_backup_count"]) for value in output_records
            ),
            "updated_tree_snapshot_count": len(output_records),
            "root_visit_delta_total": sum(
                int(after["root_visits"]) - int(before["root_visits"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "root_value_sum_delta_total": sum(
                float(after["root_value_sum"]) - float(before["root_value_sum"])
                for before, after in zip(input_records, output_records, strict=True)
            ),
            "exactly_once_backup_status": "COMPLETE",
            "duplicate_retry_rejected": True,
            "same_run_q_visit_update_status": "COMPLETE",
            "next_wave_status": "READY",
            "model_and_checkpoint_unchanged": True,
            "artifact_sha256": receipt_sha,
            "cache_path": None if receipt_path is None else str(receipt_path),
            "output_tree_snapshots": output_records,
            "roundtrip_verified": bool(
                receipt_path and receipt_sha and sha256_file(receipt_path) == receipt_sha
            ),
        }, sort_keys=True))
        return 0
    except (ValueError, KeyError, OSError, TypeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
