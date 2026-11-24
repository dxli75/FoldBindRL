#!/usr/bin/env bash
# FoldBindRL_next Stage 10AM: bridge the MCTS terminal portfolio to the audited ESMFold executor.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/94_initialize_mcts_portfolio_esmfold_bridge.log"
    local payload="${log_root}/stage10am_payload.$$"
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -d "$project/src/foldbindrl" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AM_STATUS=FAIL\nRC=940\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 940
    fi
    if [ ! -f "$project/src/foldbindrl/mcts/terminal_candidate_portfolio.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/esmfold_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/terminal_esmfold.py" ] || \
       [ ! -f "$project/scripts/run/run_terminal_workplan_esmfold.py" ]; then
        printf 'STAGE_10AM_STATUS=FAIL\nRC=941\nREASON=STAGE_10AL_OR_AUDITED_ESMFOLD_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 941
    fi

    rm -rf "$payload"
    mkdir -p \
        "$payload/src/foldbindrl/mcts" \
        "$payload/scripts/data" \
        "$payload/tests/unit/mcts" \
        "$payload/docs/architecture"

    cat >"$payload/src/foldbindrl/mcts/portfolio_esmfold_bridge.py" <<'PY'
"""Strict adapter from an MCTS terminal portfolio to the audited ESMFold workplan."""

from __future__ import annotations

import hashlib
from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
)
from foldbindrl.terminal.production_workplan import TERMINAL_WORKPLAN_CONTRACT
from foldbindrl.workers.esmfold_batch import (
    ESMFoldRecordStore,
    esmfold_config_fingerprint,
    validate_sequence,
)


MCTS_PORTFOLIO_ESMFOLD_BRIDGE_CONTRACT = "mcts-portfolio-esmfold-bridge-v1"


class MCTSPortfolioESMFoldBridgeError(ValueError):
    """Raised when portfolio provenance cannot be preserved by the bridge."""


