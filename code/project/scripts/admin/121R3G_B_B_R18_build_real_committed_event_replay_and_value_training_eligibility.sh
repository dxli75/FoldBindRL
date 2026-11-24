#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R18"
R17="$TMP_ROOT/121R3G_B_B_R17_restored_real_tree_terminal_backup_authority.json";BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json";REPLAY_ROOT="$PROJECT/cache/generation4_native_terminal_replays";OUTPUT_ROOT="$PROJECT/cache/generation4_multi_wave_rl_replays";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_real_committed_event_replay.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_build_real_committed_event_replay_and_value_training_eligibility.log"
mkdir -p "$TMP_ROOT" "$OUTPUT_ROOT";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R18_STATUS=FAIL\nRC=1530\nREASON=%s\nREPLAY_BUILT=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 153; }
[[ -f "$R17" && -f "$BINDING" && -d "$REPLAY_ROOT" ]]||fail MISSING_REAL_REPLAY_AUTHORITY
"$PYTHON" - "$R17" "$BINDING" "$REPLAY_ROOT" "$OUTPUT_ROOT" "$RESULT" <<'PY' 2>"$STDERR"||fail REAL_COMMITTED_EVENT_REPLAY_BUILD_FAILED
import hashlib,json,os,sys,tempfile
from pathlib import Path
r17p,bindingp,replay_root,out_root,resultp=map(Path,sys.argv[1:]);r17=json.loads(r17p.read_text());binding=json.loads(bindingp.read_text());assert r17.get('status')=='PASS' and r17.get('real_committed_terminal_snapshot_selected') is True;assert binding.get('status')=='PASS'
authority=r17['selected_authority'];root_id=str(authority['root_id']);assert root_id==str(binding['root_id']);tree_id=str(binding['tree_id']);events=set(map(str,authority['applied_event_ids']))
def digest(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':')).encode()).hexdigest()
matches=[]
for p in replay_root.glob('*.json'):
 try:d=json.loads(p.read_text())
 except Exception:continue
 for rec in d.get('records',()):
  if str(rec.get('backup_event_id','')) not in events:continue
  view={k:v for k,v in rec.items() if k!='replay_record_id'}
  if digest(view)!=rec.get('replay_record_id'):raise RuntimeError('source replay record fingerprint differs')
  if str(rec.get('root_id',''))!=root_id:raise RuntimeError('source replay root differs')
  if str(rec.get('committed_snapshot_fingerprint',''))!=str(authority['snapshot_fingerprint']):raise RuntimeError('source replay committed snapshot differs')
  matches.append((p,d,rec))
if len(matches)!=len(events):raise RuntimeError(f'real replay event inventory differs:{len(matches)} != {len(events)}')
records=[]
for source_path,source,rec in matches:
 record={'contract':'generation4-multi-wave-committed-terminal-replay-record-v1','tree_id':tree_id,'root_id':root_id,'candidate_id':rec['candidate_id'],'terminal_node_id':rec['terminal_node_id'],'search_path_node_ids':rec['search_path_node_ids'],'terminal_value_target':float(rec['terminal_value_target']),'backup_event_id':rec['backup_event_id'],'source_terminal_decision_fingerprint':rec['source_terminal_decision_fingerprint'],'source_snapshot_fingerprint':rec['source_snapshot_fingerprint'],'committed_snapshot_fingerprint':rec['committed_snapshot_fingerprint'],'committed_snapshot_path':rec['committed_snapshot_path'],'source_replay_record_id':rec['replay_record_id'],'source_replay_path':str(source_path),'value_supervision_available':True,'policy_target_available':False,'supervision_kind':'TERMINAL_VALUE_ONLY'};record['replay_record_id']=digest(record);records.append(record)
replay={'contract':'generation4-multi-wave-committed-terminal-replay-v1','status':'PASS','tree_id':tree_id,'root_id':root_id,'record_count':len(records),'records':sorted(records,key=lambda x:x['replay_record_id']),'value_supervision_record_count':len(records),'policy_supervision_record_count':0,'value_training_eligible':True,'policy_training_eligible':False,'combined_policy_value_training_eligible':False,'eligibility_status':'VALUE_READY_POLICY_TARGET_PENDING','production_rl_training_eligible':False,'training_started':False,'source_real_terminal_authority':str(r17p)};sha=digest(replay);replay['artifact_sha256']=sha;path=out_root/f'{sha}.json';replay['cache_path']=str(path)
encoded=(json.dumps(replay,sort_keys=True)+'\n').encode()
if path.exists() and path.read_bytes()!=encoded:raise RuntimeError('immutable multi-wave replay differs')
if not path.exists():
 fd,tmp=tempfile.mkstemp(prefix='.'+sha+'.',dir=out_root)
 try:
  with os.fdopen(fd,'wb') as h:h.write(encoded);h.flush();os.fsync(h.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
check=json.loads(path.read_text());assert check['artifact_sha256']==sha and check['record_count']==len(events)
out={'status':'PASS','contract':'stage121r3g-b-b-r18-real-committed-event-replay-v1','replay':str(path),'replay_sha256':sha,'real_committed_event_count':len(records),'authoritative_tree_id_bound':True,'legacy_snapshot_tree_identity_compatibility_binding_used':authority.get('tree_id') is None,'physical_identity_fabricated':False,'value_training_eligible':True,'policy_training_eligible':False,'combined_policy_value_training_eligible':False,'production_rl_training_eligible':False,'replay_built':True,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R3G_B_B_R19_BUILD_MCTS_VISIT_POLICY_TARGET_AND_COMBINED_REPLAY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
PY
printf 'STAGE_121R3G_B_B_R18_STATUS=PASS\nREAL_COMMITTED_EVENT_REPLAY_BUILT=true\nAUTHORITATIVE_TREE_ID_BOUND=true\nVALUE_TRAINING_ELIGIBLE=true\nPOLICY_TRAINING_ELIGIBLE=false\nCOMBINED_POLICY_VALUE_TRAINING_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R19_BUILD_MCTS_VISIT_POLICY_TARGET_AND_COMBINED_REPLAY\nLOG=%s\n' "$RESULT" "$LOG"|tee "$SUMMARY"
