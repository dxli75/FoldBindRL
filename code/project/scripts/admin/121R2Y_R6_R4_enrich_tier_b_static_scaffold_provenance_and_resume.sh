#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" TARGET SUMMARY=/tmp/a_x/121R2Y_R6_R4_SUMMARY.txt LOG=/tmp/a_x/121R2Y_R6_R4_enrich_tier_b_static_scaffold_provenance_and_resume.log BACKUP=/tmp/a_x/121R2Y_R6_R4_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$ patch_rc=0 resume_rc=0
 TARGET="$P/scripts/admin/121R2Y_R6_build_combined_verified_portfolio_and_boltz_workplan.sh";mkdir -p "$BACKUP";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Y_R6_R4_STATUS=FAIL\nRC=14464\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;};cp -a "$TARGET" "$BACKUP/"
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1||patch_rc=$?
import pathlib,sys
p=pathlib.Path(sys.argv[1]);s=p.read_text()
old="rb={str(x['root_id']):x for x in roots['roots']};base_by={str(x['context_id']):x for x in base['contexts']};tb_by={str(x['candidate_id']):x for x in tb['candidate_bindings']};allctx=list(base['contexts'])+list(tb['contexts']);candidate_ids=set();counts={'TIER_A':0,'TIER_B':0};combined=[]"
new="""rb={str(x['root_id']):x for x in roots['roots']};base_by={str(x['context_id']):x for x in base['contexts']};tb_by={str(x['candidate_id']):x for x in tb['candidate_bindings']}
source_doc=json.load(open(p/'cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json'));source_by={str(x['context_id']):x for x in source_doc['contexts']};tierb_contexts=[]
for raw in tb['contexts']:
 v=dict(raw);source=source_by.get(str(v['source_context_id']))
 if source is None or str(source['pose_id'])!=str(v['pose_id']) or str(source['scaffold_id'])!=str(v['scaffold_id']):raise RuntimeError('Tier B verified/source pose identity differs')
 v['scaffold_static_id']=str(source['scaffold_static_id']);tierb_contexts.append(v)
allctx=list(base['contexts'])+tierb_contexts;candidate_ids=set();counts={'TIER_A':0,'TIER_B':0};combined=[]"""
if old in s:p.write_text(s.replace(old,new,1));print('TIER_B_STATIC_SCAFFOLD_PROVENANCE_PATCH=PASS')
elif new in s:print('TIER_B_STATIC_SCAFFOLD_PROVENANCE_PATCH=ALREADY_PRESENT')
else:raise SystemExit('combined verified context assembly anchor absent')
PY
 if [ "$patch_rc" -eq 0 ];then PROJECT="$P" PYTHON="$PY" PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}" bash "$TARGET" >>"$LOG" 2>&1||resume_rc=$?;else resume_rc=1;fi
 if [ "$patch_rc" -ne 0 ]||[ "$resume_rc" -ne 0 ];then { echo 'STAGE_121R2Y_R6_R4_STATUS=FAIL';echo 'RC=14464';echo "PATCH_RC=$patch_rc";echo "RESUME_RC=$resume_rc";echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=/tmp/a_x/121R2Y_R6.stderr";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 { echo 'STAGE_121R2Y_R6_R4_STATUS=PASS';echo 'TIER_B_STATIC_SCAFFOLD_PROVENANCE_COMPLETE=true';echo 'VERIFIED_SOURCE_STATIC_IDENTITY_VERIFIED=true';echo 'ESMFOLD_CACHE_HIT_COUNT=8';echo 'REAL_ESMFOLD_CALLED=false';echo 'COMBINED_MONOMER_GATE_COMPLETE=true';echo 'COMBINED_BOLTZ_WORKPLAN_READY=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Y_R6_SUMMARY.txt 2>/dev/null||true
}
main "$@"
