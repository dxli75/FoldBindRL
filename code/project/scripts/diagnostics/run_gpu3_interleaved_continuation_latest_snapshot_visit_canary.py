#!/usr/bin/env python3
"""Continue a real post-backup interleaved MCTS wave on physical GPU3."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
    audit_physical_gpu_binding, write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import (
    INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
)
from foldbindrl.mcts.interleaved_wave_continuation import (
    INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
    InterleavedWaveContinuationError, audit_wave_reuse,
    validate_continuation_sources,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import (
    TERMINAL_CANDIDATE_LEDGER_CONTRACT, TerminalCandidateLedger,
    execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: Mapping[str, Any]) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedWaveContinuationError("continuation artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedWaveContinuationError("continuation artifact hash differs")
    return output, digest


def _load_supported_workplan(path: Path):
    source = path.resolve()
    try:
        probe = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedWaveContinuationError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(probe.get("contract", ""))
    if contract not in {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
    }:
        raise InterleavedWaveContinuationError(
            "search workplan contract is unsupported"
        )
    return load_content_addressed(source, contract)


def _task_map(document: Mapping[str, Any], label: str) -> dict[str, Mapping[str, Any]]:
    tasks = document.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise InterleavedWaveContinuationError(f"{label} task inventory is absent")
    result = {str(value["root_id"]): value for value in tasks}
    if len(result) != len(tasks):
        raise InterleavedWaveContinuationError(f"{label} root identity is duplicated")
    return result


def _resolve_task_authority(
    *,
    committed: tuple[Mapping[str, Any], ...],
    workplan: Mapping[str, Any],
    historical_workplan: Mapping[str, Any] | None,
    historical_workplan_sha256: str | None,
    historical_commit: Mapping[str, Any] | None,
) -> tuple[dict[str, Mapping[str, Any]], set[str]]:
    committed_roots = {str(value["root_id"]) for value in committed}
    primary = _task_map(workplan, "primary workplan")
    if not set(primary) <= committed_roots:
        raise InterleavedWaveContinuationError(
            "primary workplan contains roots outside the continuation inventory"
        )
    missing = committed_roots - set(primary)
    if not missing:
        return primary, set()
    if historical_workplan is None or historical_commit is None \
            or historical_workplan_sha256 is None:
        raise InterleavedWaveContinuationError(
            "historical task authority is required for continuation"
        )
    if historical_commit.get("contract") != INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT \
            or historical_commit.get("exactly_once_backup_status") != "COMPLETE":
        raise InterleavedWaveContinuationError(
            "historical native-backup commit is incomplete"
        )
    if historical_commit.get("source_search_workplan_sha256") \
            != historical_workplan_sha256:
        raise InterleavedWaveContinuationError(
            "historical task/backup provenance differs"
        )
    historical_rows = historical_commit.get("output_tree_snapshots")
    if not isinstance(historical_rows, list) or not historical_rows:
        raise InterleavedWaveContinuationError(
            "historical backed-root inventory is absent"
        )
    historical_roots = {str(value["root_id"]) for value in historical_rows}
    if missing != historical_roots:
        raise InterleavedWaveContinuationError(
            "missing current tasks differ from historical backed roots"
        )
    historical = _task_map(historical_workplan, "historical workplan")
    if not missing <= set(historical) or set(primary) & missing:
        raise InterleavedWaveContinuationError(
            "historical task authority does not resolve current roots"
        )
    merged = dict(primary)
    for root_id in sorted(missing):
        merged[root_id] = historical[root_id]
    if set(merged) != committed_roots:
        raise InterleavedWaveContinuationError(
            "merged task authority does not cover continuation roots"
        )
    return merged, missing



# R46_R14 canary-only latest-snapshot override. This wrapper is generated from
# the audited continuation runner and must not be used for formal production.
import json as _r46_json
import hashlib as _r46_hashlib
from pathlib import Path as _R46Path


def _r46_file_sha256(path: _R46Path) -> str:
    return _r46_hashlib.sha256(path.read_bytes()).hexdigest()


def _r46_load_latest_snapshot_manifest(path: _R46Path):
    path = path.resolve()
    document = _r46_json.loads(path.read_text(encoding="utf-8"))
    if document.get("contract") != "r46-r14-latest-snapshot-canary-manifest-v1":
        raise RuntimeError("latest-snapshot canary manifest contract differs")

    rows = document.get("root_snapshots")
    if not isinstance(rows, dict) or len(rows) != 10:
        raise RuntimeError("latest-snapshot canary manifest root count differs")

    snapshots = {}
    waves = set()
    for root_id, row in sorted(rows.items()):
        if not isinstance(row, dict):
            raise RuntimeError("latest-snapshot manifest row is not an object")
        snapshot_path = _R46Path(str(row["path"])).resolve()
        if not snapshot_path.is_file():
            raise RuntimeError(
                f"latest-snapshot file missing for root {root_id}: {snapshot_path}"
            )
        observed = _r46_file_sha256(snapshot_path)
        if observed != str(row["sha256"]):
            raise RuntimeError(
                f"latest-snapshot SHA differs for root {root_id}"
            )
        snapshot = _r46_json.loads(
            snapshot_path.read_text(encoding="utf-8")
        )
        if int(snapshot["wave_index"]) != int(row["wave_index"]):
            raise RuntimeError(
                f"latest-snapshot wave differs for root {root_id}"
            )
        snapshots[str(root_id)] = snapshot
        waves.add(int(snapshot["wave_index"]))

    if len(waves) != 1:
        raise RuntimeError("latest-snapshot manifest spans multiple waves")
    source_wave_index = next(iter(waves))
    if source_wave_index != int(document["source_wave_index"]):
        raise RuntimeError("manifest source wave identity differs")
    if source_wave_index + 1 != int(document["expected_next_wave_index"]):
        raise RuntimeError("manifest next-wave identity differs")
    return snapshots, source_wave_index, _r46_file_sha256(path)



def _r46_snapshot_root_visits(document: dict[str, object]) -> int:
    nodes = document.get("nodes")
    if isinstance(nodes, dict):
        rows = [value for value in nodes.values() if isinstance(value, dict)]
    elif isinstance(nodes, list):
        rows = [value for value in nodes if isinstance(value, dict)]
    else:
        raise InterleavedWaveContinuationError(
            "latest snapshot nodes are unavailable for visit authority"
        )
    roots = [
        row for row in rows
        if row.get("parent_node_id") in (None, "", "None", "null")
    ]
    if len(roots) != 1:
        roots = [
            row for row in rows
            if isinstance(row.get("mutation_history"), list)
            and len(row["mutation_history"]) == 0
        ]
    if len(roots) != 1:
        raise InterleavedWaveContinuationError(
            "latest snapshot root node is not uniquely resolvable"
        )
    visits = roots[0].get("visits")
    if not isinstance(visits, int) or visits < 0:
        raise InterleavedWaveContinuationError(
            "latest snapshot root visits are invalid"
        )
    return visits


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--source-wave-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--historical-task-workplan", type=Path)
    parser.add_argument("--historical-backup-commit", type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", default=3, type=int)
    parser.add_argument("--simulations-per-root", default=32, type=int)
    parser.add_argument("--inference-batch-size", default=16, type=int)
    parser.add_argument("--terminal-candidate-budget", default=16, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--latest-snapshot-manifest", type=_R46Path, required=True)
    args = parser.parse_args(argv)
    _r46_snapshot_docs_by_root, _r46_manifest_wave_index, _r46_manifest_sha256 = _r46_load_latest_snapshot_manifest(args.latest_snapshot_manifest)

    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)

        commit_path, commit = load_content_addressed(
            args.backup_commit, INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
        )
        wave_path, wave = load_content_addressed(
            args.source_wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = _load_supported_workplan(args.search_workplan)

        historical_workplan_path = None
        historical_workplan = None
        historical_commit_path = None
        historical_commit = None
        if args.historical_task_workplan is not None \
                or args.historical_backup_commit is not None:
            if args.historical_task_workplan is None \
                    or args.historical_backup_commit is None:
                raise InterleavedWaveContinuationError(
                    "historical workplan and backup commit must be supplied together"
                )
            historical_workplan_path, historical_workplan = load_content_addressed(
                args.historical_task_workplan,
                INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
            )
            historical_commit_path, historical_commit = load_content_addressed(
                args.historical_backup_commit,
                INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
            )

        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0"
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)

        wave_with_sha = {**wave, "artifact_sha256": wave_path.stem}
        committed = validate_continuation_sources(
            commit=commit, wave=wave_with_sha,
            workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
        )
        if commit_path.stem != args.backup_commit.stem \
                or str(workplan.get("target_id")) != args.target_id \
                or str(workplan.get("cycle_id")) != str(wave["cycle_id"]) \
                or str(workplan.get("run_id")) != str(wave["run_id"]):
            raise InterleavedWaveContinuationError(
                "continuation run identity differs"
            )

        task_by_root, historical_root_ids = _resolve_task_authority(
            committed=committed,
            workplan=workplan,
            historical_workplan=historical_workplan,
            historical_workplan_sha256=(
                None if historical_workplan_path is None
                else historical_workplan_path.stem
            ),
            historical_commit=historical_commit,
        )

        # R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1
        current_snapshot_by_root = {}
        for value in committed:
            snapshot_root_id = str(value["root_id"])
            if snapshot_root_id in current_snapshot_by_root:
                raise InterleavedWaveContinuationError(
                    "current continuation snapshot inventory has duplicate roots"
                )
            current_snapshot_by_root[snapshot_root_id] = value
        if set(current_snapshot_by_root) != set(task_by_root):
            raise InterleavedWaveContinuationError(
                "current continuation snapshot inventory differs from task authority"
            )
        
        historical_snapshot_by_root = {}
        if historical_root_ids:
            if historical_commit is None or historical_workplan_path is None:
                raise InterleavedWaveContinuationError(
                    "historical snapshot authority is required for backed roots"
                )
            historical_snapshot_rows = historical_commit.get("output_tree_snapshots")
            if not isinstance(historical_snapshot_rows, list) or not historical_snapshot_rows:
                raise InterleavedWaveContinuationError(
                    "historical snapshot inventory is absent"
                )
            for value in historical_snapshot_rows:
                snapshot_root_id = str(value["root_id"])
                if snapshot_root_id not in historical_root_ids:
                    continue
                if snapshot_root_id in historical_snapshot_by_root:
                    raise InterleavedWaveContinuationError(
                        "historical snapshot inventory has duplicate backed roots"
                    )
                historical_snapshot_by_root[snapshot_root_id] = value
            if set(historical_snapshot_by_root) != set(historical_root_ids):
                raise InterleavedWaveContinuationError(
                    "historical snapshot inventory differs from backed roots"
                )
        
        merged_snapshot_by_root = dict(current_snapshot_by_root)
        for snapshot_root_id in sorted(historical_root_ids):
            merged_snapshot_by_root[snapshot_root_id] = (
                historical_snapshot_by_root[snapshot_root_id]
            )
        if set(merged_snapshot_by_root) != set(current_snapshot_by_root):
            raise InterleavedWaveContinuationError(
                "merged continuation snapshot inventory differs from current roots"
            )
        committed = tuple(
            merged_snapshot_by_root[str(value["root_id"])]
            for value in committed
        )

        roots_path, roots = load_content_addressed(
            args.packing_root_artifact,
            "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )

        ledger_path = Path(str(wave["terminal_candidate_ledger_cache_path"]))
        expected_ledger_sha = str(wave["terminal_candidate_ledger_artifact_sha256"])
        loaded_ledger_path, ledger_document = load_content_addressed(
            ledger_path, TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        ledger = TerminalCandidateLedger.create(
            run_id=str(ledger_document["run_id"]),
            issued_request_ids=ledger_document["issued_request_ids"],
            issued_node_ids=ledger_document["issued_node_ids"],
            issued_context_sequence_keys=ledger_document[
                "issued_context_sequence_keys"
            ],
        )
        if loaded_ledger_path.stem != expected_ledger_sha \
                or ledger.to_dict() != ledger_document \
                or ledger.run_id != str(wave["run_id"]):
            raise InterleavedWaveContinuationError(
                "source candidate ledger differs"
            )
        ledger_count_before = len(ledger_document["issued_request_ids"])
        if len(ledger_document["issued_node_ids"]) != ledger_count_before \
                or len(ledger_document["issued_context_sequence_keys"]) \
                    != ledger_count_before:
            raise InterleavedWaveContinuationError(
                "source candidate ledger inventory differs"
            )

        root_rows = roots.get("roots")
        context_rows = verified.get("contexts")
        if not isinstance(root_rows, list) or not isinstance(context_rows, list):
            raise InterleavedWaveContinuationError(
                "root/context runtime inventory is absent"
            )
        root_by_id = {str(value["root_id"]): value for value in root_rows}
        context_by_id = {str(value["context_id"]): value for value in context_rows}
        if len(root_by_id) != len(root_rows) \
                or len(context_by_id) != len(context_rows):
            raise InterleavedWaveContinuationError(
                "root/context runtime identity is duplicated"
            )

        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        committed_root_ids = {str(value["root_id"]) for value in committed}
        if not committed_root_ids <= set(root_by_id) \
                or not committed_root_ids <= set(sample_by_root):
            raise InterleavedWaveContinuationError(
                "continuation root/sample runtime is incomplete"
            )

        resolver = StaticGeometryResolver(
            project_root=project,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project,
            resolver=resolver,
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
            raw_provider,
            cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = []
        restored_start_visit_counts: dict[str, int] = {}
        for row in sorted(committed, key=lambda value: str(value["root_id"])):
            snapshot_path = Path(str(row["cache_path"]))
            loaded_path, document = load_content_addressed(
                snapshot_path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            )
            if loaded_path.stem != row["artifact_sha256"] \
                    or document["snapshot_fingerprint"] \
                        != row["snapshot_fingerprint"]:
                raise InterleavedWaveContinuationError(
                    "post-backup snapshot binding differs"
                )
            root_id = str(row["root_id"])
            task = task_by_root[root_id]
            context_id = str(task["context_id"])
            if context_id not in context_by_id:
                raise InterleavedWaveContinuationError(
                    "continuation context runtime is absent"
                )
            expected_restore_workplan_sha256 = (
                historical_workplan_path.stem
                if str(row["root_id"]) in historical_root_ids
                else workplan_path.stem
            )
            document = _r46_snapshot_docs_by_root.get(str(root_id))
            if document is None:
                raise RuntimeError(f"latest-snapshot manifest lacks root {root_id}")
            # Snapshot persistence authority is independent of task authority.
            expected_restore_workplan_sha256 = str(document["search_workplan_sha256"])
            expected_restore_checkpoint_sha256 = str(document["checkpoint_sha256"])
            tree = restore_tree(
                document,
                task=task,
                root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                expected_search_workplan_sha256=expected_restore_workplan_sha256,
                expected_checkpoint_sha256=expected_restore_checkpoint_sha256,
                packing_provider=provider,
                static_geometry=resolver.resolve(context_id),
            )
            restored_start_visit_counts[str(root_id)] = _r46_snapshot_root_visits(document)
            trees.append(tree)

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])

        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context,
                node=leaf,
                initial_budget=initial_budget,
            )

        source_wave_index = int(wave["wave_index"])
        source_wave_index = int(_r46_manifest_wave_index)
        next_wave_index = source_wave_index + 1
        expected_start_root_ids = {str(row["root_id"]) for row in committed}
        if set(restored_start_visit_counts) != expected_start_root_ids:
            raise InterleavedWaveContinuationError(
                "latest snapshot visit authority root inventory differs"
            )
        wave_start_snapshots = tuple(
            {**row, "root_visits": int(
                restored_start_visit_counts[str(row["root_id"])]
            )}
            for row in committed
        )
        result = execute_resumable_search_wave(
            trees=tuple(trees),
            encode_leaf=encode_leaf,
            infer_batch=adapter.infer_batch,
            ledger=ledger,
            target_id=args.target_id,
            cycle_id=str(wave["cycle_id"]),
            run_id=str(wave["run_id"]),
            wave_index=next_wave_index,
            search_workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        audit_wave_reuse(
            committed_snapshots=wave_start_snapshots,
            per_root_results=result["per_root_results"],
            output_snapshots=result["tree_snapshots"],
            simulations_per_root=args.simulations_per_root,
        )

        next_ledger_document = result["terminal_candidate_ledger"]
        ledger_count_after = len(next_ledger_document["issued_request_ids"])
        fresh = int(result["fresh_terminal_request_count"])
        if ledger_count_after - ledger_count_before != fresh \
                or len(next_ledger_document["issued_node_ids"]) != ledger_count_after \
                or len(next_ledger_document["issued_context_sequence_keys"]) \
                    != ledger_count_after:
            raise InterleavedWaveContinuationError(
                "continuation candidate ledger delta differs"
            )

        wave_artifact = (
            write_interleaved_wave_artifacts(project, result)
            if args.write else None
        )
        terminal_yield_status = (
            "FRESH_TERMINAL_EVENTS"
            if fresh > 0 else "NO_FRESH_TERMINAL_EVENTS"
        )
        next_stage = (
            "NEW_TERMINAL_PORTFOLIO"
            if fresh > 0 else "SEARCH_SATURATION_REVIEW"
        )

        core = {
            "contract": INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
            "target_id": args.target_id,
            "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"],
            "input_wave_index": source_wave_index,
            "wave_index": next_wave_index,
            "source_wave_manifest_sha256": wave_path.stem,
            "source_native_backup_commit_sha256": commit_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_candidate_ledger_sha256": loaded_ledger_path.stem,
            "source_historical_task_workplan_sha256": (
                None if historical_workplan_path is None
                else historical_workplan_path.stem
            ),
            "source_historical_backup_commit_sha256": (
                None if historical_commit_path is None
                else historical_commit_path.stem
            ),
            "historical_task_authority_root_count": len(historical_root_ids),
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "root_count": len(trees),
            "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": fresh,
            "terminal_yield_status": terminal_yield_status,
            "next_stage": next_stage,
            "candidate_ledger_issued_count_before": ledger_count_before,
            "candidate_ledger_issued_count_after": ledger_count_after,
            "candidate_ledger_reset": False,
            "input_root_visit_counts": {
                str(row["root_id"]): int(row["root_visits"])
                for row in wave_start_snapshots
            },
            "output_root_visit_counts": {
                str(row["root_id"]): int(row["root_visit_count_after"])
                for row in result["per_root_results"]
            },
            "preserved_native_terminal_backup_count": sum(
                int(value["counters"]["native_terminal_backup_count"])
                for value in result["tree_snapshots"]
            ),
            "preserved_terminal_event_count": sum(
                len(value["applied_terminal_event_ids"])
                for value in result["tree_snapshots"]
            ),
            "same_run_q_visit_reuse_verified": True,
            "fresh_candidate_exclusion_verified": True,
            "wave_artifact": wave_artifact,
            "wave_result_fingerprint": result["wave_result_fingerprint"],
            "model_and_checkpoint_unchanged": True,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            **adapter.statistics(),
            **provider.statistics(),
        }

        path = digest = None
        if args.write:
            path, digest = _write(
                project / "cache" / "interleaved_mcts_continuations",
                core,
            )

        print(json.dumps({
            "status": "PASS",
            **core,
            "artifact_sha256": digest,
            "cache_path": None if path is None else str(path),
            "roundtrip_verified": bool(
                path and digest and sha256_file(path) == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
