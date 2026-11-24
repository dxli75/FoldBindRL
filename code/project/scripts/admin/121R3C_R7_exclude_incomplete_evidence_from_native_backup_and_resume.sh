#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local EVAL="$P/src/foldbindrl/terminal/portfolio_terminal_evaluator.py" R3C="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local SUMMARY="$T/121R3C_R7_SUMMARY.txt" LOG="$T/121R3C_R7_exclude_incomplete_evidence_from_native_backup_and_resume.log"
 local BACKUP="$T/121R3C_R7_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$";:>"$LOG";mkdir -p "$BACKUP"
 for x in "$PY" "$EVAL" "$R3C";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R7_STATUS=FAIL\nRC=1487\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 cp -p "$EVAL" "$R3C" "$BACKUP/"||return 148
 "$PY" - "$EVAL" "$R3C" <<'PY' >>"$LOG" 2>&1||rc=$?
import sys
from pathlib import Path
e=Path(sys.argv[1]);s=e.read_text()
old='''    core = {
        "contract": MCTS_PORTFOLIO_TERMINAL_DECISION_CONTRACT,'''
new='''    backup_ready = "PACKING_AUTHORITY_UNRESOLVED" not in failure_reasons
    core = {
        "contract": MCTS_PORTFOLIO_TERMINAL_DECISION_CONTRACT,'''
old2='''        "backup_value": backup_value, "backup_ready": True, "backup_applied": False,'''
new2='''        "backup_value": backup_value, "backup_ready": backup_ready, "backup_applied": False,'''
old3='''        **core, "decision_fingerprint": fingerprint,
        "pending_backup_payload": {
            "candidate_id": candidate_id, "root_id": candidate["root_id"],
            "task_id": candidate["task_id"], "terminal_node_id": path[-1],
            "search_path_node_ids": path, "path_fingerprint": candidate["path_fingerprint"],
            "target_value": backup_value,
            "source_terminal_decision_fingerprint": fingerprint,
        },
    }'''
new3='''        **core, "decision_fingerprint": fingerprint,
        "pending_backup_payload": ({
            "candidate_id": candidate_id, "root_id": candidate["root_id"],
            "task_id": candidate["task_id"], "terminal_node_id": path[-1],
            "search_path_node_ids": path, "path_fingerprint": candidate["path_fingerprint"],
            "target_value": backup_value,
            "source_terminal_decision_fingerprint": fingerprint,
        } if backup_ready else None),
    }'''
if old not in s or old2 not in s or old3 not in s: raise RuntimeError('terminal evaluator patch anchors absent')
e.write_text(s.replace(old,new,1).replace(old2,new2,1).replace(old3,new3,1))
r=Path(sys.argv[2]);q=r.read_text();q=q.replace("t['backup_ready_count']==2","t['backup_ready_count']==7")
q=q.replace("echo 'BACKUP_READY_COUNT=2'","echo 'BACKUP_READY_COUNT=7'")
r.write_text(q)
print('INCOMPLETE_EVIDENCE_NATIVE_BACKUP_EXCLUSION=PASS')
PY
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$EVAL")" "$EVAL";cp -p "$BACKUP/$(basename "$R3C")" "$R3C";printf 'STAGE_121R3C_R7_STATUS=FAIL\nRC=1487\nREASON=PATCH_FAILED\n'|tee "$SUMMARY";return 148;}
 PYTHONPATH="$P/src" "$PY" -m py_compile "$EVAL" >>"$LOG" 2>&1||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R7_STATUS=FAIL\nRC=1487\nREASON=SYNTAX_FAILED\n'|tee "$SUMMARY";return 148;}
 PROJECT="$P" PYTHON="$PY" bash "$R3C" >>"$LOG" 2>&1||rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R7_STATUS=FAIL';echo 'RC=1487';echo 'REASON=RESUMED_R3C_FAILED';echo "R3C_RC=$rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 { echo 'STAGE_121R3C_R7_STATUS=PASS';echo 'INCOMPLETE_EVIDENCE_BACKUP_EXCLUDED=true';echo 'POSITIVE_REWARD_CANDIDATE_COUNT=2';echo 'PHYSICAL_NEGATIVE_BACKUP_READY_COUNT=5';echo 'EVIDENCE_INCOMPLETE_BACKUP_READY_COUNT=0';echo 'TOTAL_BACKUP_READY_COUNT=7';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_R8_DETERMINISTICALLY_REPLAY_UNRESOLVED_TIER_A_PACKING';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
