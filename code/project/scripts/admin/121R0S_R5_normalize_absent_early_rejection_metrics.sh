#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x; LOG="$OUT/121R0S_R5_normalize_absent_early_rejection_metrics.log"; SUMMARY="$OUT/121R0S_R5_SUMMARY.txt"
ADAPTER="$PROJECT/src/foldbindrl/mcts/production_adaptive_shadow.py"; R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"; AUDIT="$OUT/121R0S_R1_active_provider_audit.json"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R0S_R5_STATUS=FAIL\nRC=12176\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
for f in "$ADAPTER" "$R0S" "$AUDIT"; do [[ -f "$f" ]] || fail "MISSING:$f"; done

if ! "$PYTHON" - "$ADAPTER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
marker='ABSENT_CANDIDATE_METRICS_NORMALIZED_TO_EMPTY'
if marker not in s:
    old='''        candidates = value.get("candidate_metrics")\n        if not isinstance(candidates, list):\n            raise ProductionAdaptiveShadowError("proposed candidate metrics contract differs")\n        # EARLY_REJECTION_EMPTY_TRACE_IS_INCOMPLETE:'''
    new='''        candidates = value.get("candidate_metrics")\n        # ABSENT_CANDIDATE_METRICS_NORMALIZED_TO_EMPTY: summarize_query omits\n        # this optional field when rejection precedes candidate generation.\n        if candidates is None:\n            candidates = []\n        if not isinstance(candidates, list):\n            raise ProductionAdaptiveShadowError("proposed candidate metrics contract differs")\n        # EARLY_REJECTION_EMPTY_TRACE_IS_INCOMPLETE:'''
    if s.count(old)!=1: raise RuntimeError(f'normalization anchor count={s.count(old)}')
    s=s.replace(old,new,1); p.write_text(s,encoding='utf-8')
print('ABSENT_EARLY_REJECTION_METRICS_NORMALIZATION_READY=true')
PY
then fail ADAPTER_PATCH_FAILED; fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$ADAPTER" || fail ADAPTER_SYNTAX_FAILED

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
STAGE_121R0S_R5_STATUS=PASS
ABSENT_CANDIDATE_METRICS_NORMALIZED=true
EARLY_REJECTION_CLASSIFIED_AS_INCOMPLETE=true
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
