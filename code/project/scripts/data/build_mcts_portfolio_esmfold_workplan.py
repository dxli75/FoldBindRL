#!/usr/bin/env python3
"""Build the audited ESMFold execution workplan for an MCTS terminal portfolio."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.portfolio_esmfold_bridge import (
    MCTSPortfolioESMFoldBridgeError,
    build_mcts_portfolio_esmfold_workplan,
    write_mcts_portfolio_esmfold_workplan,
)
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
)
from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", type=Path, required=True)
    parser.add_argument("--portfolio", type=Path, required=True)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    try:
        portfolio_path, portfolio = load_content_addressed(
            args.portfolio, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        )
        document = build_mcts_portfolio_esmfold_workplan(
            portfolio, project_root=args.project_root,
            source_portfolio_sha256=portfolio_path.stem,
        )
        store = ESMFoldRecordStore(args.project_root)
        cache_hits = sum(
            store.load(value["request_cache_key"]) is not None
            for value in document["monomer_requests"]
        )
        cache_path = artifact_sha256 = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha256, roundtrip = write_mcts_portfolio_esmfold_workplan(
                args.project_root, document,
            )
        result = {
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "bridge_fingerprint": document["bridge_fingerprint"],
            "selected_candidate_count": document["selected_candidate_count"],
            "monomer_prediction_request_count": document["monomer_prediction_request_count"],
            "monomer_prediction_cache_hit_count": cache_hits,
            "monomer_prediction_pending_count": (
                document["monomer_prediction_request_count"] - cache_hits
            ),
            "esmfold_config_fingerprint": document["esmfold_config_fingerprint"],
            "execution_status": "PENDING_GPU3_ESMFOLD",
            "dssp_alignment_policy": "REUSE_INSTALLED_STAGE_10X_R2_RESIDUE_IDENTITY_ALIGNMENT",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }
        print(json.dumps(result, sort_keys=True, separators=(",", ":")))
        return 0
    except (MCTSPortfolioESMFoldBridgeError, ValueError, OSError, KeyError) as error:
        print(json.dumps({"reason": str(error), "status": "FAIL"}, sort_keys=True))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
