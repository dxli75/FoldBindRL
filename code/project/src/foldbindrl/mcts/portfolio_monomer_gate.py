"""Content-addressed MCTS portfolio monomer-gate evidence."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT = "mcts-portfolio-scaffold-conditioned-monomer-gate-v1"


class MCTSPortfolioMonomerGateError(ValueError):
    pass


def candidate_request_bindings(
    candidates: Sequence[Mapping[str, Any]],
    monomer_requests: Sequence[Mapping[str, Any]],
) -> dict[str, str]:
    candidate_ids = {str(value.get("candidate_id", "")) for value in candidates}
    if "" in candidate_ids or len(candidate_ids) != len(candidates):
        raise MCTSPortfolioMonomerGateError("candidate identities are empty or duplicated")
    bindings: dict[str, str] = {}
    for request in monomer_requests:
        request_key = str(request.get("request_cache_key", ""))
        if len(request_key) != 64:
            raise MCTSPortfolioMonomerGateError("monomer request cache key is invalid")
        for candidate_id in request.get("candidate_ids", []):
            candidate_id = str(candidate_id)
            if candidate_id not in candidate_ids or candidate_id in bindings:
                raise MCTSPortfolioMonomerGateError("candidate/request binding is unknown or duplicated")
            bindings[candidate_id] = request_key
    if set(bindings) != candidate_ids:
        raise MCTSPortfolioMonomerGateError("monomer requests do not cover every candidate")
    return bindings


def resolve_verified_source_context(
    candidate: Mapping[str, Any], *,
    verified_by_id: Mapping[str, Mapping[str, Any]],
    source_by_id: Mapping[str, Mapping[str, Any]],
    static_by_id: Mapping[str, Mapping[str, Any]],
) -> tuple[Mapping[str, Any], Mapping[str, Any], Mapping[str, Any]]:
    """Resolve verified-context identity without confusing it with source context identity."""
    verified = verified_by_id.get(str(candidate.get("context_id", "")))
    if verified is None:
        raise MCTSPortfolioMonomerGateError("candidate verified context is absent")
    if verified.get("pose_id") != candidate.get("pose_id") \
            or verified.get("scaffold_id") != candidate.get("scaffold_id"):
        raise MCTSPortfolioMonomerGateError("candidate/verified context geometry identity differs")
    source = source_by_id.get(str(verified.get("source_context_id", "")))
    if source is None:
        raise MCTSPortfolioMonomerGateError("verified context source is absent")
    if source.get("pose_id") != verified.get("pose_id") \
            or source.get("scaffold_id") != verified.get("scaffold_id") \
            or source.get("scaffold_static_id") != verified.get("scaffold_static_id"):
        raise MCTSPortfolioMonomerGateError("verified/source context provenance differs")
    static = static_by_id.get(str(verified.get("scaffold_static_id", "")))
    if static is None or static.get("scaffold_id") != verified.get("scaffold_id"):
        raise MCTSPortfolioMonomerGateError("verified context static scaffold is absent or differs")
    return verified, source, static


class MCTSPortfolioMonomerGateStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "mcts_portfolio_monomer_gates"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str, bool]:
        if document.get("contract") != MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT:
            raise MCTSPortfolioMonomerGateError("unsupported MCTS portfolio monomer-gate contract")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise MCTSPortfolioMonomerGateError("content-addressed monomer-gate collision")
        if not output.exists():
            temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return output, digest, sha256_file(output) == digest
