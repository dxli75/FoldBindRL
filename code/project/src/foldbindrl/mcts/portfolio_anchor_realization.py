"""Construct an audited packing-root view for a dynamic MCTS terminal candidate."""

from __future__ import annotations

from typing import Any, Mapping


MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT = "mcts-portfolio-anchor-realization-v1"


class MCTSPortfolioAnchorRealizationError(ValueError):
    pass


def candidate_packing_root_view(
    candidate: Mapping[str, Any],
    *,
    seed_root: Mapping[str, Any],
    verified_context: Mapping[str, Any],
    packing_context: Mapping[str, Any],
) -> dict[str, Any]:
    if str(candidate.get("root_id", "")) != str(seed_root.get("root_id", "")) \
            or str(candidate.get("context_id", "")) != str(seed_root.get("context_id", "")) \
            or str(verified_context.get("context_id", "")) != str(seed_root.get("context_id", "")) \
            or str(verified_context.get("source_context_id", "")) != str(seed_root.get("source_context_id", "")) \
            or str(packing_context.get("context_id", "")) != str(seed_root.get("source_context_id", "")):
        raise MCTSPortfolioAnchorRealizationError("candidate packing-root context identity differs")
    sequence = str(candidate.get("sequence", ""))
    fingerprints = tuple(sorted({
        str(value) for value in candidate.get("terminal_compatible_packing_fingerprints", [])
    }))
    alternatives = {
        str(value.get("packing_fingerprint", "")): value
        for value in verified_context.get("packing_alternatives", [])
    }
    if not sequence or not fingerprints or any(value not in alternatives for value in fingerprints):
        raise MCTSPortfolioAnchorRealizationError("candidate terminal packing inventory differs")
    nodes = {str(value.get("node_id", "")): value for value in packing_context.get("nodes", [])}
    for fingerprint in fingerprints:
        alternative = alternatives[fingerprint]
        for assignment in alternative.get("assignments", []):
            node = nodes.get(str(assignment.get("node_id", "")))
            label = str(assignment.get("residue_label", ""))
            amino_acid = str(assignment.get("amino_acid", ""))
            if node is None or not label.isdigit() \
                    or str(node.get("residue_label", "")) != label \
                    or str(node.get("amino_acid", "")) != amino_acid:
                raise MCTSPortfolioAnchorRealizationError("packing assignment identity differs")
            position = int(label)
            if position < 1 or position > len(sequence) or sequence[position - 1] != amino_acid:
                raise MCTSPortfolioAnchorRealizationError(
                    "dynamic candidate sequence is incompatible with terminal packing"
                )
    return {
        "root_id": str(seed_root["root_id"]),
        "context_id": str(seed_root["context_id"]),
        "source_context_id": str(seed_root["source_context_id"]),
        "sequence": sequence,
        "compatible_packing_fingerprints": list(fingerprints),
    }
