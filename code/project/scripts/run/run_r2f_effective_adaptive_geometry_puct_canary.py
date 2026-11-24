#!/usr/bin/env python3
"""Run a bounded real-data interleaved MCTS search wave on physical GPU3."""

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
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, audit_physical_gpu_binding,
    write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import (
    InterleavedCanaryWorkplanError, build_interleaved_canary_workplan,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder, PackingPUCTTree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.production_adaptive_effective import build_production_effective_provider
from foldbindrl.mcts.adaptive_on_demand_query import QueryTierConfig
from foldbindrl.mcts.resumable_search_wave import (
    TerminalCandidateLedger, execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedCanaryWorkplanError("content-addressed canary collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedCanaryWorkplanError("written canary artifact hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--cycle-id", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--terminal-truth-ledger", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--geometry-design-mask-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", default=3, type=int)
    parser.add_argument("--task-limit", default=2, type=int)
    parser.add_argument("--simulations-per-root", default=4, type=int)
    parser.add_argument("--maximum-branching", default=4, type=int)
    parser.add_argument("--c-puct", default=1.5, type=float)
    parser.add_argument("--inference-batch-size", default=8, type=int)
    parser.add_argument("--terminal-candidate-budget", default=8, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=4, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=2, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)
        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0",
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        ledger_path, terminal = load_content_addressed(
            args.terminal_truth_ledger, "terminal-truth-value-label-ledger-v1",
        )
        workplan = build_interleaved_canary_workplan(
            target_id=args.target_id, cycle_id=args.cycle_id, run_id=args.run_id,
            checkpoint_sha256=adapter.checkpoint_sha256, packing_roots=roots,
            packing_roots_sha256=roots_path.stem, terminal_ledger=terminal,
            terminal_ledger_sha256=ledger_path.stem, task_limit=args.task_limit,
            simulations_per_root=args.simulations_per_root,
            maximum_branching=args.maximum_branching, c_puct=args.c_puct,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            physical_gpu_id=args.physical_gpu_id,
        )
        workplan_path, workplan_sha = _write(
            project / "cache" / "interleaved_mcts_canary_workplans", dict(workplan),
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        mask_path = args.geometry_design_mask_artifact.resolve()
        geometry_mask = json.loads(mask_path.read_text(encoding="utf-8"))
        if geometry_mask.get("contract") != "geometry-bound-design-position-mask-collection-v1":
            raise InterleavedCanaryWorkplanError("geometry design mask contract differs")
        if geometry_mask.get("terminal_information_used") is not False:
            raise InterleavedCanaryWorkplanError("geometry design mask leaks terminal information")
        geometry_mask_sha256 = str(geometry_mask.get("artifact_sha256", ""))
        if mask_path.stem != geometry_mask_sha256:
            raise InterleavedCanaryWorkplanError("geometry design mask identity differs")
        geometry_mask_by_source = {
            str(value["context_id"]): value for value in geometry_mask["records"]
        }
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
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
        second_raw = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=32,
                cumulative_probability=0.995,
                maximum_active_positions=16,
            ),
        )
        first_config = QueryTierConfig(
            maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
            cumulative_probability=args.on_demand_cumulative_probability,
            maximum_active_positions=16,
        )
        second_config = QueryTierConfig(
            maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995,
            maximum_active_positions=16,
        )
        effective_adaptive_provider = build_production_effective_provider(
            first_tier_provider=raw, second_tier_provider=second_raw,
            exact_trace_runtime=project / "scripts" / "diagnostics" /
                "audit_exact_on_demand_rejection_substages.py",
            first_tier_config=first_config, second_tier_config=second_config,
        )
        packing_provider = PersistentOnDemandPackingProvider(
            effective_adaptive_provider,
            cache_root=project / "cache" /
                "on_demand_packing_decisions_effective_adaptive_v1",
        )
        trees = []
        for task in workplan["tasks"]:
            root_id = str(task["root_id"]); context_id = str(task["context_id"])
            if root_id not in root_by_id or root_id not in sample_by_root \
                    or context_id not in context_by_id:
                raise InterleavedCanaryWorkplanError("canary runtime identity is absent")
            trees.append(PackingPUCTTree(
                task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                maximum_branching=args.maximum_branching, c_puct=args.c_puct,
                packing_provider=packing_provider,
                static_geometry=resolver.resolve(context_id),
                maximum_on_demand_proposals=(
                    args.maximum_branching * args.on_demand_proposal_multiplier
                ),
                geometry_designable_positions=tuple(
                    int(value) for value in geometry_mask_by_source[
                        str(context_by_id[context_id]["source_context_id"])
                    ]["designable_interface_positions"]
                ),
                geometry_design_mask_sha256=geometry_mask_sha256,
            ))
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
            infer_batch=adapter.infer_batch,
            ledger=TerminalCandidateLedger.create(run_id=args.run_id),
            target_id=args.target_id, cycle_id=args.cycle_id, run_id=args.run_id,
            wave_index=0, search_workplan_sha256=workplan_sha,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        artifact = write_interleaved_wave_artifacts(project, result) if args.write else None
        output = {
            "status": "PASS", "target_id": args.target_id,
            "cycle_id": args.cycle_id, "run_id": args.run_id,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "canary_workplan_sha256": workplan_sha,
            "canary_workplan_path": str(workplan_path),
            "root_count": len(trees), "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": result["fresh_terminal_request_count"],
            "tree_snapshot_count": len(result["tree_snapshots"]),
            **adapter.statistics(), **packing_provider.statistics(),
            "wave_artifact": artifact, "geometry_design_mask_sha256": geometry_mask_sha256,
            "effective_adaptive_runtime": True,
            "effective_adaptive_provider_id": effective_adaptive_provider.provider_id,
            "effective_adaptive_receipt_count": len(effective_adaptive_provider.receipts),
            "effective_adaptive_second_tier_call_count": sum(
                value.second_tier_called for value in effective_adaptive_provider.receipts
            ),
            "effective_adaptive_rescued_feasible_count": sum(
                value.rescued_feasible for value in effective_adaptive_provider.receipts
            ),
            "production_mcts_wired": False,
            "model_and_checkpoint_unchanged": True,
        }
        print(json.dumps(output, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
