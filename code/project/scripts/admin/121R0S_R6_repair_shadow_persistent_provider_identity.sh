#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x; LOG="$OUT/121R0S_R6_repair_shadow_persistent_provider_identity.log"; SUMMARY="$OUT/121R0S_R6_SUMMARY.txt"
WRAPPER="$PROJECT/src/foldbindrl/mcts/adaptive_on_demand_provider.py"; CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"; R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"; AUDIT="$OUT/121R0S_R1_active_provider_audit.json"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R0S_R6_STATUS=FAIL\nRC=12177\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
for f in "$WRAPPER" "$CACHE" "$R0S" "$AUDIT"; do [[ -f "$f" ]] || fail "MISSING:$f"; done

if ! "$PYTHON" - "$WRAPPER" "$CACHE" <<'PY'
from pathlib import Path
import sys
wrapper,cache=map(Path,sys.argv[1:])
w=wrapper.read_text(encoding='utf-8')
if 'def effective_provider_id(' not in w:
    anchor='''    @property\n    def observations(self) -> tuple[AdaptiveShadowObservation, ...]:'''
    add='''    @property\n    def effective_provider_id(self) -> str:\n        """Provider identity of the deliberately preserved first-tier decision."""\n        return str(self.first_tier_provider.provider_id)\n\n'''
    if w.count(anchor)!=1: raise RuntimeError(f'effective provider anchor={w.count(anchor)}')
    w=w.replace(anchor,add+anchor,1);wrapper.write_text(w,encoding='utf-8')

c=cache.read_text(encoding='utf-8')
marker='SHADOW_EFFECTIVE_PROVIDER_IDENTITY_ACCEPTED'
if marker not in c:
    old='''        if decision.request_fingerprint != request.request_fingerprint \\\n+                or decision.provider_id != self.provider_id:\n            raise OnDemandPackingError("persistent cache provider decision identity differs")'''
    new='''        # SHADOW_EFFECTIVE_PROVIDER_IDENTITY_ACCEPTED: a non-interfering\n        # shadow wrapper intentionally returns its first-tier decision.\n        effective_provider_id = str(getattr(\n            self.provider, "effective_provider_id", self.provider_id,\n        ))\n        if decision.request_fingerprint != request.request_fingerprint \\\n+                or str(decision.provider_id) not in {self.provider_id, effective_provider_id}:\n            raise OnDemandPackingError("persistent cache provider decision identity differs")'''
    old=old.replace('\n+','\n'); new=new.replace('\n+','\n')
    if c.count(old)!=1: raise RuntimeError(f'persistent identity anchor={c.count(old)}')
    c=c.replace(old,new,1)
if 'def terminal_packing_evidence(' not in c:
    anchor='''    def statistics(self) -> dict[str, Any]:'''
    add='''    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:\n        method = getattr(self.provider, "terminal_packing_evidence", None)\n        if not callable(method):\n            raise OnDemandPackingError("wrapped terminal packing evidence is unavailable")\n        return method(fingerprint, sequence)\n\n'''
    if c.count(anchor)!=1: raise RuntimeError(f'terminal delegation anchor={c.count(anchor)}')
    c=c.replace(anchor,add+anchor,1)
cache.write_text(c,encoding='utf-8')
print('SHADOW_PERSISTENT_PROVIDER_IDENTITY_READY=true')
print('PERSISTENT_TERMINAL_EVIDENCE_DELEGATION_READY=true')
PY
then fail PROVIDER_IDENTITY_PATCH_FAILED; fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$WRAPPER" "$CACHE" || fail SYNTAX_FAILED

R0S_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]);v=json.load(open(sys.argv[2],encoding='utf-8'));r=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'));p=Path(v['cache_path']);assert p.is_file() and v['checkpoint_sha256']==r['checkpoint_sha256'];print(p)
PY
) || fail AUDIT_BINDING_FAILED
export R0S_PROVIDER_AUDIT
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0S"; R0S_RC=$?
[[ $R0S_RC -eq 0 ]] || fail RESUMED_R0S_FAILED
grep -qx 'STAGE_121R0S_STATUS=PASS' "$OUT/121R0S_SUMMARY.txt" || fail RESUMED_R0S_NOT_PASS
cat >"$SUMMARY" <<EOF
STAGE_121R0S_R6_STATUS=PASS
SHADOW_EFFECTIVE_PROVIDER_IDENTITY_READY=true
PERSISTENT_CACHE_ADAPTIVE_REBINDING_READY=true
PERSISTENT_TERMINAL_EVIDENCE_DELEGATION_READY=true
FIRST_TIER_PHYSICAL_DECISION_UNCHANGED=true
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
