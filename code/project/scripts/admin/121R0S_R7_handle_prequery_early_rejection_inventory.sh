#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x; LOG="$OUT/121R0S_R7_handle_prequery_early_rejection_inventory.log"; SUMMARY="$OUT/121R0S_R7_SUMMARY.txt"
ADAPTER="$PROJECT/src/foldbindrl/mcts/production_adaptive_shadow.py"; R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"; AUDIT="$OUT/121R0S_R1_active_provider_audit.json"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R0S_R7_STATUS=FAIL\nRC=12178\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 121; }
for f in "$ADAPTER" "$R0S" "$AUDIT"; do [[ -f "$f" ]] || fail "MISSING:$f"; done

if ! "$PYTHON" - "$ADAPTER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text(encoding='utf-8')
marker='PREQUERY_EARLY_REJECTION_IS_INCOMPLETE_TRACE'
if marker not in s:
    old='''    def summarize(self, *, request: Any, geometry: Any, initial_decision: Any) -> InitialQueryTraceSummary:\n        if self.trace.query_index != len(self.trace.query_queue):\n            raise ProductionAdaptiveShadowError("first-tier trace inventory is incomplete")'''
    new='''    def summarize(self, *, request: Any, geometry: Any, initial_decision: Any) -> InitialQueryTraceSummary:\n        # PREQUERY_EARLY_REJECTION_IS_INCOMPLETE_TRACE: these decisions are\n        # returned before any BBDep candidate lookup, so an unconsumed prepared\n        # query queue is expected and carries no negative physical label.\n        prequery_reasons = {\n            "REJECT_TOPOLOGY_LEGAL_MASK",\n            "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",\n            "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",\n        }\n        if str(getattr(initial_decision, "reason", "")) in prequery_reasons:\n            return InitialQueryTraceSummary.create(\n                request_fingerprint=str(request.request_fingerprint),\n                geometry_fingerprint=str(geometry.geometry_fingerprint),\n                provider_id=str(initial_decision.provider_id),\n                provider_config_fingerprint=self.first_tier_config.config_fingerprint,\n                retained_candidate_count=0, hard_clash_candidate_count=0,\n                coarse_pass_count=0, directional_pass_count=0,\n                best_nonclashing_anchor_excess_angstrom=None,\n                all_top_candidates_clash=False,\n            )\n        if self.trace.query_index != len(self.trace.query_queue):\n            raise ProductionAdaptiveShadowError("first-tier trace inventory is incomplete")'''
    if s.count(old)!=1: raise RuntimeError(f'prequery trace anchor count={s.count(old)}')
    s=s.replace(old,new,1);p.write_text(s,encoding='utf-8')
print('PREQUERY_EARLY_REJECTION_HANDLING_READY=true')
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
STAGE_121R0S_R7_STATUS=PASS
PREQUERY_EARLY_REJECTION_HANDLED=true
STRICT_POSTQUERY_INVENTORY_CHECK_PRESERVED=true
INCOMPLETE_TRACE_DOES_NOT_ESCALATE=true
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
