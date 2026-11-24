"""Cross-generation terminal portfolio exclusion index."""
from __future__ import annotations

import hashlib
from collections.abc import Mapping, Sequence
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical

CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT = (
    "mcts-cross-generation-portfolio-exclusion-index-v1"
)
COMPLEX_EVALUATION_IDENTITY_CONTRACT = "mcts-complex-evaluation-identity-v1"
TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT = "mcts-terminal-candidate-portfolio-v1"


class CrossGenerationPortfolioIndexError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def stable_complex_evaluation_identity(*, context_id: str, sequence: str) -> str:
    """Stable identity = context_id + sequence; excludes cycle-local candidate_id."""
    context = str(context_id).strip()
    seq = str(sequence).strip()
    if len(context) != 64:
        raise CrossGenerationPortfolioIndexError("context_id must be a 64-character identity")
    if not seq:
        raise CrossGenerationPortfolioIndexError("sequence must not be empty")
    return _sha({
        "contract": COMPLEX_EVALUATION_IDENTITY_CONTRACT,
        "context_id": context,
        "sequence": seq,
    })


def build_cross_generation_portfolio_exclusion_index(
    *, target_id: str, source_portfolios: Sequence[tuple[str, Mapping[str, Any]]]
) -> dict[str, Any]:
    target = str(target_id).strip()
    if not target:
        raise CrossGenerationPortfolioIndexError("target_id must not be empty")
    if not source_portfolios:
        raise CrossGenerationPortfolioIndexError("at least one historical portfolio is required")

    digests: list[str] = []
    identities: set[str] = set()
    historical_candidate_count = 0

    for digest, portfolio in source_portfolios:
        digest = str(digest)
        if len(digest) != 64:
            raise CrossGenerationPortfolioIndexError("source portfolio digest is invalid")
        if portfolio.get("contract") != TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT:
            raise CrossGenerationPortfolioIndexError("historical portfolio contract differs")
        if str(portfolio.get("target_id")) != target:
            raise CrossGenerationPortfolioIndexError("historical portfolio target differs")
        rows = portfolio.get("candidates")
        if not isinstance(rows, Sequence) or isinstance(rows, (str, bytes)):
            raise CrossGenerationPortfolioIndexError("historical candidate inventory is invalid")
        digests.append(digest)
        for row in rows:
            if not isinstance(row, Mapping):
                raise CrossGenerationPortfolioIndexError("historical candidate record is invalid")
            historical_candidate_count += 1
            identities.add(stable_complex_evaluation_identity(
                context_id=str(row["context_id"]), sequence=str(row["sequence"])
            ))

    core = {
        "contract": CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
        "target_id": target,
        "identity_contract": COMPLEX_EVALUATION_IDENTITY_CONTRACT,
        "identity_semantics": "CONTEXT_ID_PLUS_SEQUENCE",
        "source_portfolio_sha256s": sorted(set(digests)),
        "source_portfolio_count": len(set(digests)),
        "historical_candidate_count": historical_candidate_count,
        "unique_complex_evaluation_identity_count": len(identities),
        "complex_evaluation_identities": sorted(identities),
        "exclude_exact_context_sequence_only": True,
        "exclude_entire_root": False,
        "exclude_entire_scaffold": False,
        "exclude_entire_pose": False,
    }
    return {**core, "index_fingerprint": _sha(core)}


def validate_cross_generation_portfolio_exclusion_index(
    document: Mapping[str, Any], *, expected_target_id: str | None = None
) -> frozenset[str]:
    if document.get("contract") != CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT:
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion contract differs")
    if document.get("identity_contract") != COMPLEX_EVALUATION_IDENTITY_CONTRACT \
            or document.get("identity_semantics") != "CONTEXT_ID_PLUS_SEQUENCE":
        raise CrossGenerationPortfolioIndexError("cross-generation identity semantics differ")
    if expected_target_id is not None and str(document.get("target_id")) != str(expected_target_id):
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion target differs")
    rows = document.get("complex_evaluation_identities")
    if not isinstance(rows, Sequence) or isinstance(rows, (str, bytes)):
        raise CrossGenerationPortfolioIndexError("cross-generation identity inventory is invalid")
    identities = frozenset(str(value) for value in rows)
    if len(identities) != len(rows) or any(len(value) != 64 for value in identities):
        raise CrossGenerationPortfolioIndexError("cross-generation identity inventory differs")
    core = {key: value for key, value in document.items() if key != "index_fingerprint"}
    if str(document.get("index_fingerprint")) != _sha(core):
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion fingerprint differs")
    return identities
