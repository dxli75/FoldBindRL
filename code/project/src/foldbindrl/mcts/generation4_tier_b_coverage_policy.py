from __future__ import annotations

from collections import Counter
from collections.abc import Mapping, Sequence
from typing import Any

CONTRACT = "generation4-tier-b-physical-zero-hit-coverage-policy-v1"

class TierBCoveragePolicyError(RuntimeError):
    pass

def qualify_tier_b_batch(*, tasks: Sequence[Mapping[str, Any]], internal_node_evidence: Sequence[Mapping[str, Any]], terminal_requests: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
    tier_b = {str(x["root_id"]) for x in tasks if str(x.get("root_tier")) == "TIER_B_UNVERIFIED_QUERYABLE"}
    if not tier_b:
        raise TierBCoveragePolicyError("Tier B task authority is empty")
    reasons = Counter(); evaluated = provider_calls = feasible = accepted = 0; observed = set()
    for record in internal_node_evidence:
        root_id = str(record.get("root_id", ""))
        if root_id not in tier_b:
            continue
        observed.add(root_id)
        for proposal in record.get("proposals", []):
            if bool(proposal.get("provider_evaluated")):
                provider_calls += 1
            evaluated += int(proposal.get("evaluated_candidate_count") or 0)
            feasible += int(proposal.get("feasible") is True)
            accepted += int(bool(proposal.get("accepted_into_tree")))
            reasons[str(proposal.get("decision_reason") or "NO_DECISION_REASON")] += 1
    if observed != tier_b:
        raise TierBCoveragePolicyError("Tier B physical evidence coverage is incomplete")
    if provider_calls < 1 or evaluated < 1:
        raise TierBCoveragePolicyError("Tier B provider was not physically exercised")
    if feasible or accepted:
        disposition = "POSITIVE_TIER_B_CANDIDATES_REQUIRE_TERMINAL_FANOUT"
    else:
        allowed = {
            "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
            "REJECT_PROPOSED_ROTAMER_GEOMETRY",
            "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",
            "REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS",
        }
        unknown = set(reasons) - allowed
        if unknown:
            raise TierBCoveragePolicyError("unqualified Tier B rejection reasons: " + ",".join(sorted(unknown)))
        disposition = "PHYSICALLY_EVALUATED_ZERO_HIT_BATCH_CONTINUE_COVERAGE"
    return {
        "contract": CONTRACT,
        "status": "PASS",
        "tier_b_root_count": len(tier_b),
        "tier_b_evidence_root_count": len(observed),
        "provider_evaluated_count": provider_calls,
        "evaluated_rotamer_candidate_count": evaluated,
        "feasible_action_count": feasible,
        "accepted_action_count": accepted,
        "decision_reason_counts": dict(sorted(reasons.items())),
        "terminal_candidates_fabricated": False,
        "negative_physical_evidence_must_be_preserved": True,
        "coverage_commit_eligible": True,
        "disposition": disposition,
    }

__all__ = ["CONTRACT", "TierBCoveragePolicyError", "qualify_tier_b_batch"]
