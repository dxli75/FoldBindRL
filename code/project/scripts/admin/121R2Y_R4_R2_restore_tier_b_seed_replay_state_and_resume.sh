#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" TARGET SUMMARY=/tmp/a_x/121R2Y_R4_R2_SUMMARY.txt LOG=/tmp/a_x/121R2Y_R4_R2_restore_tier_b_seed_replay_state_and_resume.log BACKUP=/tmp/a_x/121R2Y_R4_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$ patch_rc=0 resume_rc=0
 TARGET="$P/scripts/admin/121R2Y_R4_deterministically_replay_tier_b_terminal_packing.sh";mkdir -p "$BACKUP";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Y_R4_R2_STATUS=FAIL\nRC=14442\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;};cp -a "$TARGET" "$BACKUP/"
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1 || patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old="""  seed['context_id']=authoritative_source
  seed['source_context_id']=authoritative_source
  value=r.replay(c,seed_root=seed)"""
new="""  seed['context_id']=authoritative_source
  seed['source_context_id']=authoritative_source
  initial_sequence=str(seed.get('initial_sequence') or seed.get('sequence') or '')
  history=c.get('mutation_history')
  if not initial_sequence or not isinstance(history,list) or not history:raise RuntimeError('Tier B authoritative seed sequence/history absent')
  initial_budget=int(c.get('remaining_budget',-1))+len(history)
  if initial_budget<1 or initial_budget!=4:raise RuntimeError('Tier B initial mutation budget cannot be losslessly restored')
  seed['sequence']=initial_sequence
  seed['initial_mcts_state']={'context_id':authoritative_source,'sequence':initial_sequence,'mutation_history':[],'remaining_budget':initial_budget,'viable_packing_fingerprints':[],'rotamer_assignments':[]}
  value=r.replay(c,seed_root=seed)"""
if old in s:p.write_text(s.replace(old,new,1));print('TIER_B_SEED_REPLAY_STATE_RESTORE_PATCH=PASS')
elif new in s:print('TIER_B_SEED_REPLAY_STATE_RESTORE_PATCH=ALREADY_PRESENT')
else:raise SystemExit('Tier B normalized replay anchor absent')
PY
 if [ "$patch_rc" -eq 0 ];then PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1||resume_rc=$?;else resume_rc=1;fi
 if [ "$patch_rc" -ne 0 ]||[ "$resume_rc" -ne 0 ];then { echo 'STAGE_121R2Y_R4_R2_STATUS=FAIL';echo 'RC=14442';echo "PATCH_RC=$patch_rc";echo "RESUME_RC=$resume_rc";echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=/tmp/a_x/121R2Y_R4_tier_b_terminal_packing_replay.stderr";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 { echo 'STAGE_121R2Y_R4_R2_STATUS=PASS';echo 'TIER_B_INITIAL_SEQUENCE_RESTORED=true';echo 'TIER_B_INITIAL_MCTS_STATE_RESTORED=true';echo 'INITIAL_MUTATION_BUDGET=4';echo 'DETERMINISTIC_PACKING_REPLAY_COMPLETE=true';echo 'SEARCH_AND_REPLAY_FINGERPRINTS_EQUAL=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Y_R5_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Y_R4_SUMMARY.txt 2>/dev/null||true
}
main "$@"
