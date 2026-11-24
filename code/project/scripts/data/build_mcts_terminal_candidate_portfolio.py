#!/usr/bin/env python3
"""Build a diverse, sequence-deduplicated portfolio from novel MCTS terminals."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalCandidatePortfolioError,
    TerminalPortfolioConfig, build_terminal_candidate_portfolio,
)
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
    validate_cross_generation_portfolio_exclusion_index,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_terminal_candidate_portfolios"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise TerminalCandidatePortfolioError("content-addressed portfolio collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--exclusion-index", type=Path)
    parser.add_argument("--maximum-candidate-count", type=int, default=64)
    parser.add_argument("--maximum-candidates-per-context", type=int, default=6)
    parser.add_argument("--maximum-candidates-per-root", type=int, default=2)
    parser.add_argument("--esmfold-num-recycles", type=int, default=4)
    parser.add_argument("--esmfold-chunk-size", type=int, default=128)
    parser.add_argument("--esmfold-max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        search_path, search = load_content_addressed(args.search_run, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT)
        config = TerminalPortfolioConfig(
            maximum_candidate_count=args.maximum_candidate_count,
            maximum_candidates_per_context=args.maximum_candidates_per_context,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
        )
        excluded_complex_identities = frozenset()
        source_exclusion_index_sha256 = None
        if args.exclusion_index is not None:
            exclusion_path, exclusion_document = load_content_addressed(
                args.exclusion_index,
                CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
            )
            excluded_complex_identities = validate_cross_generation_portfolio_exclusion_index(
                exclusion_document, expected_target_id=str(search["target_id"])
            )
            source_exclusion_index_sha256 = exclusion_path.stem
        document = build_terminal_candidate_portfolio(
            search=search,
            source_search_sha256=search_path.stem,
            config=config,
            excluded_complex_evaluation_identities=excluded_complex_identities,
            source_exclusion_index_sha256=source_exclusion_index_sha256,
        )
        cache_path = artifact_sha = None; roundtrip = False
        if args.write: cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "portfolio_fingerprint": document["portfolio_fingerprint"],
            "source_terminal_request_count": document["source_terminal_request_count"],
            "source_exclusion_index_sha256": document["source_exclusion_index_sha256"],
            "historical_complex_evaluation_identity_count": document["historical_complex_evaluation_identity_count"],
            "cross_generation_excluded_terminal_request_count": document["cross_generation_excluded_terminal_request_count"],
            "novel_terminal_request_count_after_cross_generation_exclusion": document["novel_terminal_request_count_after_cross_generation_exclusion"],
            "cross_generation_exclusion_status": document["cross_generation_exclusion_status"],
            "cross_generation_exclusion_identity_semantics": document["cross_generation_exclusion_identity_semantics"],
            "deduplicated_context_sequence_count": document["deduplicated_context_sequence_count"],
            "selected_candidate_count": document["selected_candidate_count"],
            "selected_context_count": document["selected_context_count"],
            "selected_root_count": document["selected_root_count"],
            "unique_monomer_sequence_count": document["unique_monomer_sequence_count"],
            "inherited_terminal_fallback_fraction": document["inherited_terminal_fallback_fraction"],
            "search_budget_diagnostic": document["search_budget_diagnostic"],
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_tree_backup_count": 0,
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (TerminalCandidatePortfolioError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
