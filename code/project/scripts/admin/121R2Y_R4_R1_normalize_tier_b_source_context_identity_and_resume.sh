#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" TARGET SUMMARY=/tmp/a_x/121R2Y_R4_R1_SUMMARY.txt LOG=/tmp/a_x/121R2Y_R4_R1_normalize_tier_b_source_context_identity_and_resume.log BACKUP=/tmp/a_x/121R2Y_R4_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$ patch_rc=0 resume_rc=0
 TARGET="$P/scripts/admin/121R2Y_R4_deterministically_replay_tier_b_terminal_packing.sh";mkdir -p "$BACKUP";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Y_R4_R1_STATUS=FAIL\nRC=14441\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;};cp -a "$TARGET" "$BACKUP/"
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1 || patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old="""  seed=rb.get(str(c['root_id']));
  if seed is None:raise RuntimeError('Tier B seed root absent')
  value=r.replay(c,seed_root=seed)"""
new="""  seed=rb.get(str(c['root_id']));
  if seed is None:raise RuntimeError('Tier B seed root absent')
  seed=dict(seed)
  authoritative_source=str(c['context_id'])
  recorded_source=str(seed.get('source_context_id',authoritative_source))
  if recorded_source!=authoritative_source:raise RuntimeError('Tier B root/source context binding differs')
  seed['context_id']=authoritative_source
  seed['source_context_id']=authoritative_source
  value=r.replay(c,seed_root=seed)"""
if old in s:p.write_text(s.replace(old,new,1));print('TIER_B_SOURCE_CONTEXT_REPLAY_IDENTITY_PATCH=PASS')
elif new in s:print('TIER_B_SOURCE_CONTEXT_REPLAY_IDENTITY_PATCH=ALREADY_PRESENT')
else:raise SystemExit('Tier B replay identity patch anchor absent')
PY
 if [ "$patch_rc" -eq 0 ];then PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1||resume_rc=$?;else resume_rc=1;fi
 if [ "$patch_rc" -ne 0 ]||[ "$resume_rc" -ne 0 ];then { echo 'STAGE_121R2Y_R4_R1_STATUS=FAIL';echo 'RC=14441';echo "PATCH_RC=$patch_rc";echo "RESUME_RC=$resume_rc";echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=/tmp/a_x/121R2Y_R4_tier_b_terminal_packing_replay.stderr";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 { echo 'STAGE_121R2Y_R4_R1_STATUS=PASS';echo 'TIER_B_SOURCE_CONTEXT_IDENTITY_NORMALIZED=true';echo 'ROOT_ID_AND_POSE_BINDING_PRESERVED=true';echo 'DETERMINISTIC_PACKING_REPLAY_COMPLETE=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Y_R5_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Y_R4_SUMMARY.txt 2>/dev/null||true
}
main "$@"
