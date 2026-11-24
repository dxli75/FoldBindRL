#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"; WRAPPER="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"
SUMMARY="$TMP/121R0X_SUMMARY.txt"; LOG="$TMP/121R0X_wire_cache_hit_provenance_rebinding.log"; mkdir -p "$TMP"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0X_STATUS=FAIL\nRC=12219\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 122; }
grep -q '^STAGE_121R0W_STATUS=PASS$' "$TMP/121R0W_SUMMARY.txt" || fail R0W_PASS_ABSENT
for f in "$CACHE" "$WRAPPER"; do test -s "$f" || fail "MISSING:$f"; done

"$PYTHON" - "$CACHE" "$WRAPPER" <<'PY' || fail PATCH_FAILED
from pathlib import Path
import sys
cache=Path(sys.argv[1]); wrapper=Path(sys.argv[2]); s=cache.read_text(encoding='utf-8')
if 'def _notify_cache_hit(' not in s:
    anchor='''    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:'''
    helper='''    def _notify_cache_hit(self, request, geometry, decision, query_key):
        hook = getattr(self.provider, "record_persistent_cache_hit", None)
        if callable(hook):
            hook(request=request, geometry=geometry, decision=decision, query_key=query_key)
        return decision

'''+anchor
    if s.count(anchor)!=1: raise RuntimeError(f'cache evaluate anchor count={s.count(anchor)}')
    s=s.replace(anchor,helper,1)
    s=s.replace('''            self.memory_hit_count += 1
            return self._rebind(request, incumbent)''','''            self.memory_hit_count += 1
            decision = self._rebind(request, incumbent)
            return self._notify_cache_hit(request, geometry, decision, query_key)''',1)
    old='''            self.disk_hit_count += 1
            return self._rebind(request, record)'''
    new='''            self.disk_hit_count += 1
            decision = self._rebind(request, record)
            return self._notify_cache_hit(request, geometry, decision, query_key)'''
    if old not in s: raise RuntimeError('disk hit return anchor absent')
    s=s.replace(old,new,1); cache.write_text(s,encoding='utf-8')

w=wrapper.read_text(encoding='utf-8')
if 'def record_persistent_cache_hit(' not in w:
    anchor='''    @staticmethod
    def _validate_decision'''
    method='''    def record_persistent_cache_hit(self, *, request, geometry, decision, query_key):
        # A hit reuses physical truth; only current search provenance is new.
        from dataclasses import asdict
        import hashlib, json, os, tempfile
        from pathlib import Path
        from foldbindrl.mcts.search_provenance_transport import current_search_action_provenance
        provenance = current_search_action_provenance()
        if provenance is None or self.observation_sink is None:
            return None
        root = Path(self.observation_sink.root).parent / "adaptive_cache_hit_provenance"
        body = {
            "contract": "adaptive-cache-hit-provenance-rebinding-v1",
            "query_key": str(query_key), "request_fingerprint": str(request.request_fingerprint),
            "geometry_fingerprint": str(geometry.geometry_fingerprint),
            "decision_fingerprint": str(decision.decision_fingerprint),
            "adaptive_provider_id": self.provider_id, "provenance": asdict(provenance),
            "physical_decision_recomputed": False,
        }
        payload=json.dumps(body,sort_keys=True,separators=(",",":")).encode()+b"\n"
        fingerprint=hashlib.sha256(payload).hexdigest(); destination=root/fingerprint[:2]/(fingerprint+".json")
        destination.parent.mkdir(parents=True,exist_ok=True)
        if not destination.exists():
            with tempfile.NamedTemporaryFile(mode="wb",dir=destination.parent,delete=False) as handle:
                name=handle.name; handle.write(payload); handle.flush(); os.fsync(handle.fileno())
            os.replace(name,destination)
        return str(destination)

'''+anchor
    if w.count(anchor)!=1: raise RuntimeError(f'wrapper validation anchor count={w.count(anchor)}')
    w=w.replace(anchor,method,1); wrapper.write_text(w,encoding='utf-8')
print('CACHE_HIT_PROVENANCE_REBINDING_PATCH=PASS')
PY

"$PYTHON" -m py_compile "$CACHE" "$WRAPPER" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' || fail IMPORT_AUDIT_FAILED
from foldbindrl.mcts.persistent_on_demand_packing_cache import PersistentOnDemandPackingProvider
from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
assert callable(PersistentOnDemandPackingProvider._notify_cache_hit)
assert callable(ShadowAdaptiveOnDemandProvider.record_persistent_cache_hit)
print('CACHE_HIT_REBINDING_IMPORT=PASS')
PY
cat >"$SUMMARY" <<EOF
STAGE_121R0X_STATUS=PASS
CACHE_HIT_PROVENANCE_REBINDING_WIRED=true
PHYSICAL_DECISION_RECOMPUTATION_FORBIDDEN=true
CURRENT_ROOT_NODE_ACTION_REBINDING_READY=true
PACKING_CACHE_IDENTITY_UNCHANGED=true
REAL_GPU_ENRICHED_CANARY_EXECUTED=false
MODEL_INPUT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
NEXT_STAGE=121R0Y_EXECUTE_REAL_GPU_ENRICHED_SHADOW_CANARY
CACHE_HIT_PROVENANCE_ROOT=$PROJECT/cache/adaptive_cache_hit_provenance
LOG=$LOG
EOF
cat "$SUMMARY"
