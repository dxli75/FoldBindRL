#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local AUDIT="$T/121R3C_R3_terminal_packing_fingerprint_authorities.json"
 local OLDV="$P/cache/mcts_portfolio_complex_validity_gates/81391bfa775b35c01cb1be3908bf22960d6058074c1196c4f213256f4d9294c1.json"
 local OLDC="$P/cache/mcts_portfolio_interface_chemistry/9e43245adeb16102ad8e5a3f8fffb15ba99ad1fe55685ab3da4aa71639de5804.json"
 local TARGET="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local RESULT="$T/121R3C_R4_packing_evidence_gate.json" SUMMARY="$T/121R3C_R4_SUMMARY.txt" STDERR="$T/121R3C_R4.stderr"
 local LOG="$T/121R3C_R4_apply_packing_evidence_gate_and_resume.log" BACKUP="$T/121R3C_R4_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
 :>"$LOG";:>"$STDERR";mkdir -p "$BACKUP"
 for x in "$PY" "$AUDIT" "$OLDV" "$OLDC" "$TARGET";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R4_STATUS=FAIL\nRC=1484\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 cp -p "$TARGET" "$BACKUP/" || return 148
 PYTHONPATH="$P/src" "$PY" - "$P" "$AUDIT" "$OLDV" "$OLDC" "$TARGET" "$RESULT" <<'PY' >"$LOG" 2>"$STDERR" || rc=$?
import hashlib,json,sys
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical
p,audit_path,vpath,cpath,target,result=map(Path,sys.argv[1:])
audit=json.load(open(audit_path));valid=json.load(open(vpath));chem=json.load(open(cpath))
bad={str(x['candidate_id']) for x in audit['candidates'] if int(x['unresolved_count'])>0}
good={str(x['candidate_id']) for x in audit['candidates'] if int(x['unresolved_count'])==0}
if len(good)!=2 or len(bad)!=1: raise RuntimeError('expected 2 resolvable and 1 unresolved candidates')
for row in valid['decisions']:
    if str(row['candidate_id']) in bad:
        row['validity_status']='FAIL'
        reasons=list(row.get('failure_reasons',[]))
        if 'PACKING_AUTHORITY_UNRESOLVED' not in reasons: reasons.append('PACKING_AUTHORITY_UNRESOLVED')
        row['failure_reasons']=reasons
valid['validity_pass_count']=sum(x['validity_status']=='PASS' for x in valid['decisions'])
valid['validity_fail_count']=len(valid['decisions'])-valid['validity_pass_count']
counts=dict(valid.get('failure_reason_counts',{}));counts['PACKING_AUTHORITY_UNRESOLVED']=len(bad)
valid['failure_reason_counts']=counts;valid['packing_evidence_gate_applied']=True
valid['packing_authority_unresolved_candidate_count']=len(bad)
for key in ('artifact_sha256','cache_path','roundtrip_verified'): valid.pop(key,None)
vraw=canonical(valid);vsha=hashlib.sha256(vraw).hexdigest();vout=p/'cache/mcts_portfolio_complex_validity_gates'/(vsha+'.json')
if vout.exists() and vout.read_bytes()!=vraw: raise RuntimeError('validity gate collision')
if not vout.exists(): vout.write_bytes(vraw)
chem['results']=[x for x in chem['results'] if str(x['candidate_id']) in good]
chem['candidate_count']=len(chem['results']);chem['source_validity_gate_sha256']=vsha
chem['packing_evidence_gate_applied']=True;chem['packing_authority_unresolved_candidate_count']=len(bad)
for key in ('artifact_sha256','cache_path','roundtrip_verified'): chem.pop(key,None)
craw=canonical(chem);csha=hashlib.sha256(craw).hexdigest();cout=p/'cache/mcts_portfolio_interface_chemistry'/(csha+'.json')
if cout.exists() and cout.read_bytes()!=craw: raise RuntimeError('chemistry collision')
if not cout.exists(): cout.write_bytes(craw)
s=target.read_text()
s=s.replace('81391bfa775b35c01cb1be3908bf22960d6058074c1196c4f213256f4d9294c1',vsha)
s=s.replace('9e43245adeb16102ad8e5a3f8fffb15ba99ad1fe55685ab3da4aa71639de5804',csha)
s=s.replace('--expected-candidate-count 3 --write >"$AR"','--expected-candidate-count 2 --write >"$AR"')
s=s.replace("a['candidate_count']==3","a['candidate_count']==2")
s=s.replace("t['rewarded_candidate_count']==3","t['rewarded_candidate_count']==2")
s=s.replace("t['backup_ready_count']==3","t['backup_ready_count']==2")
s=s.replace("echo 'REWARDED_CANDIDATE_COUNT=3'","echo 'REWARDED_CANDIDATE_COUNT=2'")
s=s.replace("echo 'BACKUP_READY_COUNT=3'","echo 'BACKUP_READY_COUNT=2'")
target.write_text(s)
doc={'status':'PASS','contract':'stage121r3c-r4-packing-evidence-gate-v1','resolvable_candidate_count':2,
     'unresolved_candidate_count':1,'unresolved_candidate_ids':sorted(bad),'filtered_validity_gate':str(vout),
     'filtered_validity_gate_sha256':vsha,'filtered_chemistry':str(cout),'filtered_chemistry_sha256':csha,
     'unresolved_candidate_terminal_reward':0.0,'unresolved_candidate_backup_ready':False,
     'physical_labels_fabricated':False,'source_artifacts_changed':False}
json.dump(doc,open(result,'w'),sort_keys=True)
print('R3C_PACKING_EVIDENCE_GATE_MATERIALIZATION=PASS')
PY
 [ "$rc" -eq 0 ]||{ cp -p "$BACKUP/$(basename "$TARGET")" "$TARGET";printf 'STAGE_121R3C_R4_STATUS=FAIL\nRC=1484\nREASON=EVIDENCE_GATE_BUILD_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 148;}
 PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1 || rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R4_STATUS=FAIL';echo 'RC=1484';echo 'REASON=RESUMED_R3C_FAILED';echo "R3C_RC=$rc";echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 { echo 'STAGE_121R3C_R4_STATUS=PASS';echo 'PACKING_EVIDENCE_GATE_APPLIED=true';echo 'RESOLVABLE_CANDIDATE_COUNT=2';echo 'UNRESOLVED_CANDIDATE_COUNT=1';echo 'UNRESOLVED_CANDIDATE_REWARD=0.0';echo 'UNRESOLVED_CANDIDATE_BACKUP_READY=false';echo 'RESUMED_R3C_STATUS=PASS';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP';echo "RESULT=$RESULT";echo "BACKUP=$BACKUP";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
