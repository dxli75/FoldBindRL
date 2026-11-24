#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local TARGET="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local SUMMARY="$T/121R3C_R5_SUMMARY.txt" LOG="$T/121R3C_R5_exclude_derived_root_aliases_and_resume.log"
 local BACKUP="$T/121R3C_R5_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$";:>"$LOG";mkdir -p "$BACKUP"
 [ -f "$TARGET" ]||{ printf 'STAGE_121R3C_R5_STATUS=FAIL\nRC=1485\nREASON=R3C_SCRIPT_MISSING\n'|tee "$SUMMARY";return 148;}
 cp -p "$TARGET" "$BACKUP/"||return 148
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1||rc=$?
import sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text()
old="""for rp,roots in docs(p/'cache'/'packing_bound_seed_roots','packing-bound-mcts-seed-root-collection-v1'):
    root_by_context="""
new="""for rp,roots in docs(p/'cache'/'packing_bound_seed_roots','packing-bound-mcts-seed-root-collection-v1'):
    if bool(roots.get('terminal_identity_alias_collection',False)): continue
    root_by_context="""
if old not in s: raise RuntimeError('R3C root authority loop not found')
s=s.replace(old,new,1);p.write_text(s)
print('R3C_DERIVED_ROOT_ALIAS_EXCLUSION_PATCH=PASS')
PY
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$TARGET")" "$TARGET";printf 'STAGE_121R3C_R5_STATUS=FAIL\nRC=1485\nREASON=PATCH_FAILED\n'|tee "$SUMMARY";return 148;}
 PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1||rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R5_STATUS=FAIL';echo 'RC=1485';echo 'REASON=RESUMED_R3C_FAILED';echo "R3C_RC=$rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 { echo 'STAGE_121R3C_R5_STATUS=PASS';echo 'DERIVED_ROOT_ALIASES_EXCLUDED_FROM_AUTHORITY_DISCOVERY=true';echo 'ORIGINAL_PACKING_ROOT_AUTHORITY_UNCHANGED=true';echo 'RESUMED_R3C_STATUS=PASS';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
