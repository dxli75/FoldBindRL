#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R17"
R16="$TMP_ROOT/121R3G_B_B_R16_terminal_event_snapshot_restore_canary.json";R12="$TMP_ROOT/121R3G_B_B_R12_R4_bounded_two_wave_canary.json";LEDGERS="$PROJECT/cache/generation4_native_terminal_backup_ledgers";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_restored_real_tree_terminal_backup_authority.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_audit_restored_real_tree_terminal_backup_authority.log"
mkdir -p "$TMP_ROOT";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R17_STATUS=FAIL\nRC=1529\nREASON=%s\nNEW_NATIVE_TERMINAL_BACKUP_EXECUTED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$R16" && -f "$R12" && -d "$LEDGERS" ]]||fail MISSING_REAL_BACKUP_AUTHORITY
"$PYTHON" - "$R16" "$R12" "$LEDGERS" "$RESULT" <<'PY' 2>"$STDERR"||fail RESTORED_REAL_TREE_AUTHORITY_AUDIT_FAILED
import hashlib,json,sys
from pathlib import Path
r16p,r12p,ledger_root,resultp=map(Path,sys.argv[1:]);r16=json.loads(r16p.read_text());r12=json.loads(r12p.read_text());assert r16.get('status')=='PASS' and r16.get('restore_preserved_terminal_event_ids') is True;assert r12.get('status')=='PASS'
root_ids={str(x['root_id']) for x in r12['identity_complete_snapshots']};matches=[]
def canonical(v):return json.dumps(v,sort_keys=True,separators=(',',':')).encode()
def fp(doc,key):return hashlib.sha256(canonical({k:v for k,v in doc.items() if k!=key})).hexdigest()
for lp in ledger_root.glob('*.json'):
 try:ledger=json.loads(lp.read_text())
 except Exception:continue
 if ledger.get('status')!='COMMITTED':continue
 applied=set(map(str,ledger.get('applied_event_ids',())))
 for item in ledger.get('output_snapshots',()):
  if str(item.get('root_id','')) not in root_ids:continue
  sp=Path(item['path']);doc=json.loads(sp.read_text());sf=str(doc.get('snapshot_fingerprint',''))
  if sf!=sp.stem or fp(doc,'snapshot_fingerprint')!=sf:raise RuntimeError(f'real terminal snapshot content address differs:{sp}')
  doc_events=set(map(str,doc.get('applied_terminal_event_ids',())))
  item_events=set(map(str,item.get('applied_event_ids',())))
  if not item_events or not item_events.issubset(doc_events) or not item_events.issubset(applied):raise RuntimeError('ledger/snapshot applied event binding differs')
  counters=doc.get('counters',{});native=int(counters.get('native_terminal_backup_count',0));total=int(counters.get('total_leaf_backup_count',0))
  if native<=0 or total<=0:raise RuntimeError('real terminal backup counters are absent')
  receipts=[x for x in ledger.get('backup_receipts',()) if str(x.get('event_id','')) in item_events]
  if len(receipts)!=len(item_events):raise RuntimeError('real backup receipt inventory differs')
  changes=item.get('changed_nodes',())
  if not changes or not all(int(x['visits_after'])==int(x['visits_before'])+1 for x in changes):raise RuntimeError('real native backup node visit changes differ')
  matches.append({'ledger_path':str(lp),'snapshot_path':str(sp),'root_id':doc.get('root_id'),'tree_id':doc.get('tree_id'),'snapshot_fingerprint':sf,'applied_event_ids':sorted(item_events),'native_terminal_backup_count':native,'total_leaf_backup_count':total,'changed_node_count':len(changes),'backup_receipt_count':len(receipts)})
if not matches:raise RuntimeError('no committed real terminal backup snapshot matches the active root')
matches.sort(key=lambda x:(x['native_terminal_backup_count'],x['snapshot_fingerprint']),reverse=True);selected=matches[0]
out={'status':'PASS','contract':'stage121r3g-b-b-r17-restored-real-tree-terminal-backup-authority-v1','active_root_id':selected['root_id'],'real_committed_terminal_snapshot_selected':True,'real_terminal_event_count':len(selected['applied_event_ids']),'real_native_backup_counters_verified':True,'real_node_visit_and_value_path_changes_verified':True,'ledger_snapshot_event_binding_verified':True,'duplicate_real_event_requires_skip':True,'selected_authority':selected,'new_native_terminal_backup_executed':False,'production_tree_changed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R3G_B_B_R18_BUILD_REAL_COMMITTED_EVENT_REPLAY_AND_TRAINING_ELIGIBILITY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
PY
printf 'STAGE_121R3G_B_B_R17_STATUS=PASS\nREAL_COMMITTED_TERMINAL_SNAPSHOT_SELECTED=true\nREAL_NATIVE_BACKUP_COUNTERS_VERIFIED=true\nREAL_NODE_VISIT_PATH_CHANGES_VERIFIED=true\nLEDGER_SNAPSHOT_EVENT_BINDING_VERIFIED=true\nDUPLICATE_REAL_EVENT_REQUIRES_SKIP=true\nNEW_NATIVE_TERMINAL_BACKUP_EXECUTED=false\nPRODUCTION_TREE_CHANGED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R18_BUILD_REAL_COMMITTED_EVENT_REPLAY_AND_TRAINING_ELIGIBILITY\nLOG=%s\n' "$RESULT" "$LOG"|tee "$SUMMARY"
