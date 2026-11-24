#!/usr/bin/env python3
"""Execute batched independent-root PUCT rounds on one explicitly selected GPU."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import torch

from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.production_adaptive_shadow import build_production_shadow_provider
from foldbindrl.mcts.adaptive_on_demand_query import QueryTierConfig

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT, DynamicPackingSampleEncoder,
    PackingPUCTError, PackingPUCTTree,
)
from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)
from foldbindrl.mcts.production_workplan import PRODUCTION_MCTS_WORKPLAN_CONTRACT
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs, load_real_packing_policy_value_samples,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "production_mcts_search_runs"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PackingPUCTError("content-addressed production search collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _stable_root_dirichlet_seed(base_seed: int, root_id: str) -> int:
    """Derive a deterministic per-root exploration seed."""
    payload = f"foldbindrl-root-dirichlet-v1:{int(base_seed)}:{root_id}".encode("utf-8")
    return int.from_bytes(hashlib.sha256(payload).digest()[:8], "big", signed=False)


def _effective_action_mask(sample):
    """
    Return the exact sample-level Effective Action Mask.

    Mirrors PackingAwarePolicyValueNetwork.forward:

        state_action_mask
        AND packing_action_mask
        AND binder_valid_mask[:, None]

    The sample is unpadded, so shape is [L,20].
    """

    state = sample.base.encoded.state_action_mask
    packing = sample.packing_action_mask
    binder_valid = sample.base.encoded.binder_valid_mask

    if hasattr(state, "detach"):
        state = state.detach().cpu().numpy()

    if hasattr(packing, "detach"):
        packing = packing.detach().cpu().numpy()

    if hasattr(binder_valid, "detach"):
        binder_valid = binder_valid.detach().cpu().numpy()

    if state.shape != packing.shape:
        raise PackingPUCTError(
            "sample state and packing masks differ in shape"
        )

    if (
        len(state.shape) != 2
        or state.shape[1] != 20
        or binder_valid.shape != (state.shape[0],)
    ):
        raise PackingPUCTError(
            "sample effective-action mask axes are invalid"
        )

    return state & packing & binder_valid[:, None]


def _align_root_policy_and_effective_mask(policy, sample):
    """
    Adapt padded batched policy to one variable-length root sample.

    policy_probability is [max_L,20], while this sample's true mask
    is [L_i,20].
    """

    if hasattr(policy, "detach"):
        policy = policy.detach().cpu().numpy()

    mask = _effective_action_mask(sample)

    if len(policy.shape) != 2 or policy.shape[1] != 20:
        raise PackingPUCTError(
            "root policy axes are invalid"
        )

    length = mask.shape[0]

    if policy.shape[0] < length:
        raise PackingPUCTError(
            "root policy is shorter than sample sequence"
        )

    if policy.shape[0] > length:
        padded_tail = policy[length:, :]

        if (
            getattr(padded_tail, "size", 0)
            and float(abs(padded_tail).max()) > 1e-7
        ):
            raise PackingPUCTError(
                "padded policy tail contains nonzero probability"
            )

        policy = policy[:length, :]

    if policy.shape != mask.shape:
        raise PackingPUCTError(
            "aligned root policy and effective mask differ in shape"
        )

    return policy, mask


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--search-only-candidate-authority", type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--geometry-design-mask-artifact", type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--on-demand-packing", action="store_true")
    parser.add_argument("--rotamer-index-artifact", type=Path)
    parser.add_argument("--geometry-audit", type=Path)
    parser.add_argument("--receptor", type=Path)
    parser.add_argument("--on-demand-candidate-limit", default=16, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.99, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=4, type=int)
    parser.add_argument("--persistent-packing-cache-root", type=Path)
    parser.add_argument("--adaptive-shadow-observer", action="store_true")
    parser.add_argument("--adaptive-shadow-candidate-limit", default=32, type=int)
    parser.add_argument("--adaptive-shadow-cumulative-probability", default=0.995, type=float)
    parser.add_argument("--adaptive-shadow-observation-root", type=Path)
    parser.add_argument("--bounded-shadow-canary", action="store_true")
    parser.add_argument("--task-limit", default=0, type=int)
    parser.add_argument("--simulation-limit", default=0, type=int)
    parser.add_argument("--snapshot-cycle-id")
    parser.add_argument("--snapshot-run-id")
    parser.add_argument("--snapshot-wave-index", type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise PackingPUCTError("exactly the requested physical GPU must be visible")
        workplan_path, workplan = load_content_addressed(args.workplan, PRODUCTION_MCTS_WORKPLAN_CONTRACT)
        if workplan.get("workplan_status") != "READY" or workplan.get("execution_status") != "PENDING" \
                or int(workplan["search_config"]["physical_gpu_id"]) != args.physical_gpu_id:
            raise PackingPUCTError("production MCTS workplan is not ready for this GPU")
        if args.checkpoint.stem != workplan.get("checkpoint_sha256"):
            raise PackingPUCTError("workplan and checkpoint identity differ")
        if args.search_only_candidate_authority is not None:
            from foldbindrl.model.search_only_candidate_policy_value_provider import (
                load_search_only_candidate_policy_value_provider,
            )
            provider = load_search_only_candidate_policy_value_provider(
                args.checkpoint,
                authority=args.search_only_candidate_authority,
                device="cuda:0",
            )
        else:
            provider = load_production_policy_value_provider(
                args.checkpoint,
                device="cuda:0",
            )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        if roots_path.stem != workplan.get("source_packing_root_artifact_sha256") \
                or roots.get("verified_context_artifact_sha256") != verified_path.stem:
            raise PackingPUCTError("workplan, packing roots and verified contexts differ")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        geometry_mask_sha256 = None
        geometry_mask_by_source_context = {}
        if args.geometry_design_mask_artifact is not None:
            mask_path = args.geometry_design_mask_artifact.resolve()
            geometry_mask = json.loads(mask_path.read_text(encoding="utf-8"))
            if geometry_mask.get("contract") != "geometry-bound-design-position-mask-collection-v1" \
                    or geometry_mask.get("terminal_information_used") is not False:
                raise PackingPUCTError("geometry design mask contract differs")
            geometry_mask_sha256 = str(geometry_mask.get("artifact_sha256", ""))
            if mask_path.stem != geometry_mask_sha256:
                raise PackingPUCTError("geometry design mask filename/identity differs")
            geometry_mask_by_source_context = {
                str(value["context_id"]): value for value in geometry_mask["records"]
            }
            missing = [str(value["source_context_id"]) for value in verified["contexts"]
                       if str(value["source_context_id"]) not in geometry_mask_by_source_context]
            if missing:
                raise PackingPUCTError("verified context geometry design mask is absent")
        if set(sample_by_root) != set(root_by_id):
            raise PackingPUCTError("real tensor samples and packing roots differ")
        config = workplan["search_config"]
        if args.task_limit < 0 or args.simulation_limit < 0 \
                or args.on_demand_proposal_multiplier < 1:
            raise PackingPUCTError("canary limits or proposal multiplier are invalid")
        resolver = None
        raw_packing_provider = None
        packing_provider = None
        if args.on_demand_packing:
            if args.rotamer_index_artifact is None or args.geometry_audit is None \
                    or args.receptor is None:
                raise PackingPUCTError("on-demand packing runtime assets are incomplete")
            resolver = StaticGeometryResolver(
                project_root=args.project_root,
                context_artifact=args.context_artifact,
                verified_context_artifact=args.verified_context_artifact,
                field_artifact=args.field_artifact,
                scaffold_root=args.scaffold_root,
                receptor_path=args.receptor,
            )
            raw_packing_provider = BBDepOnDemandPackingProvider(
                project_root=args.project_root,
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
            persistent_cache_root = (
                args.persistent_packing_cache_root.resolve()
                if args.persistent_packing_cache_root is not None
                else args.project_root.resolve() / "cache" / "on_demand_packing_decisions"
            )
            effective_provider = raw_packing_provider
            if args.adaptive_shadow_observer:
                if args.adaptive_shadow_candidate_limit <= args.on_demand_candidate_limit:
                    raise PackingPUCTError("adaptive shadow tier does not expand inventory")
                second_tier_provider = BBDepOnDemandPackingProvider(
                    project_root=args.project_root, resolver=resolver,
                    context_artifact=args.context_artifact,
                    verified_context_artifact=args.verified_context_artifact,
                    index_artifact=args.rotamer_index_artifact,
                    geometry_audit_artifact=args.geometry_audit,
                    config=OnDemandRotamerPackingConfig(
                        maximum_candidates_per_amino_acid=args.adaptive_shadow_candidate_limit,
                        cumulative_probability=args.adaptive_shadow_cumulative_probability,
                        maximum_active_positions=16,
                    ),
                )
                first_config = QueryTierConfig(
                    maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                    cumulative_probability=args.on_demand_cumulative_probability,
                    maximum_active_positions=16,
                )
                second_config = QueryTierConfig(
                    maximum_candidates_per_amino_acid=args.adaptive_shadow_candidate_limit,
                    cumulative_probability=args.adaptive_shadow_cumulative_probability,
                    maximum_active_positions=16,
                )
                effective_provider = build_production_shadow_provider(
                    first_tier_provider=raw_packing_provider,
                    second_tier_provider=second_tier_provider,
                    exact_trace_runtime=args.project_root / "scripts/diagnostics/audit_exact_on_demand_rejection_substages.py",
                    observation_store_root=(args.adaptive_shadow_observation_root or args.project_root / "cache/adaptive_shadow_observations"),
                    first_tier_config=first_config, second_tier_config=second_config,
                )
            packing_provider = PersistentOnDemandPackingProvider(
                effective_provider, cache_root=persistent_cache_root,
            )
        task_values = list(workplan["tasks"])
        if args.task_limit:
            task_values = task_values[:args.task_limit]
        trees = []
        for task in task_values:
            root = root_by_id[str(task["root_id"])]
            context = context_by_id[str(task["context_id"])]
            trees.append(PackingPUCTTree(
                task=task, root_record=root, verified_context=context,
                maximum_branching=int(config["maximum_branching"]), c_puct=float(config["c_puct"]),
                packing_provider=packing_provider,
                static_geometry=(resolver.resolve(str(task["context_id"])) if resolver else None),
                maximum_on_demand_proposals=(
                    int(config["maximum_branching"]) * args.on_demand_proposal_multiplier
                ),
                geometry_designable_positions=(
                    None if geometry_mask_sha256 is None else tuple(
                        int(value) for value in geometry_mask_by_source_context[
                            str(context["source_context_id"])
                        ]["designable_interface_positions"]
                    )
                ),
                geometry_design_mask_sha256=geometry_mask_sha256,
            ))
        encoder = DynamicPackingSampleEncoder(on_demand_mode=args.on_demand_packing)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        simulations = (
            args.simulation_limit if args.simulation_limit
            else int(config["simulations_per_root"])
        )
        root_dirichlet_enabled = bool(config.get("root_dirichlet_enabled", False))
        root_dirichlet_applied_count = 0
        for _ in range(simulations):
            pending = []
            immediate = []
            for tree in trees:
                leaf, path = tree.select_leaf()
                if leaf.expanded and not leaf.children:
                    fallback = leaf.cached_value
                    if fallback is None and leaf.parent is not None:
                        fallback = leaf.parent.cached_value
                    if fallback is None:
                        fallback = float(tree.task["known_root_value_target"])
                    immediate.append((tree, leaf, path, fallback))
                    continue
                sample = encoder.encode(
                    initial_sample=sample_by_root[str(tree.task["root_id"])],
                    parent_sequence=str(tree.root_record["parent_sequence"]),
                    context=tree.context, node=leaf, initial_budget=initial_budget,
                )
                if sample is None:
                    leaf.expanded = True
                    fallback = leaf.cached_value
                    if fallback is None and leaf.parent is not None:
                        fallback = leaf.parent.cached_value
                    if fallback is None:
                        fallback = float(tree.task["known_root_value_target"])
                    leaf.cached_value = float(fallback)
                    immediate.append((tree, leaf, path, leaf.cached_value))
                else:
                    pending.append((tree, leaf, path, sample))
            for tree, leaf, path, value in immediate:
                tree.backup(path, float(value), source="INHERITED_TERMINAL_FALLBACK")
            batch_size = int(config["inference_batch_size"])
            for start in range(0, len(pending), batch_size):
                group = pending[start:start + batch_size]
                batch = collate_packing_policy_value_inputs([value[3] for value in group])
                output = provider.predict(batch)
                probabilities = output["policy_probability"].detach().cpu().numpy()
                values = output["value"].detach().cpu().tolist()
                for (tree, leaf, path, sample), policy, value in zip(
                    group, probabilities, values, strict=True,
                ):
                    leaf.cached_value = float(value)
                    if root_dirichlet_enabled and leaf is tree.root:
                        root_seed = _stable_root_dirichlet_seed(
                            int(config["root_dirichlet_seed"]),
                            str(tree.task["root_id"]),
                        )
                        (
                            root_policy,
                            root_effective_mask,
                        ) = _align_root_policy_and_effective_mask(
                            policy,
                            sample,
                        )

                        policy = mix_root_prior_with_dirichlet(
                            root_policy,
                            root_effective_mask,
                            config=RootDirichletConfig(
                                alpha=float(config["root_dirichlet_alpha"]),
                                epsilon=float(config["root_dirichlet_epsilon"]),
                                seed=root_seed,
                            ),
                        )
                        root_dirichlet_applied_count += 1
                    tree.expand(
                        leaf, policy, inference_sample=sample,
                        inference_value=float(value),
                    )
                    tree.backup(path, float(value), source="NEURAL_FORWARD")
        results = [tree.result(int(config["maximum_pending_terminal_requests_per_root"])) for tree in trees]
        total_backups = sum(value["total_bootstrap_leaf_backup_count"] for value in results)
        neural_backups = sum(value["neural_forward_leaf_backup_count"] for value in results)
        fallback_backups = sum(value["inherited_terminal_fallback_backup_count"] for value in results)
        requests = [request for result in results for request in result["terminal_requests"]]
        on_demand_request_count = sum(
            int(value.get("on_demand_packing_request_count", 0)) for value in results
        )
        on_demand_feasible_count = sum(
            int(value.get("on_demand_packing_feasible_count", 0)) for value in results
        )
        on_demand_rejection_count = sum(
            int(value.get("on_demand_packing_rejection_count", 0)) for value in results
        )
        if args.on_demand_packing and (
            on_demand_request_count < 1
            or (on_demand_feasible_count < 1 and not args.bounded_shadow_canary)
        ):
            raise PackingPUCTError(
                "on-demand packing canary observed no requests or no feasible child"
            )
        expected = len(trees) * simulations
        if total_backups != expected or neural_backups + fallback_backups != expected \
                or any(value["root_visit_count"] != simulations for value in results):
            raise PackingPUCTError("bootstrap backup or root visit ledger is incomplete")
        if len({value["request_id"] for value in requests}) != len(requests):
            raise PackingPUCTError("terminal request identity collision")
        snapshot_arguments = (
            args.snapshot_cycle_id, args.snapshot_run_id, args.snapshot_wave_index
        )
        if any(value is not None for value in snapshot_arguments) \
                and not all(value is not None for value in snapshot_arguments):
            raise PackingPUCTError("tree snapshot identity arguments are incomplete")
        tree_snapshots = []
        if all(value is not None for value in snapshot_arguments):
            tree_snapshots = [snapshot_tree(
                tree=tree, target_id=str(workplan["target_id"]),
                cycle_id=str(args.snapshot_cycle_id), run_id=str(args.snapshot_run_id),
                wave_index=int(args.snapshot_wave_index),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=provider.checkpoint_path.stem,
            ) for tree in trees]
        core = {
            "contract": PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
            "target_id": workplan["target_id"], "source_workplan_sha256": workplan_path.stem,
            "checkpoint_sha256": provider.checkpoint_path.stem,
            "physical_gpu_id": args.physical_gpu_id,
            "search_count": len(results), "simulation_count_per_root": simulations,
            "total_simulation_count": expected, "total_bootstrap_leaf_backup_count": total_backups,
            "neural_forward_leaf_backup_count": neural_backups,
            "inherited_terminal_fallback_backup_count": fallback_backups,
            "native_terminal_tree_backup_count": 0,
            "packing_runtime_mode": "ON_DEMAND" if args.on_demand_packing else "PRECOMPUTED",
            "on_demand_packing_provider_id": (
                packing_provider.provider_id if packing_provider is not None else None
            ),
            "on_demand_packing_request_count": on_demand_request_count,
            "on_demand_packing_feasible_count": on_demand_feasible_count,
            "on_demand_packing_rejection_count": on_demand_rejection_count,
            **(
                packing_provider.statistics()
                if packing_provider is not None else {
                    "persistent_packing_cache_enabled": False,
                }
            ),
            "execution_scope": (
                "CANARY" if args.task_limit or args.simulation_limit else "FULL"
            ),
            "provisional_policy_target_count": len(results),
            "root_dirichlet_wiring_status": "ROOT_ONLY_EFFECTIVE_MASK_V1",
            "root_dirichlet_enabled": root_dirichlet_enabled,
            "root_dirichlet_applied_count": root_dirichlet_applied_count,
            "root_dirichlet_alpha": (
                float(config["root_dirichlet_alpha"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_epsilon": (
                float(config["root_dirichlet_epsilon"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_seed": (
                int(config["root_dirichlet_seed"]) if root_dirichlet_enabled else None
            ),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests), "results": results,
            "terminal_requests": requests,
            "tree_snapshot_count": len(tree_snapshots),
            "tree_snapshots": tree_snapshots,
            "tree_snapshot_fingerprints": sorted(
                str(value["snapshot_fingerprint"]) for value in tree_snapshots
            ),
            "search_execution_status": "COMPLETE",
            "terminal_structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        document = {**core, "search_run_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
        cache_path = artifact_sha = None; roundtrip = False
        if args.write: cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "search_run_fingerprint": document["search_run_fingerprint"],
            "search_count": len(results), "total_simulation_count": expected,
            "total_bootstrap_leaf_backup_count": total_backups,
            "neural_forward_leaf_backup_count": neural_backups,
            "inherited_terminal_fallback_backup_count": fallback_backups,
            "native_terminal_tree_backup_count": 0,
            "packing_runtime_mode": "ON_DEMAND" if args.on_demand_packing else "PRECOMPUTED",
            "on_demand_packing_provider_id": (
                packing_provider.provider_id if packing_provider is not None else None
            ),
            "on_demand_packing_request_count": on_demand_request_count,
            "on_demand_packing_feasible_count": on_demand_feasible_count,
            "on_demand_packing_rejection_count": on_demand_rejection_count,
            **(
                packing_provider.statistics()
                if packing_provider is not None else {
                    "persistent_packing_cache_enabled": False,
                }
            ),
            "execution_scope": (
                "CANARY" if args.task_limit or args.simulation_limit else "FULL"
            ),
            "provisional_policy_target_count": len(results),
            "root_dirichlet_execution_status": (
                "ENABLED" if root_dirichlet_enabled else "DISABLED"
            ),
            "root_dirichlet_applied_count": root_dirichlet_applied_count,
            "root_dirichlet_alpha": (
                float(config["root_dirichlet_alpha"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_epsilon": (
                float(config["root_dirichlet_epsilon"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_seed": (
                int(config["root_dirichlet_seed"]) if root_dirichlet_enabled else None
            ),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests),
            "search_execution_status": "COMPLETE",
            "terminal_structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (PackingPUCTError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
