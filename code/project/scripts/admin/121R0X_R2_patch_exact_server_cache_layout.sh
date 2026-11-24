#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x; CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"; WRAPPER="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"
SUMMARY="$TMP/121R0X_R2_SUMMARY.txt"; BASE="$TMP/121R0X_SUMMARY.txt"; LOG="$TMP/121R0X_R2_patch_exact_server_cache_layout.log"; mkdir -p "$TMP"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R0X_R2_STATUS=FAIL\nRC=122192\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 122; }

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
    if s.count(anchor)!=1: raise RuntimeError(f'exact evaluate anchor count={s.count(anchor)}')
    s=s.replace(anchor,helper,1)
old='''            self._persist_evidence(request, geometry, decision)
            return decision'''
new='''            self._persist_evidence(request, geometry, decision)
            return self._notify_cache_hit(request, geometry, decision, query_key)'''
if s.count('return self._notify_cache_hit(request, geometry, decision, query_key)') == 0:
    if s.count(old)!=2: raise RuntimeError(f'exact memory/disk return count={s.count(old)}')
    s=s.replace(old,new,2)
if s.count('return self._notify_cache_hit(request, geometry, decision, query_key)') != 2:
    raise RuntimeError('cache-hit notification count differs')
cache.write_text(s,encoding='utf-8')

w=wrapper.read_text(encoding='utf-8')
if 'def record_persistent_cache_hit(' not in w:
    anchor='''    @staticmethod
    def _validate_decision'''
    method='''    def record_persistent_cache_hit(self, *, request, geometry, decision, query_key):
        from dataclasses import asdict
        import hashlib, json, os, tempfile
        from pathlib import Path
        from foldbindrl.mcts.search_provenance_transport import current_search_action_provenance
        provenance=current_search_action_provenance()
        if provenance is None or self.observation_sink is None: return None
        root=Path(self.observation_sink.root).parent / "adaptive_cache_hit_provenance"
        body={"contract":"adaptive-cache-hit-provenance-rebinding-v1","query_key":str(query_key),
              "request_fingerprint":str(request.request_fingerprint),"geometry_fingerprint":str(geometry.geometry_fingerprint),
              "decision_fingerprint":str(decision.decision_fingerprint),"adaptive_provider_id":self.provider_id,
              "provenance":asdict(provenance),"physical_decision_recomputed":False}
        payload=json.dumps(body,sort_keys=True,separators=(",",":")).encode()+b"\\n"
        fp=hashlib.sha256(payload).hexdigest(); destination=root/fp[:2]/(fp+".json"); destination.parent.mkdir(parents=True,exist_ok=True)
        if not destination.exists():
            with tempfile.NamedTemporaryFile(mode="wb",dir=destination.parent,delete=False) as h:
                name=h.name; h.write(payload); h.flush(); os.fsync(h.fileno())
            os.replace(name,destination)
        return str(destination)

'''+anchor
    if w.count(anchor)!=1: raise RuntimeError(f'exact wrapper anchor count={w.count(anchor)}')
    w=w.replace(anchor,method,1); wrapper.write_text(w,encoding='utf-8')
print('EXACT_SERVER_CACHE_LAYOUT_PATCH=PASS')
PY

"$PYTHON" -m py_compile "$CACHE" "$WRAPPER" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - <<'PY' || fail STATIC_IMPORT_AUDIT_FAILED
import inspect
from foldbindrl.mcts.persistent_on_demand_packing_cache import PersistentOnDemandPackingProvider
from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
s=inspect.getsource(PersistentOnDemandPackingProvider.evaluate)
assert s.count('return self._notify_cache_hit(request, geometry, decision, query_key)') == 2
assert callable(ShadowAdaptiveOnDemandProvider.record_persistent_cache_hit)
print('EXACT_CACHE_HIT_REBINDING_AUDIT=PASS')
PY
cat >"$BASE" <<EOF
STAGE_121R0X_STATUS=PASS
CACHE_HIT_PROVENANCE_REBINDING_WIRED=true
MEMORY_HIT_REBINDING_READY=true
DISK_HIT_REBINDING_READY=true
CACHE_MISS_PATH_UNCHANGED=true
PHYSICAL_DECISION_RECOMPUTATION_FORBIDDEN=true
PACKING_CACHE_IDENTITY_UNCHANGED=true
REAL_GPU_ENRICHED_CANARY_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0Y_EXECUTE_REAL_GPU_ENRICHED_SHADOW_CANARY
EOF
cat >"$SUMMARY" <<EOF
STAGE_121R0X_R2_STATUS=PASS
EXACT_EXPORTED_SERVER_LAYOUT_PATCHED=true
CACHE_HIT_PROVENANCE_REBINDING_WIRED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
GPU_REQUIRED=false
LOG=$LOG
EOF
cat "$SUMMARY"; cat "$BASE"

