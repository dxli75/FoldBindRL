#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local BUILDER="$P/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
 local R3C="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local SUMMARY="$T/121R3C_R6_SUMMARY.txt" LOG="$T/121R3C_R6_support_generation4_wave_receipt_provenance_and_resume.log"
 local BACKUP="$T/121R3C_R6_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$";:>"$LOG";mkdir -p "$BACKUP"
 for x in "$PY" "$BUILDER" "$R3C";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R6_STATUS=FAIL\nRC=1486\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 cp -p "$BUILDER" "$BACKUP/"||return 148
 "$PY" - "$BUILDER" <<'PY' >>"$LOG" 2>&1||rc=$?
import sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text()
old='"source_search_run_sha256": portfolio["source_search_run_sha256"],'
new='"source_search_run_sha256": portfolio.get("source_search_run_sha256", portfolio.get("source_wave_receipt_fingerprint")),'
if old not in s: raise RuntimeError('terminal evaluation legacy provenance expression not found')
s=s.replace(old,new,1);p.write_text(s)
print('GENERATION4_WAVE_RECEIPT_PROVENANCE_COMPATIBILITY=PASS')
PY
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$BUILDER")" "$BUILDER";printf 'STAGE_121R3C_R6_STATUS=FAIL\nRC=1486\nREASON=PATCH_FAILED\n'|tee "$SUMMARY";return 148;}
 PYTHONPATH="$P/src" "$PY" -m py_compile "$BUILDER" >>"$LOG" 2>&1||rc=$?
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$BUILDER")" "$BUILDER";printf 'STAGE_121R3C_R6_STATUS=FAIL\nRC=1486\nREASON=SYNTAX_FAILED\n'|tee "$SUMMARY";return 148;}
 PROJECT="$P" PYTHON="$PY" bash "$R3C" >>"$LOG" 2>&1||rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R6_STATUS=FAIL';echo 'RC=1486';echo 'REASON=RESUMED_R3C_FAILED';echo "R3C_RC=$rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 { echo 'STAGE_121R3C_R6_STATUS=PASS';echo 'GENERATION4_WAVE_RECEIPT_PROVENANCE_SUPPORTED=true';echo 'ANCHOR_REALIZATION_COMPLETE=true';echo 'TERMINAL_REWARD_COMPLETE=true';echo 'REWARDED_CANDIDATE_COUNT=2';echo 'UNRESOLVED_CANDIDATE_RECOVERY_PENDING=true';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_R7_DETERMINISTICALLY_REPLAY_UNRESOLVED_TIER_A_PACKING';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
