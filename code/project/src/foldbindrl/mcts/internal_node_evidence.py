'''Content-addressed evidence for Policy inference and on-demand packing proposals.'''

from __future__ import annotations

import hashlib
import math
import re
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


PROVIDER_DECISION_EVIDENCE_CONTRACT = "on-demand-provider-decision-evidence-v1"
INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT = "internal-node-inference-evidence-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InternalNodeEvidenceError(ValueError):
    '''Raised when persisted search evidence is incomplete or inconsistent.'''


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InternalNodeEvidenceError(
            f"{label} must be a lowercase SHA256 identity"
        )
    return result


def _finite_nonnegative(value: object, label: str) -> float:
    result = float(value)
    if not math.isfinite(result) or result < 0.0:
        raise InternalNodeEvidenceError(f"{label} must be finite and non-negative")
    return result


def build_provider_decision_evidence(
    *,
    request: Any,
    decision: Any,
    geometry_fingerprint: str,
) -> dict[str, Any]:
    request_fingerprint = _hash(request.request_fingerprint, "request fingerprint")
    decision_fingerprint = _hash(decision.decision_fingerprint, "decision fingerprint")
    geometry_identity = str(geometry_fingerprint).strip()
    if not geometry_identity:
        raise InternalNodeEvidenceError("geometry fingerprint must be non-empty")
    if str(decision.request_fingerprint) != request_fingerprint:
        raise InternalNodeEvidenceError("provider decision/request identity differs")
    packings = tuple(sorted(str(value) for value in decision.packing_fingerprints))
    for value in packings:
        _hash(value, "packing fingerprint")
    feasible = bool(decision.feasible)
    if feasible != bool(packings):
        raise InternalNodeEvidenceError("provider feasibility/packing evidence differs")
    evaluated = int(decision.evaluated_candidate_count)
    if isinstance(decision.evaluated_candidate_count, bool) or evaluated < 0:
        raise InternalNodeEvidenceError("evaluated candidate count is invalid")
    history = [
        [int(value[0]), str(value[1]), str(value[2])]
        for value in request.mutation_history
    ]
    request_identity = {
        "request_fingerprint": request_fingerprint,
        "context_id": str(request.context_id),
        "scaffold_id": str(request.scaffold_id),
        "pose_id": str(request.pose_id),
        "current_sequence": str(request.current_sequence),
        "position": int(request.position),
        "target_amino_acid": str(request.target_amino_acid),
        "remaining_budget": int(request.remaining_budget),
        "mutation_history": history,
        "geometry_fingerprint": geometry_identity,
    }
    decision_summary = {
        "decision_fingerprint": decision_fingerprint,
        "provider_id": str(decision.provider_id),
        "feasible": feasible,
        "reason": str(decision.reason),
        "evaluated_candidate_count": evaluated,
        "packing_fingerprints": list(packings),
    }
    if not decision_summary["provider_id"].strip() or not decision_summary["reason"].strip():
        raise InternalNodeEvidenceError("provider evidence text identity is incomplete")
    core = {
        "contract": PROVIDER_DECISION_EVIDENCE_CONTRACT,
        "request_action_identity": request_identity,
        "decision_evidence": decision_summary,
    }
    return {**core, "evidence_fingerprint": _sha(core)}


