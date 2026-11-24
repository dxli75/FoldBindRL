#!/usr/bin/env python3
"""Run a bounded deterministic PUCT smoke search over distinct generalized contexts."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.generalized_dry_run import (
    DeterministicPUCTDryRun, DryRunMCTSBatchStore, DryRunMCTSError,
    DryRunSearchConfig, ResolvedDesignContext, SearchState,
)


def _result_document(result):
    return {
        "root_id": result.root_id, "context_id": result.context_id,
        "initial_state_id": result.initial_state_id,
        "simulation_count": result.simulation_count,
        "root_visit_count": result.root_visit_count,
        "expanded_node_count": result.expanded_node_count,
        "maximum_depth": result.maximum_depth,
        "terminal_leaf_count": result.terminal_leaf_count,
        "heuristic_leaf_backup_count": result.heuristic_leaf_backup_count,
        "native_terminal_backup_count": result.native_terminal_backup_count,
        "best_action": result.best_action,
        "child_statistics": list(result.child_statistics),
        "search_fingerprint": result.search_fingerprint,
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--root-limit", type=int, default=32)
    parser.add_argument("--simulations", type=int, default=64)
    parser.add_argument("--maximum-branching", type=int, default=16)
    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.root_limit < 1:
            raise DryRunMCTSError("root limit must be positive")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise DryRunMCTSError("seed roots do not bind the supplied context artifact")
        if roots.get("target_id") != contexts.get("target_id") \
                or roots.get("source_context_collection_fingerprint") != contexts.get("collection_fingerprint"):
            raise DryRunMCTSError("seed-root/context provenance mismatch")
        root_eligibility = roots.get("eligibility", {})
        if root_eligibility.get("dry_run_mcts_roots_ready") is not True \
                or root_eligibility.get("production_mcts_eligible") is not False:
            raise DryRunMCTSError("seed roots are not eligible for deferred dry-run search")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected_roots = []
        seen_contexts = set()
        ordered_roots = sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        ))
        for root in ordered_roots:
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected_roots.append(root)
                seen_contexts.add(context_id)
                if len(selected_roots) >= args.root_limit:
                    break
        if not selected_roots:
            raise DryRunMCTSError("no distinct contexts are available for dry-run search")
        config = DryRunSearchConfig(args.simulations, args.maximum_branching, args.c_puct)
        search = DeterministicPUCTDryRun(config)
        results = []
        for root in selected_roots:
            context_record = context_by_id.get(str(root["context_id"]))
            if context_record is None:
                raise DryRunMCTSError("root refers to unknown context")
            static = static_by_id.get(str(context_record["scaffold_static_id"]))
            if static is None:
                raise DryRunMCTSError("context refers to unknown static scaffold")
            resolved = ResolvedDesignContext(
                str(context_record["context_id"]), str(static["amino_acid_order"]),
                tuple(tuple(bool(value) for value in row) for row in static["legal_action_mask"]),
                tuple(tuple(float(value) for value in row)
                      for row in context_record["interaction_opportunity"]),
            )
            initial = root["initial_mcts_state"]
            state = SearchState(
                str(initial["context_id"]), str(initial["sequence"]),
                tuple((int(item["position"]), str(item["from"]), str(item["to"]))
                      for item in initial["mutation_history"]),
                int(initial["remaining_budget"]),
            )
            results.append(search.search(
                root_id=str(root["root_id"]), context=resolved, initial_state=state,
            ))
        result_documents = [_result_document(result) for result in results]
        document = {
            "contract": "generalized-mcts-dry-run-batch-v1",
            "target_id": contexts["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": root_path.stem,
            "config": {
                "root_limit": args.root_limit, "simulations_per_root": config.simulations,
                "maximum_branching": config.maximum_branching, "c_puct": config.c_puct,
                "root_selection": "ONE_PARENT_PREFERRED_ROOT_PER_GLOBAL_REFINE_RANKED_CONTEXT",
            },
            "search_semantics": {
                "algorithm": "DETERMINISTIC_PUCT",
                "policy_source": "TARGET_CONDITIONED_OPPORTUNITY_HEURISTIC",
                "leaf_value_source": "NORMALIZED_SELECTED_OPPORTUNITY_HEURISTIC",
                "score_is_affinity": False,
                "policy_value_network_called": False,
                "terminal_evaluator_called": False,
                "native_terminal_backup_called": False,
            },
            "eligibility": {
                "rotamer_provider_readiness": "DEFERRED",
                "dry_run_mcts_complete": True,
                "production_mcts_eligible": False,
                "rl_experience_eligible": False,
                "production_rl_training_eligible": False,
                "next_required_components": [
                    "POLICY_VALUE_MODEL", "HIERARCHICAL_TERMINAL_EVALUATOR",
                    "EXACTLY_ONE_NATIVE_BACKUP_LEDGER", "REAL_ROTAMER_PROVIDER",
                    "MONOMER_PRESCREEN",
                ],
            },
            "available_root_count": int(roots["root_count"]),
            "searched_root_count": len(results), "results": result_documents,
        }
        fingerprint_core = dict(document)
        document["batch_fingerprint"] = hashlib.sha256(
            json.dumps(fingerprint_core, sort_keys=True, separators=(",", ":"), allow_nan=False).encode(),
        ).hexdigest()
        stored = DryRunMCTSBatchStore(args.project_root).write(document) if args.write else None
        nodes = [result.expanded_node_count for result in results]
        depths = [result.maximum_depth for result in results]
        terminals = [result.terminal_leaf_count for result in results]
        total_heuristic_backups = sum(result.heuristic_leaf_backup_count for result in results)
        print(json.dumps({
            "status": "PASS", "target_id": contexts["target_id"],
            "available_root_count": roots["root_count"],
            "searched_root_count": len(results),
            "distinct_context_count": len({result.context_id for result in results}),
            "simulations_per_root": config.simulations,
            "total_simulation_count": len(results) * config.simulations,
            "expanded_node_count_minimum": min(nodes),
            "expanded_node_count_median": statistics.median(nodes),
            "expanded_node_count_maximum": max(nodes),
            "maximum_depth_observed": max(depths),
            "terminal_leaf_count_total": sum(terminals),
            "heuristic_leaf_backup_count": total_heuristic_backups,
            "expected_heuristic_leaf_backup_count": len(results) * config.simulations,
            "native_terminal_backup_count": 0,
            "policy_source": "TARGET_CONDITIONED_OPPORTUNITY_HEURISTIC",
            "leaf_value_source": "NORMALIZED_SELECTED_OPPORTUNITY_HEURISTIC",
            "score_is_affinity": False,
            "policy_value_network_called": False,
            "terminal_evaluator_called": False,
            "dry_run_mcts_complete": True,
            "production_mcts_eligible": False,
            "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "batch_fingerprint": document["batch_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (DryRunMCTSError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
