"""Reconcile design-time packing/anchor intent with observed complex chemistry."""

from __future__ import annotations

import hashlib
from collections.abc import Mapping, Sequence
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical


ANCHOR_REALIZATION_CONTRACT = "predicted-complex-anchor-realization-v1"


class AnchorRealizationError(ValueError):
    pass


def _receptor_label(receptor_residue_id: str) -> str:
    values = str(receptor_residue_id).split(":")
    if len(values) != 3 or values[0] != "A" or not values[1]:
        raise AnchorRealizationError("design anchor receptor identity is invalid")
    return values[1]


def _observed_matches(expected: Mapping[str, Any], observed: Mapping[str, Any]) -> bool:
    if str(observed.get("receptor_residue_label")) != _receptor_label(
        str(expected["receptor_residue_id"])
    ) or str(observed.get("binder_residue_label")) != str(expected["binder_residue_label"]):
        return False
    kind = str(expected["interaction_kind"])
    observed_kind = str(observed.get("kind"))
    if kind == "HYDROGEN_BOND_ACCEPTOR":
        return observed_kind == "HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE" \
            and observed.get("donor_chain") == "BINDER"
    if kind == "HYDROGEN_BOND_DONOR":
        return observed_kind == "HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE" \
            and observed.get("donor_chain") == "RECEPTOR"
    if kind in {"NEGATIVE_CHARGE", "POSITIVE_CHARGE"}:
        return observed_kind == "SALT_BRIDGE_CANDIDATE"
    if kind == "HYDROPHOBIC":
        return observed_kind == "HYDROPHOBIC_CONTACT"
    if kind == "AROMATIC":
        return observed_kind == "AROMATIC_CONTACT"
    raise AnchorRealizationError(f"unsupported design interaction kind: {kind}")


def _alternative_intents(
    alternative: Mapping[str, Any], nodes: Mapping[str, Mapping[str, Any]],
) -> list[dict[str, Any]]:
    intents = []
    for assignment in alternative.get("assignments", []):
        node = nodes.get(str(assignment["node_id"]))
        if node is None:
            raise AnchorRealizationError("packing alternative refers to an unknown node")
        if str(node["residue_label"]) != str(assignment["residue_label"]) \
                or str(node["amino_acid"]) != str(assignment["amino_acid"]):
            raise AnchorRealizationError("verified assignment and packing node differ")
        for interaction in node.get("passed_interactions", []):
            intents.append({
                "node_id": str(node["node_id"]),
                "binder_residue_label": str(node["residue_label"]),
                "binder_amino_acid": str(node["amino_acid"]),
                "anchor_id": str(interaction["anchor_id"]),
                "interaction_kind": str(interaction["interaction_kind"]),
                "receptor_residue_id": str(interaction["receptor_residue_id"]),
                "design_geometry_score": float(interaction["interaction_geometry_score"]),
            })
    unique = {
        (value["node_id"], value["anchor_id"], value["interaction_kind"]): value
        for value in intents
    }
    return [unique[key] for key in sorted(unique)]


