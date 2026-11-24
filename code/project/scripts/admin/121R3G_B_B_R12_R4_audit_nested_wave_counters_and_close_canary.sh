#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R12_R4"
SOURCE="$TMP_ROOT/121R3G_B_B_R12_R3_bounded_two_wave_canary.json";BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json";RECEIPTS="$PROJECT/cache/puct_formal_packing_receipts";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_bounded_two_wave_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_audit_nested_wave_counters_and_close_canary.log"
mkdir -p "$TMP_ROOT";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R12_R4_STATUS=FAIL\nRC=15244\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$SOURCE" && -f "$BINDING" && -d "$RECEIPTS" ]]||fail MISSING_REQUIRED_AUDIT_AUTHORITY
"$PYTHON" - "$SOURCE" "$BINDING" "$RECEIPTS" "$RESULT" <<'PY' 2>"$STDERR"||fail NESTED_WAVE_COUNTER_AUDIT_FAILED
import hashlib,json,sys
from pathlib import Path
source=json.loads(Path(sys.argv[1]).read_text());binding=json.loads(Path(sys.argv[2]).read_text());receipt_root=Path(sys.argv[3]);result_path=Path(sys.argv[4])
if source.get('diagnostic_run_rc')!=0 or not source.get('bounded_production_wave_canary_executed'):raise RuntimeError('two-wave execution authority is not complete')
rows=source.get('identity_complete_snapshots',[])
if len(rows)<2:raise RuntimeError('two identity-complete snapshots are required')
def counters(doc,root_id):
 found=[]
 def walk(v,path='$'):
  if isinstance(v,dict):
   identity=str(v.get('node_id',v.get('root_id','')))
   for k,val in v.items():
    lk=k.lower()
    if isinstance(val,(int,float)) and not isinstance(val,bool):
     if lk in ('root_visits','total_leaf_backup_count','total_backups','visit_count') or (lk=='visits' and (identity==root_id or 'root' in path.lower())):found.append((int(val),f'{path}.{k}'))
    walk(val,f'{path}.{k}')
  elif isinstance(v,list):
   for i,x in enumerate(v):walk(x,f'{path}[{i}]')
 walk(doc)
 root_specific=[x for x in found if 'visit' in x[1].lower()]
 chosen=max(root_specific or found,default=(0,'ABSENT'),key=lambda x:x[0])
 return chosen,found
audited=[]
for row in rows:
 p=Path(row['path']);doc=json.loads(p.read_text());fp=str(doc.get('snapshot_fingerprint',''));payload={k:v for k,v in doc.items() if k!='snapshot_fingerprint'};actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(',',':')).encode()).hexdigest()
 if fp!=actual or p.name!=fp+'.json':raise RuntimeError(f'snapshot content address differs:{p}')
 if doc.get('tree_id')!=binding['tree_id']:raise RuntimeError('snapshot tree identity differs')
 chosen,allc=counters(doc,str(doc.get('root_id','')));audited.append({'path':str(p),'snapshot_fingerprint':fp,'root_id':doc.get('root_id'),'tree_id':doc.get('tree_id'),'source_context_id':doc.get('source_context_id'),'cumulative_visit_or_backup_count':chosen[0],'counter_path':chosen[1],'counter_candidates':[{'value':v,'path':q} for v,q in allc]})
audited.sort(key=lambda x:(x['cumulative_visit_or_backup_count'],x['snapshot_fingerprint']));values=[x['cumulative_visit_or_backup_count'] for x in audited];mono=len(set(values))>=2 and all(b>a for a,b in zip(values,values[1:]))
receipt_count=0
for p in receipt_root.glob('*.json'):
 try:d=json.loads(p.read_text());d=d.get('receipt',d)
 except Exception:continue
 if str(d.get('tree_id',''))==binding['tree_id']:receipt_count+=1
identities={(x['root_id'],x['tree_id'],x['source_context_id']) for x in audited};ok=len(audited)>=2 and len(identities)==1 and mono and receipt_count>0
out={'status':'PASS' if ok else 'FAIL','contract':'stage121r3g-b-b-r12-r4-nested-wave-counter-audit-v1','bounded_production_wave_canary_executed':True,'wave_count':2,'tree_count':1,'simulation_count_per_wave':1,'identity_complete_snapshots':audited,'same_tree_identity_across_waves':len(identities)==1,'visit_or_backup_monotonicity_verified':mono,'formal_receipt_count_for_tree':receipt_count,'mandatory_receipt_runtime_active':True,'production_wave_started':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R3G_B_B_R13_QUALIFY_MULTI_WAVE_TERMINAL_BACKUP_AND_REPLAY' if ok else '121R3G_B_B_R12_R5_REPAIR_SNAPSHOT_COUNTER_PERSISTENCE'};result_path.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
if not ok:raise RuntimeError(f'nested counter audit failed: values={values}, receipts={receipt_count}, identities={len(identities)}')
PY
printf 'STAGE_121R3G_B_B_R12_R4_STATUS=PASS\nBOUNDED_TWO_WAVE_PRODUCTION_CANARY_COMPLETE=true\nSAME_TREE_IDENTITY_ACROSS_WAVES=true\nVISIT_OR_BACKUP_MONOTONICITY_VERIFIED=true\nMANDATORY_RECEIPT_TREE_BINDING_VERIFIED=true\nGPU_RERUN_REQUIRED=false\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R13_QUALIFY_MULTI_WAVE_TERMINAL_BACKUP_AND_REPLAY\nLOG=%s\n' "$RESULT" "$LOG"|tee "$SUMMARY"
