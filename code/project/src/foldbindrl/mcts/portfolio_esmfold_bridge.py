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
