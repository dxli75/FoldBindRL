from __future__ import annotations

from dataclasses import asdict, dataclass
import hashlib
import json
from typing import Any, Mapping

CONTRACT = "stage121r0u-enriched-adaptive-shadow-observation-v1"
PREQUERY_REASONS = frozenset({
    "REJECT_TOPOLOGY_LEGAL_MASK",
    "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
    "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",
})

def _sha(value: Mapping[str, Any]) -> str:
    raw = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(raw).hexdigest()

def _fp(value: str, name: str) -> str:
    value = str(value)
    if len(value) != 64 or any(c not in "0123456789abcdef" for c in value):
        raise ValueError(f"{name} must be a lowercase SHA256")
    return value

@dataclass(frozen=True)
class SearchActionProvenance:
    context_id: str
    root_id: str
    node_id: str
    current_sequence_fingerprint: str
    position: int
    target_amino_acid: str
    mutation_depth: int
    input_fingerprint: str | None = None
    packing_feature_fingerprint: str | None = None
    policy_action_view_fingerprint: str | None = None
    packing_features_current: bool | None = None

    def __post_init__(self) -> None:
        _fp(self.root_id, "root_id")
        _fp(self.node_id, "node_id")
        _fp(self.current_sequence_fingerprint, "current_sequence_fingerprint")
        if self.position < 0 or self.mutation_depth < 0:
            raise ValueError("position and mutation_depth must be nonnegative")
        if len(self.target_amino_acid) != 1:
            raise ValueError("target_amino_acid must use one-letter code")
        for value, name in (
            (self.input_fingerprint, "input_fingerprint"),
            (self.packing_feature_fingerprint, "packing_feature_fingerprint"),
            (self.policy_action_view_fingerprint, "policy_action_view_fingerprint"),
        ):
            if value is not None:
                _fp(value, name)
        if self.packing_features_current is not None and not isinstance(self.packing_features_current, bool):
            raise ValueError("packing_features_current must be boolean or None")

@dataclass(frozen=True)
class DynamicAtomFeaturePayload:
    evidence_state: str
    retained_candidate_count: int
    nonempty_sidechain_expansion_count: int
    coarse_pass_count: int
    directional_pass_count: int
    proposed_rotamer_count: int
    evaluated_candidate_count: int
    best_nonclashing_anchor_excess_angstrom: float | None
    minimum_receptor_distance_angstrom: float | None
    minimum_scaffold_distance_angstrom: float | None
    all_top_candidates_clash: bool

    @property
    def atom_level_evidence_complete(self) -> bool:
        return self.evidence_state in {"FEASIBLE", "INFEASIBLE_BOUNDED"}

@dataclass(frozen=True)
class EnrichedShadowObservation:
    source_observation_fingerprint: str
    request_fingerprint: str
    geometry_fingerprint: str
    adaptive_provider_id: str
    initial_decision_reason: str
    provenance: SearchActionProvenance
    feature_payload: DynamicAtomFeaturePayload | None
    cache_source: str
    second_tier_called: bool
    rescued_feasible_in_shadow: bool
    observation_fingerprint: str
    contract: str = CONTRACT

    @classmethod
    def create(cls, **kwargs: Any) -> "EnrichedShadowObservation":
        kwargs = dict(kwargs)
        for key in ("source_observation_fingerprint", "request_fingerprint", "geometry_fingerprint"):
            kwargs[key] = _fp(kwargs[key], key)
        if kwargs["initial_decision_reason"] in PREQUERY_REASONS and kwargs.get("feature_payload") is not None:
            if kwargs["feature_payload"].atom_level_evidence_complete:
                raise ValueError("pre-query rejection cannot carry an atom-level physical label")
        if kwargs.get("rescued_feasible_in_shadow") and not kwargs.get("second_tier_called"):
            raise ValueError("shadow rescue requires a second-tier call")
        body = dict(kwargs)
        body["contract"] = CONTRACT
        body["provenance"] = asdict(kwargs["provenance"])
        body["feature_payload"] = asdict(kwargs["feature_payload"]) if kwargs.get("feature_payload") else None
        body.pop("observation_fingerprint", None)
        kwargs["observation_fingerprint"] = _sha(body)
        return cls(**kwargs)

    @property
    def model_feature_eligible(self) -> bool:
        return self.feature_payload is not None and self.feature_payload.atom_level_evidence_complete

    @property
    def hard_mask_eligible(self) -> bool:
        return False  # bounded evidence remains soft; exhaustive proof is a later contract

    def to_document(self) -> dict[str, Any]:
        value = asdict(self)
        return value
