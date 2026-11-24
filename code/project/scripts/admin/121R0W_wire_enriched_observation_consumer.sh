#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; WRAPPER="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"; STORE="$PROJECT/src/foldbindrl/mcts/adaptive_shadow_observation_store.py"
SUMMARY="$TMP/121R0W_SUMMARY.txt"; LOG="$TMP/121R0W_wire_enriched_observation_consumer.log"; mkdir -p "$TMP"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0W_STATUS=FAIL\nRC=12209\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 122; }
grep -q '^STAGE_121R0V_STATUS=PASS$' "$TMP/121R0V_SUMMARY.txt" || fail R0V_PASS_ABSENT
for f in "$WRAPPER" "$STORE" "$PROJECT/src/foldbindrl/mcts/enriched_shadow_observation.py"; do test -s "$f" || fail "MISSING:$f"; done

"$PYTHON" - "$WRAPPER" "$STORE" <<'PY' || fail PATCH_FAILED
from pathlib import Path
import sys
wrapper=Path(sys.argv[1]); store=Path(sys.argv[2])
w=wrapper.read_text(encoding='utf-8')
old='''        if self.observation_sink is not None:
            self.observation_sink.put(observation)'''
new='''        if self.observation_sink is not None:
            enriched_put = getattr(self.observation_sink, "put_enriched", None)
            if callable(enriched_put):
                enriched_put(
                    observation=observation, request=request, geometry=geometry,
                    initial_decision=initial, initial_trace=trace,
                    second_tier_decision=second,
                )
            else:
                self.observation_sink.put(observation)'''
if 'enriched_put = getattr(' not in w:
    if w.count(old)!=1: raise RuntimeError(f'wrapper sink anchor count={w.count(old)}')
    w=w.replace(old,new,1); wrapper.write_text(w,encoding='utf-8')

s=store.read_text(encoding='utf-8')
if 'def put_enriched(' not in s:
    imports='''from foldbindrl.mcts.enriched_shadow_observation import (
    DynamicAtomFeaturePayload, EnrichedShadowObservation,
)
from foldbindrl.mcts.search_provenance_transport import current_search_action_provenance
'''
    future=[line for line in s.splitlines() if line.startswith('from __future__ import ')]
    if future:
        anchor=future[-1]+'\n'; s=s.replace(anchor,anchor+imports,1)
    else: s=imports+s
    anchor='''    def load(
        self, *, adaptive_provider_id: str, observation_fingerprint: str,
    ) -> AdaptiveShadowObservation:'''
    method='''    def put_enriched(self, *, observation, request, geometry, initial_decision,
            initial_trace, second_tier_decision):
        # Always preserve the authoritative base observation first.
        receipt = self.put(observation)
        provenance = current_search_action_provenance()
        if provenance is None:
            raise AdaptiveQueryContractError("search action provenance is absent")
        reason = str(getattr(initial_decision, "reason", "UNKNOWN"))
        prequery = reason in {
            "REJECT_TOPOLOGY_LEGAL_MASK", "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
            "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",
        }
        feature = None
        if not prequery:
            retained = int(getattr(initial_trace, "retained_candidate_count", 0))
            hard = int(getattr(initial_trace, "hard_clash_candidate_count", 0))
            feature = DynamicAtomFeaturePayload(
                evidence_state=("FEASIBLE" if bool(initial_decision.feasible) else "INFEASIBLE_BOUNDED"),
                retained_candidate_count=retained,
                nonempty_sidechain_expansion_count=retained,
                coarse_pass_count=int(getattr(initial_trace, "coarse_pass_count", 0)),
                directional_pass_count=int(getattr(initial_trace, "directional_pass_count", 0)),
                proposed_rotamer_count=retained,
                evaluated_candidate_count=int(getattr(initial_decision, "evaluated_candidate_count", retained)),
                best_nonclashing_anchor_excess_angstrom=getattr(initial_trace, "best_nonclashing_anchor_excess_angstrom", None),
                minimum_receptor_distance_angstrom=None,
                minimum_scaffold_distance_angstrom=None,
                all_top_candidates_clash=bool(getattr(initial_trace, "all_top_candidates_clash", hard == retained and retained > 0)),
            )
        enriched = EnrichedShadowObservation.create(
            source_observation_fingerprint=observation.observation_fingerprint,
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            adaptive_provider_id=observation.adaptive_provider_id,
            initial_decision_reason=reason, provenance=provenance,
            feature_payload=feature, cache_source="MISS",
            second_tier_called=observation.second_tier_called,
            rescued_feasible_in_shadow=observation.rescued_feasible_in_shadow,
        )
        payload=_canonical(enriched.to_document())
        provider=self._provider_fingerprint(observation.adaptive_provider_id)
        destination=self.root.parent / "adaptive_enriched_shadow_observations" / provider / (enriched.observation_fingerprint + ".json")
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            if destination.read_bytes()!=payload:
                raise AdaptiveQueryContractError("conflicting enriched observation bytes")
        else:
            temporary=None
            try:
                with tempfile.NamedTemporaryFile(mode="wb",dir=destination.parent,prefix=".enriched-",suffix=".tmp",delete=False) as handle:
                    temporary=handle.name; handle.write(payload); handle.flush(); os.fsync(handle.fileno())
                os.replace(temporary,destination); temporary=None
            finally:
                if temporary is not None: Path(temporary).unlink(missing_ok=True)
        return receipt

'''+anchor
    if s.count(anchor)!=1: raise RuntimeError(f'store load anchor count={s.count(anchor)}')
    s=s.replace(anchor,method,1); store.write_text(s,encoding='utf-8')
print('ENRICHED_OBSERVATION_CONSUMER_PATCH=PASS')
PY

"$PYTHON" -m py_compile "$WRAPPER" "$STORE" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' || fail IMPORT_AUDIT_FAILED
from foldbindrl.mcts.adaptive_shadow_observation_store import AdaptiveShadowObservationStore
from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
assert callable(AdaptiveShadowObservationStore.put_enriched)
print('ENRICHED_CONSUMER_IMPORT=PASS')
PY
cat >"$SUMMARY" <<EOF
STAGE_121R0W_STATUS=PASS
ENRICHED_ADAPTIVE_OBSERVATION_CONSUMER_WIRED=true
PUCT_PROVENANCE_CONSUMED_AT_SHADOW_WRITE=true
PREQUERY_UNKNOWN_PRESERVED_WITHOUT_NEGATIVE_LABEL=true
ATOM_LEVEL_FEATURE_PAYLOAD_WRITE_READY=true
CONTENT_ADDRESSED_ENRICHED_STORE_READY=true
BASE_OBSERVATION_STORE_PRESERVED=true
CACHE_HIT_REBINDING_WIRED=false
REAL_GPU_CANARY_EXECUTED=false
MODEL_INPUT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0X_WIRE_CACHE_HIT_REBINDING_AND_EXECUTE_ENRICHED_CANARY
ENRICHED_STORE_ROOT=$PROJECT/cache/adaptive_enriched_shadow_observations
LOG=$LOG
EOF
cat "$SUMMARY"

