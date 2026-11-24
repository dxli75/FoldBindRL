#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local TARGET="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local SUMMARY="$T/121R3C_R1_SUMMARY.txt" LOG="$T/121R3C_R1_repair_packing_cache_roots_and_resume.log"
 local BACKUP="$T/121R3C_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
 :>"$LOG"; mkdir -p "$BACKUP"
 [ -f "$TARGET" ] || { printf 'STAGE_121R3C_R1_STATUS=FAIL\nRC=1481\nREASON=R3C_SCRIPT_MISSING\n'|tee "$SUMMARY"; return 148; }
 cp -p "$TARGET" "$BACKUP/" || return 148
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1 || rc=$?
import sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text(encoding='utf-8')
old1="p/'cache'/'packing_bound_mcts_seed_roots'"
new1="p/'cache'/'packing_bound_seed_roots'"
old2="p/'cache'/'simultaneous_sidechain_packing'"
new2="p/'cache'/'simultaneous_sidechain_packings'"
if old1 not in s or old2 not in s: raise RuntimeError('expected cache-root expressions are absent')
s=s.replace(old1,new1).replace(old2,new2)
p.write_text(s,encoding='utf-8')
print('R3C_PACKING_CACHE_ROOT_PATCH=PASS')
PY
 [ "$rc" -eq 0 ] || { cp -p "$BACKUP/$(basename "$TARGET")" "$TARGET"; printf 'STAGE_121R3C_R1_STATUS=FAIL\nRC=1481\nREASON=PATCH_FAILED\n'|tee "$SUMMARY"; return 148; }
 PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1 || rc=$?
 if [ "$rc" -ne 0 ]; then
   { echo 'STAGE_121R3C_R1_STATUS=FAIL'; echo 'RC=1481'; echo 'REASON=RESUMED_R3C_FAILED'; echo "R3C_RC=$rc";
     echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; }|tee "$SUMMARY"
   return 148
 fi
 { echo 'STAGE_121R3C_R1_STATUS=PASS'; echo 'PACKING_CACHE_ROOTS_REPAIRED=true'; echo 'RESUMED_R3C_STATUS=PASS';
   echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false';
   echo 'NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP'; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; }|tee "$SUMMARY"
}
main "$@"
