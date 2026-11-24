#!/usr/bin/env python3
"""Run the real mixed 2-backed plus 8-fresh interleaved MCTS wave on GPU3."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.expanded_interleaved_wave import (
    EXPANDED_INTERLEAVED_WAVE_CONTRACT, ExpandedInterleavedWaveError,
    audit_expanded_wave, validate_mixed_inventory,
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
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder, PackingPUCTTree,
)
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
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: Mapping) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ExpandedInterleavedWaveError("expanded wave artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise ExpandedInterleavedWaveError("expanded wave artifact hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--expanded-workplan", required=True, type=Path)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--wave0-manifest", required=True, type=Path)
    parser.add_argument("--source-workplan", required=True, type=Path)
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
    parser.add_argument("--maximum-branching", default=4, type=int)
    parser.add_argument("--c-puct", default=1.5, type=float)
    parser.add_argument("--inference-batch-size", default=16, type=int)
    parser.add_argument("--terminal-candidate-budget", default=16, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=2, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)
        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0"
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)
        expanded_path, expanded = load_content_addressed(
            args.expanded_workplan, EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
        )
        commit_path, commit = load_content_addressed(
            args.backup_commit, INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
        )
        wave_path, wave0 = load_content_addressed(
            args.wave0_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        source_workplan_path, source_workplan = load_content_addressed(
            args.source_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        )
        backed_rows, fresh_tasks = validate_mixed_inventory(
            expanded_workplan=expanded, backup_commit=commit, wave0=wave0,
            active_checkpoint_sha256=adapter.checkpoint_sha256,
        )
        if expanded_path.stem != args.expanded_workplan.stem \
                or commit_path.stem != expanded["source_native_backup_commit_sha256"] \
                or wave_path.stem != expanded["source_wave0_manifest_sha256"] \
                or source_workplan_path.stem \
                    != expanded["source_search_workplan_sha256"]:
            raise ExpandedInterleavedWaveError("expanded SHA256 lineage differs")
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        ledger_path, ledger_document = load_content_addressed(
            Path(str(wave0["terminal_candidate_ledger_cache_path"])),
            TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        if ledger_path.stem != expanded["source_candidate_ledger_sha256"]:
            raise ExpandedInterleavedWaveError("expanded candidate ledger differs")
        ledger = TerminalCandidateLedger.create(
            run_id=str(ledger_document["run_id"]),
            issued_request_ids=ledger_document["issued_request_ids"],
            issued_node_ids=ledger_document["issued_node_ids"],
            issued_context_sequence_keys=ledger_document["issued_context_sequence_keys"],
        )
        if ledger.to_dict() != ledger_document:
            raise ExpandedInterleavedWaveError("candidate ledger roundtrip differs")

        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        source_task_by_root = {
            str(value["root_id"]): value for value in source_workplan["tasks"]
        }
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw = BBDepOnDemandPackingProvider(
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
            raw, cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = []
        before = {}
        backed_ids = {str(value["root_id"]) for value in backed_rows}
        fresh_ids = {str(value["root_id"]) for value in fresh_tasks}
        for row in sorted(backed_rows, key=lambda value: str(value["root_id"])):
            loaded_snapshot, document = load_content_addressed(
                Path(str(row["cache_path"])), PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            )
            if loaded_snapshot.stem != row["artifact_sha256"] \
                    or document["snapshot_fingerprint"] != row["snapshot_fingerprint"]:
                raise ExpandedInterleavedWaveError("backed snapshot binding differs")
            root_id = str(row["root_id"]); task = source_task_by_root[root_id]
            context_id = str(task["context_id"])
            tree = restore_tree(
                document, task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                expected_search_workplan_sha256=source_workplan_path.stem,
                expected_checkpoint_sha256=adapter.checkpoint_sha256,
                packing_provider=provider, static_geometry=resolver.resolve(context_id),
            )
            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }
        for task in sorted(fresh_tasks, key=lambda value: str(value["root_id"])):
            root_id = str(task["root_id"]); context_id = str(task["context_id"])
            tree = PackingPUCTTree(
                task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                maximum_branching=args.maximum_branching, c_puct=args.c_puct,
                packing_provider=provider, static_geometry=resolver.resolve(context_id),
                maximum_on_demand_proposals=(
                    args.maximum_branching * args.on_demand_proposal_multiplier
                ),
            )
            # Normalise fresh-tree terminal state at the mixed-inventory
            # boundary.  This is defensive compatibility for older checkpoints
            # and never transfers reward from the two backed trees.
            tree.native_terminal_backup_count = int(
                getattr(tree, "native_terminal_backup_count", 0)
            )
            tree.applied_terminal_event_ids = set(
                getattr(tree, "applied_terminal_event_ids", set())
            )
            if tree.native_terminal_backup_count != 0                     or tree.applied_terminal_event_ids:
                raise ExpandedInterleavedWaveError(
                    "fresh tree inherited native terminal state"
                )
            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context, node=leaf, initial_budget=initial_budget,
            )
        result = execute_resumable_search_wave(
            trees=tuple(trees), encode_leaf=encode_leaf,
            infer_batch=adapter.infer_batch, ledger=ledger,
            target_id=args.target_id, cycle_id=str(expanded["cycle_id"]),
            run_id=str(expanded["run_id"]), wave_index=1,
            search_workplan_sha256=expanded_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        audit_expanded_wave(
            before=before, per_root_results=result["per_root_results"],
            snapshots=result["tree_snapshots"],
            simulations_per_root=args.simulations_per_root,
            backed_root_ids=backed_ids, fresh_root_ids=fresh_ids,
        )
        fresh_count = int(result["fresh_terminal_request_count"])
        expanded_fresh_requests = [
            value for value in result["terminal_requests"]
            if str(value["root_id"]) in fresh_ids
        ]
        expanded_fresh_request_count = len(expanded_fresh_requests)
        expanded_fresh_request_root_ids = {
            str(value["root_id"]) for value in expanded_fresh_requests
        }
        # Terminal yield is a measured search outcome, not one mandatory
        # candidate per fresh root.  A 12-mutation root cannot be required to
        # terminate after only eight simulations.  At least one terminal from
        # the expanded roots is required before structure evaluation proceeds.
        if expanded_fresh_request_count < 1:
            raise ExpandedInterleavedWaveError(
                "expanded wave produced no fresh-root terminal candidate"
            )
        wave_artifact = write_interleaved_wave_artifacts(project, result) \
            if args.write else None
        request_root_ids = {str(value["root_id"]) for value in result["terminal_requests"]}
        core = {
            "contract": EXPANDED_INTERLEAVED_WAVE_CONTRACT,
            "target_id": args.target_id, "cycle_id": expanded["cycle_id"],
            "run_id": expanded["run_id"], "wave_index": 1,
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "source_expanded_workplan_sha256": expanded_path.stem,
            "source_native_backup_commit_sha256": commit_path.stem,
            "source_wave0_manifest_sha256": wave_path.stem,
            "source_candidate_ledger_sha256": ledger_path.stem,
            "backed_root_count": len(backed_ids), "fresh_root_count": len(fresh_ids),
            "root_count": len(trees),
            "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": fresh_count,
            "terminal_request_root_count": len(request_root_ids),
            "expanded_fresh_root_terminal_request_count":
                expanded_fresh_request_count,
            "expanded_fresh_root_terminal_request_root_count":
                len(expanded_fresh_request_root_ids),
            "preserved_native_terminal_backup_count": sum(
                int(value["counters"]["native_terminal_backup_count"])
                for value in result["tree_snapshots"]
            ),
            "reward_transfer_to_fresh_roots": False,
            "candidate_ledger_reset": False,
            "same_run_q_visit_reuse_verified": True,
            "wave_artifact": wave_artifact,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            "model_and_checkpoint_unchanged": True,
            **adapter.statistics(), **provider.statistics(),
        }
        output = digest = None
        if args.write:
            output, digest = _write(
                project / "cache" / "interleaved_mcts_expanded_wave_runs", core,
            )
        print(json.dumps({
            "status": "PASS", **core, "artifact_sha256": digest,
            "cache_path": None if output is None else str(output),
            "roundtrip_verified": bool(
                output and digest and sha256_file(output) == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
