"""Known-packing positive controls for the real on-demand packing provider."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from .on_demand_packing_contract import OnDemandPackingRequest


@dataclass(frozen=True, slots=True)
class KnownPackingPositiveControl:
    request: OnDemandPackingRequest
    source_packing_fingerprint: str
    source_packing_rank: int
    source_packing_score: float
    source_packed_position_count: int


def _first_valid_donor(
    *, target: str, parent: str, position: int, order: str,
    legal_mask: Sequence[Sequence[object]],
    opportunity: Sequence[Sequence[object]],
) -> str | None:
    candidates = [parent]
    candidates.extend(
        order[index]
        for index, allowed in enumerate(legal_mask[position])
        if bool(allowed) and float(opportunity[position][index]) > 0.0
    )
    for amino_acid in candidates:
        if amino_acid != target and amino_acid in order:
            return amino_acid
    return None


def build_known_packing_positive_controls(
    *, generalized_contexts: Mapping[str, Any],
    verified_contexts: Mapping[str, Any], request_limit: int = 32,
) -> tuple[KnownPackingPositiveControl, ...]:
    """Build one-step proposals whose resulting sequence has known packing support."""
    if request_limit < 1:
        raise ValueError("positive-control request limit must be positive")
    sources = generalized_contexts.get("contexts")
    statics = generalized_contexts.get("scaffolds")
    verified = verified_contexts.get("contexts")
    if not all(isinstance(value, list) for value in (sources, statics, verified)):
        raise ValueError("positive-control context inventories are absent")
    source_by_id = {str(value["context_id"]): value for value in sources}
    static_by_id = {str(value["scaffold_static_id"]): value for value in statics}
    result: list[KnownPackingPositiveControl] = []
    observed_requests: set[str] = set()
    ordered_contexts = sorted(
        verified,
        key=lambda value: (int(value.get("packing_rank", 10**9)), str(value["context_id"])),
    )
    for context in ordered_contexts:
        source = source_by_id.get(str(context.get("source_context_id", "")))
        if source is None:
            raise ValueError("verified context source is absent")
        static = static_by_id.get(str(source.get("scaffold_static_id", "")))
        if static is None:
            raise ValueError("verified context static scaffold is absent")
        parent = str(context["parent_sequence"])
        order = str(context["amino_acid_order"])
        legal_mask = static["legal_action_mask"]
        opportunity = source["interaction_opportunity"]
        alternatives = sorted(
            context["packing_alternatives"],
            key=lambda value: (
                -int(value["packed_position_count"]),
                -float(value["packing_score"]),
                str(value["packing_fingerprint"]),
            ),
        )
        for alternative in alternatives:
            proposed_values = list(parent)
            assignments = sorted(
                alternative["assignments"],
                key=lambda value: int(value["residue_index_zero_based"]),
            )
            for assignment in assignments:
                proposed_values[int(assignment["residue_index_zero_based"])] = str(
                    assignment["amino_acid"]
                )
            proposed = "".join(proposed_values)
            for assignment in assignments:
                position = int(assignment["residue_index_zero_based"])
                target = str(assignment["amino_acid"])
                if position <= 0 or position >= len(proposed) - 1:
                    continue
                donor = _first_valid_donor(
                    target=target, parent=parent[position], position=position, order=order,
                    legal_mask=legal_mask, opportunity=opportunity,
                )
                if donor is None:
                    continue
                current_values = list(proposed)
                current_values[position] = donor
                request = OnDemandPackingRequest.create(
                    context_id=str(context["context_id"]),
                    scaffold_id=str(context["scaffold_id"]),
                    pose_id=str(context["pose_id"]),
                    current_sequence="".join(current_values),
                    position=position,
                    target_amino_acid=target,
                    remaining_budget=12,
                    mutation_history=(),
                )
                if request.request_fingerprint in observed_requests:
                    continue
                observed_requests.add(request.request_fingerprint)
                result.append(KnownPackingPositiveControl(
                    request=request,
                    source_packing_fingerprint=str(alternative["packing_fingerprint"]),
                    source_packing_rank=int(context.get("packing_rank", 0)),
                    source_packing_score=float(alternative["packing_score"]),
                    source_packed_position_count=int(alternative["packed_position_count"]),
                ))
                if len(result) >= request_limit:
                    return tuple(result)
    if not result:
        raise ValueError("no one-step known-packing positive controls were found")
    return tuple(result)
