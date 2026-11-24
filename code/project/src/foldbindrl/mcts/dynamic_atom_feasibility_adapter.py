"""Convert provenance-bound on-demand provider evidence into dynamic features."""
from __future__ import annotations

import math
from typing import Any, Mapping

from .dynamic_atom_feasibility import (
    DynamicAtomFeasibilityEvidence,
    DynamicFeasibilityError,
    EvidenceState,
)


ADAPTER_CONTRACT = "on-demand-provider-to-dynamic-feasibility-adapter-v1"


def _fraction(numerator: int | float, denominator: int) -> float:
    if denominator <= 0:
        return 0.0
    return min(1.0, max(0.0, float(numerator) / float(denominator)))


def _best_anchor_margin_score(candidates: list[Mapping[str, Any]]) -> float:
    margins = []
    for candidate in candidates:
        if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
            continue
        closest = candidate.get("closest_to_satisfied_anchor")
        if not isinstance(closest, Mapping):
            continue
        value = closest.get("distance_excess_angstrom")
        if isinstance(value, (int, float)) and math.isfinite(float(value)):
            margins.append(float(value))
    if not margins:
        return 0.0
    excess = max(0.0, min(margins))
    return 1.0 / (1.0 + excess)


def _minimum_clearance_margin_score(candidates: list[Mapping[str, Any]]) -> float:
    """Best observed minimum clearance, normalized relative to the 1.8 A clash gate."""
    clearances = []
    for candidate in candidates:
        receptor = candidate.get("minimum_receptor_distance_angstrom")
        scaffold = candidate.get("minimum_scaffold_backbone_distance_angstrom")
        values = [
            float(value) for value in (receptor, scaffold)
            if isinstance(value, (int, float)) and math.isfinite(float(value))
        ]
        if values:
            clearances.append(min(values))
    if not clearances:
        return 0.0
    best_margin = max(clearances) - 1.8
    return min(1.0, max(0.0, best_margin / 4.0))


class OnDemandProviderEvidenceAdapter:
    contract = ADAPTER_CONTRACT

    def adapt(
        self,
        *,
        request_action_identity: Mapping[str, Any],
        decision_evidence: Mapping[str, Any],
        proposed_action_trace: Mapping[str, Any],
        authoritative_exhaustion: bool = False,
    ) -> DynamicAtomFeasibilityEvidence:
        position = int(request_action_identity["position"])
        amino_acid = str(request_action_identity["target_amino_acid"])
        if int(proposed_action_trace.get("position", -1)) != position \
                or str(proposed_action_trace.get("amino_acid")) != amino_acid:
            raise DynamicFeasibilityError("request/trace action identity differs")
        candidates_value = proposed_action_trace.get("candidate_metrics")
        if not isinstance(candidates_value, list):
            raise DynamicFeasibilityError("candidate metrics are absent")
        candidates = [value for value in candidates_value if isinstance(value, Mapping)]
        if len(candidates) != len(candidates_value):
            raise DynamicFeasibilityError("candidate metrics contain a non-object")

        provider_id = str(decision_evidence["provider_id"])
        provider_fingerprint = provider_id.rsplit(":", 1)[-1]
        feasible = bool(decision_evidence.get("feasible"))
        available_value = proposed_action_trace.get("source_candidate_count")
        available = (
            int(available_value)
            if isinstance(available_value, int) and available_value >= len(candidates)
            else None
        )
        exhaustive = bool(authoritative_exhaustion)
        if exhaustive and available is None:
            raise DynamicFeasibilityError("authoritative exhaustion lacks a complete candidate inventory")
        if feasible:
            state = EvidenceState.FEASIBLE
        elif exhaustive:
            state = EvidenceState.INFEASIBLE_AUTHORITATIVE
        else:
            state = EvidenceState.INFEASIBLE_BOUNDED

        candidate_count = len(candidates)
        clash_free_count = sum(
            value.get("coarse_status") != "FAIL_HARD_CLASH" for value in candidates
        )
        coarse_pass_count = sum(
            value.get("coarse_status") == "PASS_COARSE_GEOMETRY" for value in candidates
        )
        directional_pass_count = int(proposed_action_trace.get("directional_pass_count", 0))
        packing_fingerprints = decision_evidence.get("packing_fingerprints")
        simultaneous_support = 1.0 if feasible and isinstance(packing_fingerprints, list) \
            and len(packing_fingerprints) > 0 else 0.0

        return DynamicAtomFeasibilityEvidence.create(
            context_id=str(request_action_identity["context_id"]),
            current_sequence=str(request_action_identity["current_sequence"]),
            position=position,
            target_amino_acid=amino_acid,
            geometry_fingerprint=str(request_action_identity["geometry_fingerprint"]),
            provider_id=provider_id,
            provider_config_fingerprint=provider_fingerprint,
            state=state,
            reason=str(decision_evidence.get("reason", "")),
            evaluated_candidate_count=candidate_count,
            available_candidate_count=available,
            clash_free_fraction=_fraction(clash_free_count, candidate_count),
            anchor_reachable_fraction=_fraction(coarse_pass_count, candidate_count),
            directional_pass_fraction=_fraction(directional_pass_count, candidate_count),
            simultaneous_support_fraction=simultaneous_support,
            best_anchor_margin_score=_best_anchor_margin_score(candidates),
            minimum_clearance_margin_score=_minimum_clearance_margin_score(candidates),
            authoritative_exhaustion=exhaustive,
        )
