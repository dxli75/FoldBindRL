#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" TARGET SUMMARY=/tmp/a_x/121R2Y_R6_R1_SUMMARY.txt LOG=/tmp/a_x/121R2Y_R6_R1_rebind_cached_esmfold_results_to_combined_portfolio_and_resume.log BACKUP=/tmp/a_x/121R2Y_R6_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$ patch_rc=0 resume_rc=0
 TARGET="$P/scripts/admin/121R2Y_R6_build_combined_verified_portfolio_and_boltz_workplan.sh";mkdir -p "$BACKUP";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Y_R6_R1_STATUS=FAIL\nRC=14461\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;};cp -a "$TARGET" "$BACKUP/"
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1||patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old=""" local portfolio verified gate passed failed bwp='' tasks=0;portfolio=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"portfolio\"])' \"$BUILD\")\";verified=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"verified_contexts\"])' \"$BUILD\")\"
 PYTHONPATH=\"$P/src\" \"$PY\" \"$P/scripts/data/evaluate_mcts_portfolio_monomer_gate.py\""" 
new=""" local portfolio verified gate passed failed bwp='' tasks=0;portfolio=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"portfolio\"])' \"$BUILD\")\";verified=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"verified_contexts\"])' \"$BUILD\")\"
 local REBOUND_EWP_R=\"$T/121R2Y_R6_R1_esmfold_workplan.json\" REBOUND_ERUN_R=\"$T/121R2Y_R6_R1_esmfold_run.json\" ESM=\"${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}\"
 [ -x \"$ESM\" ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\\nRC=1446\\nREASON=ESMFOLD_EXECUTABLE_MISSING\\n'|tee \"$SUMMARY\";return 144;}
 PYTHONPATH=\"$P/src\" \"$PY\" \"$P/scripts/data/build_mcts_portfolio_esmfold_workplan.py\" --project-root \"$P\" --portfolio \"$portfolio\" --write >\"$REBOUND_EWP_R\" 2>>\"$STDERR\"||rc=$?
 [ \"$rc\" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\\nRC=1446\\nREASON=REBOUND_ESMFOLD_WORKPLAN_FAILED\\n'|tee \"$SUMMARY\";return 144;}
 EWP=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"cache_path\"])' \"$REBOUND_EWP_R\")\"
 CUDA_VISIBLE_DEVICES=3 PYTHONPATH=\"$P/src\" \"$PY\" \"$P/scripts/run/run_terminal_workplan_esmfold.py\" --project-root \"$P\" --terminal-workplan \"$EWP\" --esm-fold \"$ESM\" --mkdssp \"$DSSP\" --work-root \"$T\" --physical-gpu-id 3 --request-limit 0 --timeout 7200 --write >\"$REBOUND_ERUN_R\" 2>>\"$STDERR\"||rc=$?
 [ \"$rc\" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\\nRC=1446\\nREASON=CACHE_REBOUND_ESMFOLD_RUN_FAILED\\n'|tee \"$SUMMARY\";return 144;}
 ERUN=\"$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))[\"cache_path\"])' \"$REBOUND_ERUN_R\")\"
 PYTHONPATH=\"$P/src\" \"$PY\" \"$P/scripts/data/evaluate_mcts_portfolio_monomer_gate.py\""" 
if old in s:p.write_text(s.replace(old,new,1));print('COMBINED_PORTFOLIO_ESMFOLD_CACHE_REBIND_PATCH=PASS')
elif new in s:print('COMBINED_PORTFOLIO_ESMFOLD_CACHE_REBIND_PATCH=ALREADY_PRESENT')
else:raise SystemExit('combined monomer gate anchor absent')
PY
 if [ "$patch_rc" -eq 0 ];then PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1||resume_rc=$?;else resume_rc=1;fi
 if [ "$patch_rc" -ne 0 ]||[ "$resume_rc" -ne 0 ];then { echo 'STAGE_121R2Y_R6_R1_STATUS=FAIL';echo 'RC=14461';echo "PATCH_RC=$patch_rc";echo "RESUME_RC=$resume_rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=/tmp/a_x/121R2Y_R6.stderr";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 { echo 'STAGE_121R2Y_R6_R1_STATUS=PASS';echo 'COMBINED_PORTFOLIO_ESMFOLD_WORKPLAN_REBOUND=true';echo 'CACHE_AWARE_ESMFOLD_RESULT_REUSE_COMPLETE=true';echo 'COMBINED_MONOMER_GATE_COMPLETE=true';echo 'COMBINED_BOLTZ_WORKPLAN_READY=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Y_R6_SUMMARY.txt 2>/dev/null||true
}
main "$@"