def evaluate_root_anchor_realization(
    *,
    root: Mapping[str, Any],
    verified_context: Mapping[str, Any],
    packing_context: Mapping[str, Any],
    observed_interactions: Sequence[Mapping[str, Any]],
) -> dict[str, Any]:
    if str(root["context_id"]) != str(verified_context["context_id"]) \
            or str(root["source_context_id"]) != str(packing_context["context_id"]) \
            or str(verified_context["source_context_id"]) != str(packing_context["context_id"]):
        raise AnchorRealizationError("root, verified context, and packing context identities differ")
    alternatives = {
        str(value["packing_fingerprint"]): value
        for value in verified_context.get("packing_alternatives", [])
    }
    nodes = {str(value["node_id"]): value for value in packing_context.get("nodes", [])}
    compatible = tuple(sorted(str(value) for value in root.get("compatible_packing_fingerprints", [])))
    if not compatible or any(value not in alternatives for value in compatible):
        raise AnchorRealizationError("root compatible packing inventory differs")
    evaluations = []
    for fingerprint in compatible:
        alternative = alternatives[fingerprint]
        intents = _alternative_intents(alternative, nodes)
        if not intents:
            # Reward V4 no-anchor objective: a packing alternative without legacy
            # directional intent is valid search evidence.  Preserve anchor as a
            # zero-valued diagnostic instead of aborting the reward transaction.
            evaluations.append({
                "packing_fingerprint": fingerprint,
                "packing_score": float(alternative["packing_score"]),
                "packed_position_count": int(alternative["packed_position_count"]),
                "expected_anchor_intent_count": 0,
                "realized_anchor_intent_count": 0,
                "anchor_realization_fraction": 0.0,
                "weighted_anchor_realization": 0.0,
                "expected_anchor_position_count": 0,
                "realized_anchor_position_count": 0,
                "anchor_position_realization_fraction": 0.0,
                "anchor_intents": [],
            })
            continue
        weights = [max(1e-6, float(value["design_geometry_score"])) for value in intents]
        matched_observed_indices: list[int | None] = [None] * len(intents)
        unused_observed_indices = set(range(len(observed_interactions)))
        # One observed atom-level contact may realize at most one design intent.
        # Matching is grouped only by residue pair, interaction kind and donor role,
        # so descending design weight is an exact maximum-weight assignment per group.
        for intent_index in sorted(
            range(len(intents)), key=lambda index: (-weights[index], index),
        ):
            matches = [
                observed_index for observed_index in sorted(unused_observed_indices)
                if _observed_matches(intents[intent_index], observed_interactions[observed_index])
            ]
            if matches:
                matched_observed_indices[intent_index] = matches[0]
                unused_observed_indices.remove(matches[0])
        realized = [value is not None for value in matched_observed_indices]
        expected_positions = {value["binder_residue_label"] for value in intents}
        realized_positions = {
            value["binder_residue_label"] for value, passed in zip(intents, realized, strict=True)
            if passed
        }
        realized_details = [{
            **value,
            "realized": passed,
            "matched_observed_interaction_index": observed_index,
        } for value, passed, observed_index in zip(
            intents, realized, matched_observed_indices, strict=True,
        )]
        evaluations.append({
            "packing_fingerprint": fingerprint,
            "packing_score": float(alternative["packing_score"]),
            "packed_position_count": int(alternative["packed_position_count"]),
            "expected_anchor_intent_count": len(intents),
            "realized_anchor_intent_count": sum(realized),
            "anchor_realization_fraction": sum(realized) / len(intents),
            "weighted_anchor_realization": (
                sum(weight for weight, passed in zip(weights, realized, strict=True) if passed)
                / sum(weights)
            ),
            "expected_anchor_position_count": len(expected_positions),
            "realized_anchor_position_count": len(realized_positions),
            "anchor_position_realization_fraction": len(realized_positions) / len(expected_positions),
            "anchor_intents": realized_details,
        })
    evaluations.sort(key=lambda value: (
        -float(value["weighted_anchor_realization"]),
        -float(value["anchor_realization_fraction"]),
        -int(value["realized_anchor_position_count"]),
        -float(value["packing_score"]),
        value["packing_fingerprint"],
    ))
    best = evaluations[0]
    core = {
        "contract": ANCHOR_REALIZATION_CONTRACT,
        "root_id": str(root["root_id"]),
        "context_id": str(root["context_id"]),
        "source_context_id": str(root["source_context_id"]),
        "sequence": str(root["sequence"]),
        "compatible_packing_count": len(evaluations),
        "best_realized_packing_fingerprint": best["packing_fingerprint"],
        "anchor_realization_fraction": best["anchor_realization_fraction"],
        "weighted_anchor_realization": best["weighted_anchor_realization"],
        "anchor_position_realization_fraction": best["anchor_position_realization_fraction"],
        "packing_alternative_realizations": evaluations,
        "selection_semantics": "BEST_REALIZED_SEQUENCE_COMPATIBLE_PACKING_FROM_UNCOMMITTED_ROOT_STATE",
        "score_is_affinity": False,
    }
    return {**core, "realization_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
