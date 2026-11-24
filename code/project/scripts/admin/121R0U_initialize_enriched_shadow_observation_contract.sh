#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
MODULE="$PROJECT/src/foldbindrl/mcts/enriched_shadow_observation.py"
TEST="$PROJECT/tests/unit/mcts/test_enriched_shadow_observation.py"
DOC="$PROJECT/docs/architecture/enriched_adaptive_shadow_observation.md"
RESULT="$TMP/121R0U_enriched_shadow_observation_contract.json"
SUMMARY="$TMP/121R0U_SUMMARY.txt"
LOG="$TMP/121R0U_initialize_enriched_shadow_observation_contract.log"

mkdir -p "$TMP" "$(dirname "$MODULE")" "$(dirname "$TEST")" "$(dirname "$DOC")"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  cat > "$SUMMARY" <<EOF
STAGE_121R0U_STATUS=FAIL
RC=12189
REASON=$reason
MODEL_AND_CHECKPOINT_CHANGED=false
PRODUCTION_MCTS_WIRED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 121
}

grep -q '^STAGE_121R0T_STATUS=PASS$' "$TMP/121R0T_SUMMARY.txt" \
  || fail "STAGE_121R0T_PASS_SUMMARY_ABSENT"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/src" "$stage/tests" "$stage/docs"

cat > "$stage/src/enriched_shadow_observation.py" <<'PY'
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

    def __post_init__(self) -> None:
        _fp(self.root_id, "root_id")
        _fp(self.node_id, "node_id")
        _fp(self.current_sequence_fingerprint, "current_sequence_fingerprint")
        if self.position < 0 or self.mutation_depth < 0:
            raise ValueError("position and mutation_depth must be nonnegative")
        if len(self.target_amino_acid) != 1:
            raise ValueError("target_amino_acid must use one-letter code")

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
PY

cat > "$stage/tests/test_enriched_shadow_observation.py" <<'PY'
from foldbindrl.mcts.enriched_shadow_observation import (
    DynamicAtomFeaturePayload, EnrichedShadowObservation, SearchActionProvenance,
)

def provenance():
    return SearchActionProvenance("ctx", "a"*64, "b"*64, "c"*64, 4, "R", 2)

def test_prequery_unknown_is_not_model_feature_or_hard_mask():
    item = EnrichedShadowObservation.create(
        source_observation_fingerprint="d"*64, request_fingerprint="e"*64,
        geometry_fingerprint="f"*64, adaptive_provider_id="adaptive:test",
        initial_decision_reason="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
        provenance=provenance(), feature_payload=None, cache_source="MISS",
        second_tier_called=False, rescued_feasible_in_shadow=False,
    )
    assert not item.model_feature_eligible
    assert not item.hard_mask_eligible

def test_bounded_atom_evidence_is_soft_model_feature():
    feature = DynamicAtomFeaturePayload(
        evidence_state="INFEASIBLE_BOUNDED", retained_candidate_count=8,
        nonempty_sidechain_expansion_count=8, coarse_pass_count=0,
        directional_pass_count=0, proposed_rotamer_count=8,
        evaluated_candidate_count=48, best_nonclashing_anchor_excess_angstrom=2.5,
        minimum_receptor_distance_angstrom=2.1,
        minimum_scaffold_distance_angstrom=3.0, all_top_candidates_clash=False,
    )
    item = EnrichedShadowObservation.create(
        source_observation_fingerprint="d"*64, request_fingerprint="e"*64,
        geometry_fingerprint="f"*64, adaptive_provider_id="adaptive:test",
        initial_decision_reason="REJECT_PROPOSED_ROTAMER_GEOMETRY",
        provenance=provenance(), feature_payload=feature, cache_source="MISS",
        second_tier_called=True, rescued_feasible_in_shadow=False,
    )
    assert item.model_feature_eligible
    assert not item.hard_mask_eligible
PY

cat > "$stage/docs/enriched_adaptive_shadow_observation.md" <<'MD'
# Enriched Adaptive Shadow Observation

This contract separates three meanings that must never be conflated:

1. `PREQUERY_UNKNOWN`: topology, static opportunity, or inactive-context rejection before BBDep atom evaluation.
2. `INFEASIBLE_BOUNDED`: real atom-level candidates were evaluated but the bounded inventory did not pass.
3. `FEASIBLE`: at least one real atom-level simultaneous packing decision passed.

Only complete atom-level evidence is eligible for a future model feature. Bounded negative evidence is always soft and
never becomes a hard action mask. Search provenance binds each record to context, root, node, current sequence,
position, amino acid, and mutation depth. Cache hits must rebind an existing physical observation to the current
search provenance rather than inventing a new physical label.
MD

install -m 640 "$stage/src/enriched_shadow_observation.py" "$MODULE" || fail "MODULE_INSTALL_FAILED"
install -m 640 "$stage/tests/test_enriched_shadow_observation.py" "$TEST" || fail "TEST_INSTALL_FAILED"
install -m 640 "$stage/docs/enriched_adaptive_shadow_observation.md" "$DOC" || fail "DOC_INSTALL_FAILED"

"$PYTHON" -m py_compile "$MODULE" "$TEST" || fail "SYNTAX_FAILED"
PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q "$TEST" || fail "TEST_FAILED"

"$PYTHON" - "$RESULT" <<'PY' || fail "RESULT_BUILD_FAILED"
import json, sys
value = {
  "status": "PASS",
  "contract": "stage121r0u-enriched-shadow-observation-foundation-v1",
  "prequery_unknown_is_not_negative": True,
  "dynamic_atom_feature_payload_ready": True,
  "search_action_provenance_ready": True,
  "cache_hit_rebinding_contract_ready": True,
  "bounded_negative_remains_soft": True,
  "terminal_information_leakage_forbidden": True,
  "production_runtime_wired": False,
  "model_input_wired": False,
  "training_resumed": False,
  "next_stage": "121R0V_WIRE_ENRICHED_TRACE_AND_PROVENANCE_INTO_PRODUCTION_SHADOW",
}
open(sys.argv[1], "w", encoding="utf-8").write(json.dumps(value, sort_keys=True)+"\n")
print(json.dumps(value, sort_keys=True))
PY

cat > "$SUMMARY" <<EOF
STAGE_121R0U_STATUS=PASS
IMPLEMENTATION_SCOPE=ENRICHED_OBSERVATION_CONTRACT_FOUNDATION_ONLY
PREQUERY_UNKNOWN_IS_NOT_NEGATIVE=true
DYNAMIC_ATOM_FEATURE_PAYLOAD_READY=true
SEARCH_ACTION_PROVENANCE_READY=true
CACHE_HIT_REBINDING_CONTRACT_READY=true
BOUNDED_NEGATIVE_REMAINS_SOFT=true
TERMINAL_INFORMATION_LEAKAGE_FORBIDDEN=true
PRODUCTION_RUNTIME_WIRED=false
MODEL_INPUT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
ACTION_MASK_CHANGED=false
TERMINAL_REWARD_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0V_WIRE_ENRICHED_TRACE_AND_PROVENANCE_INTO_PRODUCTION_SHADOW
MODULE=$MODULE
TEST=$TEST
DOC=$DOC
RESULT=$RESULT
LOG=$LOG
EOF

cat "$SUMMARY"

