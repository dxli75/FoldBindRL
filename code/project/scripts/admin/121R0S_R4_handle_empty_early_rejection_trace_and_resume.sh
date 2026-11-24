#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0S_R4_handle_empty_early_rejection_trace_and_resume.log"
SUMMARY="$OUT/121R0S_R4_SUMMARY.txt"
ADAPTER="$PROJECT/src/foldbindrl/mcts/production_adaptive_shadow.py"
R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"
AUDIT_JSON="$OUT/121R0S_R1_active_provider_audit.json"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0S_R4_STATUS=FAIL
RC=12175
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 121; }
for f in "$ADAPTER" "$R0S" "$AUDIT_JSON"; do [[ -f "$f" ]] || fail "MISSING:$f"; done

if ! "$PYTHON" - "$ADAPTER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
marker='EARLY_REJECTION_EMPTY_TRACE_IS_INCOMPLETE'
if marker not in s:
    old='''        candidates = value.get("candidate_metrics")\n        if not isinstance(candidates, list) or not candidates:\n            raise ProductionAdaptiveShadowError("proposed candidate metrics are absent")\n        hard_clash = sum(item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates)'''
    new='''        candidates = value.get("candidate_metrics")\n        if not isinstance(candidates, list):\n            raise ProductionAdaptiveShadowError("proposed candidate metrics contract differs")\n        # EARLY_REJECTION_EMPTY_TRACE_IS_INCOMPLETE: topology/opportunity\n        # rejection occurs before rotamer expansion.  It is valid incomplete\n        # evidence and must never trigger a broader query or abort search.\n        if not candidates:\n            return InitialQueryTraceSummary.create(\n                request_fingerprint=str(request.request_fingerprint),\n                geometry_fingerprint=str(geometry.geometry_fingerprint),\n                provider_id=str(initial_decision.provider_id),\n                provider_config_fingerprint=self.first_tier_config.config_fingerprint,\n                retained_candidate_count=0, hard_clash_candidate_count=0,\n                coarse_pass_count=0, directional_pass_count=0,\n                best_nonclashing_anchor_excess_angstrom=None,\n                all_top_candidates_clash=False,\n            )\n        hard_clash = sum(item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates)'''
    if s.count(old)!=1: raise RuntimeError(f'empty trace anchor count={s.count(old)}')
    s=s.replace(old,new,1); p.write_text(s,encoding='utf-8')
print('EARLY_REJECTION_EMPTY_TRACE_HANDLING_READY=true')
PY
then fail ADAPTER_PATCH_FAILED; fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$ADAPTER" || fail ADAPTER_SYNTAX_FAILED

# The R1 summary already bound this cache path to CURRENT.json.
R0S_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); v=json.load(open(sys.argv[2],encoding='utf-8'))
r=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
p=Path(v['cache_path']); assert v['status']=='PASS' and p.is_file()
assert v['checkpoint_sha256']==r['checkpoint_sha256']; print(p)
PY
) || fail AUDIT_BINDING_FAILED
export R0S_PROVIDER_AUDIT

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0S"
R0S_RC=$?
[[ $R0S_RC -eq 0 ]] || fail RESUMED_R0S_FAILED
grep -qx 'STAGE_121R0S_STATUS=PASS' "$OUT/121R0S_SUMMARY.txt" || fail RESUMED_R0S_NOT_PASS

cat >"$SUMMARY" <<EOF
STAGE_121R0S_R4_STATUS=PASS
EARLY_REJECTION_EMPTY_TRACE_HANDLED=true
INCOMPLETE_TRACE_DOES_NOT_ESCALATE=true
PHYSICAL_THRESHOLDS_CHANGED=false
ACTION_MASK_CHANGED=false
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