def _sha(value: Mapping[str, Any]) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def build_mcts_portfolio_esmfold_workplan(
    portfolio: Mapping[str, Any], *, project_root: str | Path,
    source_portfolio_sha256: str,
) -> dict[str, Any]:
    if portfolio.get("contract") != TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT:
        raise MCTSPortfolioESMFoldBridgeError("unsupported terminal candidate portfolio contract")
    if portfolio.get("monomer_evaluation_status") != "PENDING_ESMFOLD" \
            or portfolio.get("complex_evaluation_status") != "BLOCKED_BY_MONOMER_GATE":
        raise MCTSPortfolioESMFoldBridgeError("portfolio structure-evaluation state differs")
    if int(portfolio.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(portfolio.get("rl_replay_record_count", -1)) != 0:
        raise MCTSPortfolioESMFoldBridgeError("portfolio already contains forbidden downstream records")
    if len(source_portfolio_sha256) != 64:
        raise MCTSPortfolioESMFoldBridgeError("source portfolio SHA256 is invalid")

    config = portfolio.get("config")
    if not isinstance(config, Mapping):
        raise MCTSPortfolioESMFoldBridgeError("portfolio ESMFold configuration is absent")
    try:
        recycles = int(config["esmfold_num_recycles"])
        chunk = int(config["esmfold_chunk_size"])
        max_tokens = int(config["esmfold_max_tokens_per_batch"])
    except (KeyError, TypeError, ValueError) as error:
        raise MCTSPortfolioESMFoldBridgeError("portfolio ESMFold configuration is invalid") from error
    fingerprint = esmfold_config_fingerprint(
        model_version="esmfold_v1", num_recycles=recycles,
        chunk_size=chunk, max_tokens=max_tokens,
    )

    candidates = portfolio.get("candidates")
    requests = portfolio.get("monomer_requests")
    if not isinstance(candidates, Sequence) or isinstance(candidates, (str, bytes)) \
            or not isinstance(requests, Sequence) or isinstance(requests, (str, bytes)):
        raise MCTSPortfolioESMFoldBridgeError("portfolio candidate or request inventory is invalid")
    if len(candidates) != int(portfolio.get("selected_candidate_count", -1)) \
            or len(requests) != int(portfolio.get("unique_monomer_sequence_count", -1)):
        raise MCTSPortfolioESMFoldBridgeError("portfolio inventory count differs")

    candidate_by_id: dict[str, Mapping[str, Any]] = {}
    candidates_by_sequence: dict[str, set[str]] = defaultdict(set)
    for candidate in candidates:
        candidate_id = str(candidate.get("candidate_id", ""))
        sequence = validate_sequence(candidate.get("sequence", ""))
        if len(candidate_id) != 64 or candidate_id in candidate_by_id:
            raise MCTSPortfolioESMFoldBridgeError("candidate identity is invalid or duplicated")
        if candidate.get("native_terminal_backup_status") != "PENDING_STRUCTURE_TRUTH":
            raise MCTSPortfolioESMFoldBridgeError("candidate terminal state differs")
        candidate_by_id[candidate_id] = candidate
        candidates_by_sequence[sequence].add(candidate_id)

    store = ESMFoldRecordStore(project_root)
    bridged_requests = []
    seen_sequences: set[str] = set()
    for request in sorted(requests, key=lambda item: str(item.get("request_id", ""))):
        sequence = validate_sequence(request.get("sequence", ""))
        candidate_ids = {str(value) for value in request.get("candidate_ids", [])}
        expected_ids = candidates_by_sequence.get(sequence, set())
        if request.get("execution_status") != "PENDING" or not candidate_ids \
                or candidate_ids != expected_ids:
            raise MCTSPortfolioESMFoldBridgeError("monomer request candidate binding differs")
        if sequence in seen_sequences:
            raise MCTSPortfolioESMFoldBridgeError("portfolio contains duplicate monomer sequence")
        seen_sequences.add(sequence)
        root_ids = sorted({str(candidate_by_id[value]["root_id"]) for value in candidate_ids})
        if not root_ids or any(len(value) != 64 for value in root_ids):
            raise MCTSPortfolioESMFoldBridgeError("monomer request root binding is invalid")
        bridged_requests.append({
            "request_cache_key": store.request_key(sequence, fingerprint),
            "sequence": sequence,
            "root_ids": root_ids,
            "candidate_ids": sorted(candidate_ids),
            "source_portfolio_request_id": str(request["request_id"]),
            "provider_id": store.provider_id,
            "model_version": store.model_version,
            "config_fingerprint": fingerprint,
        })
    if set(candidates_by_sequence) != seen_sequences:
        raise MCTSPortfolioESMFoldBridgeError("portfolio monomer requests do not cover every sequence")

    document = {
        "contract": TERMINAL_WORKPLAN_CONTRACT,
        "bridge_contract": MCTS_PORTFOLIO_ESMFOLD_BRIDGE_CONTRACT,
        "target_id": portfolio["target_id"],
        "source_mcts_terminal_portfolio_sha256": source_portfolio_sha256,
        "source_mcts_terminal_portfolio_fingerprint": portfolio["portfolio_fingerprint"],
        "config": {
            "esmfold_num_recycles": recycles,
            "esmfold_chunk_size": chunk,
            "esmfold_max_tokens_per_batch": max_tokens,
        },
        "esmfold_config_fingerprint": fingerprint,
        "production_terminal_workplan_status": "READY",
        "monomer_prediction_request_count": len(bridged_requests),
        "monomer_requests": bridged_requests,
        "selected_candidate_count": len(candidates),
        "candidate_ids": sorted(candidate_by_id),
        "monomer_evaluation_status": "PENDING_ESMFOLD",
        "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
        "real_esmfold_execution_status": "PENDING",
        "real_boltz_execution_status": "BLOCKED_BY_MONOMER_GATE",
        "boltz_submission_count": 0,
        "mcts_backup_count": 0,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    document["bridge_fingerprint"] = _sha(document)
    return document


def write_mcts_portfolio_esmfold_workplan(
    project_root: str | Path, document: Mapping[str, Any],
) -> tuple[Path, str, bool]:
    if document.get("bridge_contract") != MCTS_PORTFOLIO_ESMFOLD_BRIDGE_CONTRACT \
            or document.get("contract") != TERMINAL_WORKPLAN_CONTRACT:
        raise MCTSPortfolioESMFoldBridgeError("unsupported bridge output contract")
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = Path(project_root).resolve() / "cache" / "mcts_portfolio_esmfold_workplans"
    root.mkdir(parents=True, exist_ok=True)
    path = root / f"{digest}.json"
    if path.exists() and path.read_bytes() != payload:
        raise MCTSPortfolioESMFoldBridgeError("content-addressed bridge collision")
    if not path.exists():
        temporary = path.with_name(f".{path.name}.tmp")
        temporary.write_bytes(payload)
        temporary.replace(path)
    return path, digest, path.read_bytes() == payload
PY

    cat >"$payload/scripts/data/build_mcts_portfolio_esmfold_workplan.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/mcts/test_portfolio_esmfold_bridge.py" <<'PY'
from foldbindrl.mcts.portfolio_esmfold_bridge import (
    build_mcts_portfolio_esmfold_workplan,
)


def _portfolio():
    sequence = "ACDEFGHIKLMNPQRSTVWY"
    candidate_id, root_id = "a" * 64, "b" * 64
    return {
        "contract": "mcts-terminal-candidate-portfolio-v1",
        "target_id": "target",
        "portfolio_fingerprint": "c" * 64,
        "config": {
            "esmfold_num_recycles": 4,
            "esmfold_chunk_size": 128,
            "esmfold_max_tokens_per_batch": 1024,
        },
        "selected_candidate_count": 1,
        "unique_monomer_sequence_count": 1,
        "candidates": [{
            "candidate_id": candidate_id, "root_id": root_id,
            "sequence": sequence,
            "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH",
        }],
        "monomer_requests": [{
            "request_id": "d" * 64, "sequence": sequence,
            "candidate_ids": [candidate_id], "execution_status": "PENDING",
        }],
        "monomer_evaluation_status": "PENDING_ESMFOLD",
        "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
        "native_terminal_tree_backup_count": 0,
        "rl_replay_record_count": 0,
    }


def test_bridge_preserves_sequence_deduplication_and_blocks_downstream(tmp_path):
    document = build_mcts_portfolio_esmfold_workplan(
        _portfolio(), project_root=tmp_path, source_portfolio_sha256="e" * 64,
    )
    assert document["monomer_prediction_request_count"] == 1
    assert document["monomer_requests"][0]["root_ids"] == ["b" * 64]
    assert document["real_boltz_execution_status"] == "BLOCKED_BY_MONOMER_GATE"
    assert document["mcts_backup_count"] == 0


def test_bridge_rejects_request_candidate_binding_drift(tmp_path):
    portfolio = _portfolio()
    portfolio["monomer_requests"][0]["candidate_ids"] = ["f" * 64]
    try:
        build_mcts_portfolio_esmfold_workplan(
            portfolio, project_root=tmp_path, source_portfolio_sha256="e" * 64,
        )
    except ValueError as error:
        assert "binding differs" in str(error)
    else:
        raise AssertionError("candidate binding drift was accepted")
PY

    cat >"$payload/docs/architecture/mcts_portfolio_esmfold_bridge.md" <<'MD'
# MCTS portfolio ESMFold bridge

Stage 10AM converts a diversity-selected MCTS terminal candidate portfolio into
the already audited Stage 10X ESMFold execution contract. It does not implement a
second model runner and does not create terminal rewards, backups, policy targets,
or replay records.

The bridge validates portfolio provenance, preserves sequence-level deduplication,
binds every sequence to its candidate and root identities, computes the canonical
ESMFold cache key, and keeps Boltz complex prediction blocked by the scaffold-
conditioned monomer gate. The installed Stage 10X R2 runner remains authoritative
for PDB sequence checking and residue-identity DSSP alignment.
MD

    mkdir -p \
        "$project/src/foldbindrl/mcts" \
        "$project/scripts/data" \
        "$project/tests/unit/mcts" \
        "$project/docs/architecture"
    install -m 0644 "$payload/src/foldbindrl/mcts/portfolio_esmfold_bridge.py" \
        "$project/src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
    install -m 0750 "$payload/scripts/data/build_mcts_portfolio_esmfold_workplan.py" \
        "$project/scripts/data/build_mcts_portfolio_esmfold_workplan.py"
    install -m 0644 "$payload/tests/unit/mcts/test_portfolio_esmfold_bridge.py" \
        "$project/tests/unit/mcts/test_portfolio_esmfold_bridge.py"
    install -m 0644 "$payload/docs/architecture/mcts_portfolio_esmfold_bridge.md" \
        "$project/docs/architecture/mcts_portfolio_esmfold_bridge.md"

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/mcts/test_portfolio_esmfold_bridge.py" \
        "$project/tests/unit/workers/test_terminal_esmfold_dssp_alignment.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AM_STATUS=FAIL\nRC=942\nTEST_RC=%s\nREASON=PORTFOLIO_BRIDGE_OR_DSSP_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 942
    fi
    printf '%s\n' \
        'STAGE_10AM_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'MCTS_PORTFOLIO_ESMFOLD_BRIDGE_READY=true' \
        'SEQUENCE_DEDUPLICATION_PRESERVED=true' \
        'CONTENT_ADDRESSED_MONOMER_CACHE_REUSED=true' \
        'STAGE_10X_R2_DSSP_IDENTITY_ALIGNMENT_REUSED=true' \
        'GPU3_ESMFOLD_EXECUTION_PENDING=true' \
        'REAL_BOLTZ_EXECUTION_BLOCKED_BY_MONOMER_GATE=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