def build_internal_node_inference_evidence(
    *,
    task_id: str,
    root_id: str,
    node_id: str,
    packing_runtime_mode: str,
    input_fingerprint: str,
    packing_feature_fingerprint: str,
    policy_action_view_fingerprint: str,
    packing_features_current: bool,
    inference_value: float,
    maximum_proposals: int,
    maximum_branching: int,
    proposals: Sequence[Mapping[str, Any]],
    context_id: str,
    current_sequence: str,
    mutation_history: Sequence[Sequence[Any]],
    remaining_budget: int,
    viable_packing_fingerprints: Sequence[str],
    rotamer_assignments: Sequence[Sequence[Any]],
) -> dict[str, Any]:
    if packing_runtime_mode not in {"ON_DEMAND", "PRECOMPUTED"}:
        raise InternalNodeEvidenceError("packing runtime mode is unsupported")
    input_identity = _hash(input_fingerprint, "input fingerprint")
    packing_identity = _hash(packing_feature_fingerprint, "packing feature fingerprint")
    action_view_identity = _hash(
        policy_action_view_fingerprint, "policy action-view fingerprint"
    )
    node_identity = _hash(node_id, "node id")
    value = float(inference_value)
    if not math.isfinite(value) or not -1.0 <= value <= 1.0:
        raise InternalNodeEvidenceError("inference value is invalid")
    if isinstance(maximum_proposals, bool) or int(maximum_proposals) < 1:
        raise InternalNodeEvidenceError("maximum proposal count is invalid")
    if isinstance(maximum_branching, bool) or int(maximum_branching) < 1:
        raise InternalNodeEvidenceError("maximum branching count is invalid")

    normalized = []
    observed_actions = set()
    for expected_rank, row in enumerate(proposals, start=1):
        rank = int(row["rank"])
        position = int(row["position"])
        amino_acid = str(row["amino_acid"])
        if rank != expected_rank or position < 0 or len(amino_acid) != 1:
            raise InternalNodeEvidenceError("bounded proposal rank/action identity differs")
        action_key = (position, amino_acid)
        if action_key in observed_actions:
            raise InternalNodeEvidenceError("bounded proposal action is duplicated")
        observed_actions.add(action_key)
        probability = _finite_nonnegative(
            row["policy_probability"], "proposal policy probability"
        )
        provider_fingerprint = row.get("provider_evidence_fingerprint")
        if provider_fingerprint is not None:
            provider_fingerprint = _hash(
                provider_fingerprint, "provider evidence fingerprint"
            )
        child_prior = row.get("child_prior")
        if child_prior is not None:
            child_prior = _finite_nonnegative(child_prior, "child prior")
        child_node_id = row.get("child_node_id")
        if child_node_id is not None:
            child_node_id = _hash(child_node_id, "child node id")
        normalized.append({
            "rank": rank,
            "position": position,
            "amino_acid": amino_acid,
            "policy_probability": probability,
            "provider_evaluated": bool(row.get("provider_evaluated", False)),
            "provider_evidence_fingerprint": provider_fingerprint,
            "feasible": (
                None if row.get("feasible") is None else bool(row.get("feasible"))
            ),
            "decision_reason": (
                None if row.get("decision_reason") is None
                else str(row.get("decision_reason"))
            ),
            "evaluated_candidate_count": (
                None if row.get("evaluated_candidate_count") is None
                else int(row.get("evaluated_candidate_count"))
            ),
            "packing_fingerprints": [
                _hash(value, "proposal packing fingerprint")
                for value in row.get("packing_fingerprints", [])
            ],
            "accepted_into_tree": bool(row.get("accepted_into_tree", False)),
            "child_prior": child_prior,
            "child_node_id": child_node_id,
            "tree_outcome": str(row.get("tree_outcome", "UNSPECIFIED")),
        })
    if len(normalized) > int(maximum_proposals):
        raise InternalNodeEvidenceError("proposal evidence exceeds proposal budget")

    core = {
        "contract": INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT,
        "task_id": str(task_id),
        "root_id": str(root_id),
        "node_id": node_identity,
        "packing_runtime_mode": packing_runtime_mode,
        "input_fingerprint": input_identity,
        "packing_feature_fingerprint": packing_identity,
        "policy_action_view_fingerprint": action_view_identity,
        "packing_features_current": bool(packing_features_current),
        "inference_value": value,
        "maximum_proposals": int(maximum_proposals),
        "maximum_branching": int(maximum_branching),
        "proposal_count": len(normalized),
        "proposals": normalized,
        "recoverable_state": {
            "context_id": str(context_id),
            "sequence": str(current_sequence),
            "mutation_history": [
                [int(value[0]), str(value[1]), str(value[2])]
                for value in mutation_history
            ],
            "remaining_budget": int(remaining_budget),
            "viable_packing_fingerprints": [
                _hash(value, "viable packing fingerprint")
                for value in viable_packing_fingerprints
            ],
            "rotamer_assignments": [
                [int(value[0]), str(value[1])] for value in rotamer_assignments
            ],
        },
    }
    state = core["recoverable_state"]
    if not state["context_id"] or not state["sequence"] or state["remaining_budget"] < 1:
        raise InternalNodeEvidenceError("counterfactual state is not continuable")
    core["recoverable_state_sha256"] = _sha(state)
    if not core["task_id"].strip() or not core["root_id"].strip():
        raise InternalNodeEvidenceError("task/root identity is empty")
    return {**core, "evidence_fingerprint": _sha(core)}


__all__ = [
    "INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT",
    "PROVIDER_DECISION_EVIDENCE_CONTRACT",
    "InternalNodeEvidenceError",
    "build_internal_node_inference_evidence",
    "build_provider_decision_evidence",
]
