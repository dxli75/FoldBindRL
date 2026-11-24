#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" TARGET SUMMARY=/tmp/a_x/121R2Y_R6_R3_SUMMARY.txt LOG=/tmp/a_x/121R2Y_R6_R3_restore_portfolio_provenance_fingerprint_and_resume.log BACKUP=/tmp/a_x/121R2Y_R6_R3_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$ patch_rc=0 resume_rc=0
 TARGET="$P/scripts/admin/121R2Y_R6_build_combined_verified_portfolio_and_boltz_workplan.sh";mkdir -p "$BACKUP";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Y_R6_R3_STATUS=FAIL\nRC=14463\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;};cp -a "$TARGET" "$BACKUP/"
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1||patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old="pdoc.pop('portfolio_fingerprint',None);ppayload=canon(pdoc)"
new="pdoc['portfolio_fingerprint']=str(portfolio.get('portfolio_fingerprint') or portfolio.get('source_generation4_portfolio_sha256') or '');\nif not pdoc['portfolio_fingerprint']:raise RuntimeError('source portfolio provenance fingerprint absent')\nppayload=canon(pdoc)"
if old in s:p.write_text(s.replace(old,new,1));print('COMBINED_PORTFOLIO_PROVENANCE_FINGERPRINT_PATCH=PASS')
elif new in s:print('COMBINED_PORTFOLIO_PROVENANCE_FINGERPRINT_PATCH=ALREADY_PRESENT')
else:raise SystemExit('combined portfolio fingerprint anchor absent')
PY
 if [ "$patch_rc" -eq 0 ];then PROJECT="$P" PYTHON="$PY" PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}" bash "$TARGET" >>"$LOG" 2>&1||resume_rc=$?;else resume_rc=1;fi
 if [ "$patch_rc" -ne 0 ]||[ "$resume_rc" -ne 0 ];then { echo 'STAGE_121R2Y_R6_R3_STATUS=FAIL';echo 'RC=14463';echo "PATCH_RC=$patch_rc";echo "RESUME_RC=$resume_rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=/tmp/a_x/121R2Y_R6.stderr";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 { echo 'STAGE_121R2Y_R6_R3_STATUS=PASS';echo 'COMBINED_PORTFOLIO_PROVENANCE_FINGERPRINT_RESTORED=true';echo 'COMBINED_ESMFOLD_WORKPLAN_BOUND=true';echo 'CACHE_AWARE_ESMFOLD_RESULT_REUSE_COMPLETE=true';echo 'COMBINED_MONOMER_GATE_COMPLETE=true';echo 'COMBINED_BOLTZ_WORKPLAN_READY=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Y_R6_SUMMARY.txt 2>/dev/null||true
}
main "$@"
