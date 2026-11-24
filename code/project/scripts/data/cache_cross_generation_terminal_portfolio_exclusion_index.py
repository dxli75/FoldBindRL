#!/usr/bin/env python3
"""Cache a content-addressed cross-generation terminal portfolio exclusion index."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
    CrossGenerationPortfolioIndexError,
    build_cross_generation_portfolio_exclusion_index,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "cross_generation_portfolio_exclusion_indices"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise CrossGenerationPortfolioIndexError("content-addressed exclusion-index collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--portfolio", action="append", required=True, type=Path)
    parser.add_argument("--minimum-source-count", type=int, default=1)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = sorted({value.resolve() for value in args.portfolio})
        if args.minimum_source_count < 1 or len(paths) < args.minimum_source_count:
            raise CrossGenerationPortfolioIndexError("historical portfolio source count is below minimum")
        sources = []
        for path in paths:
            loaded_path, document = load_content_addressed(path, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT)
            sources.append((loaded_path.stem, document))
        document = build_cross_generation_portfolio_exclusion_index(
            target_id=args.target_id, source_portfolios=sources
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "contract": CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "target_id": document["target_id"],
            "source_portfolio_count": document["source_portfolio_count"],
            "historical_candidate_count": document["historical_candidate_count"],
            "unique_complex_evaluation_identity_count": document["unique_complex_evaluation_identity_count"],
            "identity_semantics": document["identity_semantics"],
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (CrossGenerationPortfolioIndexError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
