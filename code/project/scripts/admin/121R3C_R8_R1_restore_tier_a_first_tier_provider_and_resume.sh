#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local TARGET="$P/scripts/admin/121R3C_R8_deterministically_replay_unresolved_tier_a_packing.sh"
 local SUMMARY="$T/121R3C_R8_R1_SUMMARY.txt" LOG="$T/121R3C_R8_R1_restore_tier_a_first_tier_provider_and_resume.log"
 local BACKUP="$T/121R3C_R8_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$";:>"$LOG";mkdir -p "$BACKUP"
 [ -f "$TARGET" ]||{ printf 'STAGE_121R3C_R8_R1_STATUS=FAIL\nRC=14881\nREASON=R8_SCRIPT_MISSING\n'|tee "$SUMMARY";return 148;}
 cp -p "$TARGET" "$BACKUP/"||return 148
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1||rc=$?
import sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text()
old='candidate_limit=32,cumulative_probability=.995'
new='candidate_limit=16,cumulative_probability=.99'
if old not in s: raise RuntimeError('R8 deep-provider configuration anchor absent')
s=s.replace(old,new,1)
s=s.replace("'initial_mutation_budget':budget,","'initial_mutation_budget':budget,'provider_config':'16_BY_0.99',")
p.write_text(s);print('TIER_A_FIRST_TIER_PROVIDER_RESTORE_PATCH=PASS')
PY
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$TARGET")" "$TARGET";printf 'STAGE_121R3C_R8_R1_STATUS=FAIL\nRC=14881\nREASON=PATCH_FAILED\n'|tee "$SUMMARY";return 148;}
 PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1||rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R8_R1_STATUS=FAIL';echo 'RC=14881';echo 'REASON=FIRST_TIER_REPLAY_FAILED';echo "R8_RC=$rc";echo 'FINGERPRINT_EQUALITY_REQUIRED=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 { echo 'STAGE_121R3C_R8_R1_STATUS=PASS';echo 'TIER_A_FIRST_TIER_PROVIDER_RESTORED=true';echo 'PROVIDER_CONFIG=16_BY_0.99';echo 'DETERMINISTIC_PACKING_REPLAY_COMPLETE=true';echo 'SEARCH_AND_REPLAY_FINGERPRINTS_EQUAL=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_R9_MATERIALIZE_REPLAYED_TIER_A_EVIDENCE_AND_REBUILD_REWARD';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
