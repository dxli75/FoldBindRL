#!/usr/bin/env python3
"""Build a real packing-bound two-tier terminal-evaluation workplan."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.model.packing_policy_features import PACKING_POLICY_FEATURE_CONTRACT
from foldbindrl.terminal.production_workplan import (
    ProductionTerminalWorkplanBuilder,
    ProductionTerminalWorkplanConfig,
    ProductionTerminalWorkplanError,
    ProductionTerminalWorkplanStore,
)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-seed-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--esmfold-num-recycles", type=int, default=4)
    parser.add_argument("--esmfold-chunk-size", type=int, default=128)
    parser.add_argument("--esmfold-max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--boltz-recycling-steps", type=int, default=3)
    parser.add_argument("--boltz-sampling-steps", type=int, default=200)
    parser.add_argument("--boltz-diffusion-samples", type=int, default=1)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    try:
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.packing_seed_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        feature_path, features = load_content_addressed(
            args.packing_feature_artifact, PACKING_POLICY_FEATURE_CONTRACT,
        )
        config = ProductionTerminalWorkplanConfig(
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
            boltz_recycling_steps=args.boltz_recycling_steps,
            boltz_sampling_steps=args.boltz_sampling_steps,
            boltz_diffusion_samples=args.boltz_diffusion_samples,
        )
        document = ProductionTerminalWorkplanBuilder(config).build(
            project_root=args.project_root,
            source_contexts=contexts,
            source_context_sha256=context_path.stem,
            verified_contexts=verified,
            verified_context_sha256=verified_path.stem,
            packing_roots=roots,
            packing_root_sha256=root_path.stem,
            packing_features=features,
            packing_feature_sha256=feature_path.stem,
            target_manifest=args.target_manifest,
            target_patch=args.target_patch,
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha = ProductionTerminalWorkplanStore(args.project_root).write(document)
            roundtrip = cache_path.is_file() and cache_path.stem == artifact_sha
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "unique_sequence_count": document["unique_sequence_count"],
            "monomer_prediction_request_count": document["monomer_prediction_request_count"],
            "monomer_prediction_cache_hit_count": document["monomer_prediction_cache_hit_count"],
            "complex_prediction_request_count": document["complex_prediction_request_count"],
            "complex_evaluation_count": document["complex_evaluation_count"],
            "boltz_submission_count": document["boltz_submission_count"],
            "mcts_backup_count": document["mcts_backup_count"],
            "rl_replay_record_count": document["rl_replay_record_count"],
            "production_terminal_workplan_status": document[
                "production_terminal_workplan_status"
            ],
            "real_esmfold_execution_status": document["real_esmfold_execution_status"],
            "real_boltz_execution_status": document["real_boltz_execution_status"],
            "production_terminal_evaluator_status": document[
                "production_terminal_evaluator_status"
            ],
            "production_mcts_eligible": document["production_mcts_eligible"],
            "production_rl_training_eligible": document[
                "production_rl_training_eligible"
            ],
            "workplan_fingerprint": document["workplan_fingerprint"],
            "roundtrip_verified": roundtrip,
            "written": bool(args.write),
        }, sort_keys=True))
        return 0
    except (ProductionTerminalWorkplanError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
