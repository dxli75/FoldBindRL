#!/usr/bin/env python3
"""Build an existing-contract terminal portfolio from one persisted MCTS wave."""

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
from foldbindrl.mcts.interleaved_terminal_portfolio import (
    InterleavedTerminalPortfolioError, build_interleaved_terminal_portfolio,
)
from foldbindrl.mcts.resumable_search_wave import TERMINAL_CANDIDATE_LEDGER_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalPortfolioConfig,
)


def _write(project: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project / "cache" / "mcts_terminal_candidate_portfolios"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedTerminalPortfolioError("content-addressed portfolio collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedTerminalPortfolioError("written portfolio hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--wave-manifest", required=True, type=Path)
    parser.add_argument("--maximum-candidate-count", default=64, type=int)
    parser.add_argument("--maximum-candidates-per-context", default=6, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--esmfold-num-recycles", default=4, type=int)
    parser.add_argument("--esmfold-chunk-size", default=128, type=int)
    parser.add_argument("--esmfold-max-tokens-per-batch", default=1024, type=int)
    parser.add_argument("--expected-candidate-count", default=0, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        wave_path, wave = load_content_addressed(
            args.wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        ledger_sha = str(wave["terminal_candidate_ledger_artifact_sha256"])
        ledger_path = (
            project / "cache" / "interleaved_terminal_candidate_ledgers"
            / f"{ledger_sha}.json"
        )
        _, ledger = load_content_addressed(
            ledger_path, TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        config = TerminalPortfolioConfig(
            maximum_candidate_count=args.maximum_candidate_count,
            maximum_candidates_per_context=args.maximum_candidates_per_context,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
        )
        document = build_interleaved_terminal_portfolio(
            project_root=project, wave=wave, wave_sha256=wave_path.stem,
            terminal_ledger=ledger, terminal_ledger_sha256=ledger_sha,
            config=config,
        )
        if args.expected_candidate_count \
                and int(document["selected_candidate_count"]) != \
                    args.expected_candidate_count:
            raise InterleavedTerminalPortfolioError(
                "interleaved terminal candidate count differs from expectation"
            )
        output = None; digest = None
        if args.write:
            output, digest = _write(project, document)
        summary = {
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": digest, "cache_path": str(output) if output else None,
            "contract": TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
            "bridge_contract": document["bridge_contract"],
            "source_wave_manifest_sha256": wave_path.stem,
            "source_wave_index": document["source_wave_index"],
            "source_checkpoint_sha256": document["source_checkpoint_sha256"],
            "selected_candidate_count": document["selected_candidate_count"],
            "selected_root_count": document["selected_root_count"],
            "unique_monomer_sequence_count": document[
                "unique_monomer_sequence_count"
            ],
            "full_search_path_binding_verified": True,
            "terminal_candidate_ledger_binding_verified": True,
            "tree_snapshot_binding_verified": True,
            "structure_execution_status": "PENDING_ESMFOLD",
            "native_terminal_backup_count": 0,
            "model_and_checkpoint_unchanged": True,
        }
        print(json.dumps(summary, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
