#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json";STATE_PATH_FILE="$OUT_ROOT/121R3G_B_B_R20_R4_R9.state_path";PID_FILE="$OUT_ROOT/121R3G_B_B_R20_R4_R9.pid"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1_pose_authority_and_action_space_audit.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1_audit_resolved_action_space_and_discover_pose_authorities.log"
mkdir -p "$OUT_ROOT";exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R9_R1_STATUS=FAIL\nRC=1581\nREASON=%s\nSOURCE_ARTIFACTS_CHANGED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_EXECUTED=false\nSTDERR=%s\nLOG=%s\n' "$1" "$STDERR" "$LOG"|tee "$SUMMARY";exit 158; }
for f in "$CONFIG" "$STATE_PATH_FILE" "$PID_FILE";do [[ -f "$f" ]]||fail "REQUIRED_FILE_ABSENT:$f";done
STATE=$(cat "$STATE_PATH_FILE");[[ -f "$STATE" ]]||fail R9_STATE_ABSENT
PID=$(cat "$PID_FILE");if kill -0 "$PID" 2>/dev/null;then fail OLD_R9_PROCESS_STILL_RUNNING;fi
set +e
"$PYTHON" - "$PROJECT" "$CONFIG" "$STATE" "$RESULT" 2>"$STDERR" <<'PY'
import collections,hashlib,json,pathlib,re,sys
project,config_path,state_path,result=map(pathlib.Path,sys.argv[1:]);cfg=json.loads(config_path.read_text());state=json.loads(state_path.read_text())
workplan_step=state.get('steps',{}).get('02_mcts_workplan',{}).get('result',{});workplan_path=pathlib.Path(str(workplan_step.get('cache_path','')))
if not workplan_path.is_file():raise RuntimeError('R9 workplan authority absent')
workplan=json.loads(workplan_path.read_text());tasks=workplan.get('tasks',[])
current={}
for key,value in cfg.get('artifacts',{}).items():
 p=pathlib.Path(str(value));p=p if p.is_absolute() else project/p
 current[key]={'path':str(p.resolve()),'exists':p.exists(),'sha256':hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None}
root_path=pathlib.Path(current['packing_roots']['path']);root_doc=json.loads(root_path.read_text())

def walk(value):
 if isinstance(value,dict):
  yield value
  for child in value.values():yield from walk(child)
 elif isinstance(value,list):
  for child in value:yield from walk(child)

root_records={str(x.get('root_id')):x for x in walk(root_doc) if isinstance(x,dict) and x.get('root_id')}
def recursive_keys(value):
 keys=set()
 if isinstance(value,dict):
  keys.update(map(str,value));
  for child in value.values():keys.update(recursive_keys(child))
 elif isinstance(value,list):
  for child in value:keys.update(recursive_keys(child))
 return keys
def first_value(value,names):
 if isinstance(value,dict):
  for name in names:
   if name in value and value[name] not in (None,[],{}):return value[name]
  for child in value.values():
   found=first_value(child,names)
   if found is not None:return found
 elif isinstance(value,list):
  for child in value:
   found=first_value(child,names)
   if found is not None:return found
 return None

resolved=[]
for task in tasks:
 rid=str(task.get('root_id'));record=root_records.get(rid,{});keys=recursive_keys(record)
 resolved.append({'root_id':rid,'scaffold_id':task.get('scaffold_id'),'pose_id':task.get('pose_id'),'context_id':task.get('context_id'),'root_record_resolved':bool(record),'sequence_resolved':first_value(record,('initial_sequence','seed_sequence','sequence')) is not None,'design_constraint_resolved':bool(keys.intersection({'design_mask','designable_positions','allowed_positions','geometry_bound_design_mask','mutation_mask'})),'mutation_budget_resolved':first_value(record,('mutation_budget','maximum_mutations','remaining_mutation_budget')) is not None,'root_record_keys':sorted(keys)})

scan_dirs=('generalized_scaffold_pose_contexts','rotamer_verified_contexts','packing_bound_seed_roots','packing_policy_features','generation4_packing_policy_features','generation4_policy_value_model_inputs','interaction_fields','simultaneous_sidechain_packings','mcts_terminal_candidate_portfolios','generation4_terminal_candidate_portfolios')
sha_re=re.compile(r'^[0-9a-f]{64}$');inventory=[]
for dirname in scan_dirs:
 root=project/'cache'/dirname
 if not root.is_dir():continue
 for p in root.glob('*.json'):
  try:
   raw=p.read_bytes();doc=json.loads(raw);contract=str(doc.get('contract','')) if isinstance(doc,dict) else '';refs=sorted({str(v) for obj in walk(doc) for v in obj.values() if isinstance(v,str) and sha_re.fullmatch(v)})
   counts={k:doc.get(k) for k in ('context_count','verified_context_count','root_count','candidate_count','scaffold_count','wave0_tier_a_covered_count') if isinstance(doc,dict) and k in doc}
   inventory.append({'cache_family':dirname,'path':str(p),'sha256':hashlib.sha256(raw).hexdigest(),'content_address_valid':hashlib.sha256(raw).hexdigest()==p.stem,'mtime_ns':p.stat().st_mtime_ns,'contract':contract,'counts':counts,'references':refs,'generation4_hint':'generation4' in dirname.lower() or 'generation4' in contract.lower()})
  except Exception as error:inventory.append({'cache_family':dirname,'path':str(p),'read_error':str(error),'mtime_ns':p.stat().st_mtime_ns})
inventory.sort(key=lambda x:x.get('mtime_ns',0),reverse=True)
current_shas={v['sha256'] for v in current.values() if v.get('sha256')};candidates=[x for x in inventory if x.get('sha256') not in current_shas and (x.get('generation4_hint') or x.get('cache_family') in ('generalized_scaffold_pose_contexts','rotamer_verified_contexts','packing_bound_seed_roots','packing_policy_features','interaction_fields'))]
doc={'contract':'stage121r3g-b-b-r20-r4-r9-r1-pose-authority-action-space-audit-v1','status':'PASS','r9_cycle_id':state.get('cycle_id'),'r9_last_recorded_status':state.get('status'),'r9_last_recorded_step':state.get('current_step'),'r9_process_running':False,'r9_classification':'ABANDONED_LEGACY_ROOT_DIAGNOSTIC','current_config_artifacts':current,'current_workplan':str(workplan_path),'current_task_count':len(tasks),'current_unique_pose_count':len({x.get('pose_id') for x in tasks}),'current_unique_scaffold_count':len({x.get('scaffold_id') for x in tasks}),'resolved_root_record_count':sum(x['root_record_resolved'] for x in resolved),'resolved_sequence_count':sum(x['sequence_resolved'] for x in resolved),'resolved_design_constraint_count':sum(x['design_constraint_resolved'] for x in resolved),'resolved_mutation_budget_count':sum(x['mutation_budget_resolved'] for x in resolved),'resolved_roots':resolved,'candidate_authority_inventory':candidates[:100],'mask_none_interpretation':'TOP_LEVEL_WORKPLAN_OMISSION_IS_NOT_ACTION_SPACE_EVIDENCE','automatic_rebinding_performed':False,'source_artifacts_changed':False,'model_and_checkpoint_changed':False,'training_executed':False,'next_stage':'121R3G_B_B_R20_R4_R9_R2_SELECT_AND_REBIND_COHERENT_RECOMPUTED_POSE_ROOT_CHAIN'};result.write_text(json.dumps(doc,sort_keys=True,separators=(',',':'))+'\n');print(json.dumps({k:doc[k] for k in ('status','r9_classification','current_task_count','current_unique_pose_count','resolved_root_record_count','resolved_sequence_count','resolved_design_constraint_count','resolved_mutation_budget_count','automatic_rebinding_performed','next_stage')},sort_keys=True))
PY
rc=$?;set -e;((rc==0))||fail POSE_AUTHORITY_AND_ACTION_SPACE_AUDIT_FAILED
"$PYTHON" - "$RESULT" <<'PY' | tee "$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1_candidate_authorities.txt"
import json,sys
d=json.load(open(sys.argv[1]));print('CURRENT CONFIG ARTIFACTS')
for k,v in d['current_config_artifacts'].items():print(k,v['sha256'],v['path'])
print('\nRESOLVED ACTION-SPACE COUNTS');print('tasks',d['current_task_count'],'poses',d['current_unique_pose_count'],'root_records',d['resolved_root_record_count'],'sequences',d['resolved_sequence_count'],'design_constraints',d['resolved_design_constraint_count'],'mutation_budgets',d['resolved_mutation_budget_count'])
print('\nNEWER/GENERATION4 CANDIDATE AUTHORITIES')
for x in d['candidate_authority_inventory'][:60]:print(x.get('cache_family'),x.get('sha256'),x.get('contract'),x.get('counts'),x.get('path'))
PY
printf 'STAGE_121R3G_B_B_R20_R4_R9_R1_STATUS=PASS\nOLD_R9_PROCESS_STOPPED=true\nOLD_R9_CLASSIFICATION=ABANDONED_LEGACY_ROOT_DIAGNOSTIC\nMASK_NONE_IS_NOT_ACTION_SPACE_EVIDENCE=true\nRESOLVED_ACTION_SPACE_AUDITED=true\nAUTOMATIC_REBINDING_PERFORMED=false\nSOURCE_ARTIFACTS_CHANGED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_EXECUTED=false\nRESULT=%s\nCANDIDATES=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R9_R2_SELECT_AND_REBIND_COHERENT_RECOMPUTED_POSE_ROOT_CHAIN\nLOG=%s\n' "$RESULT" "$OUT_ROOT/121R3G_B_B_R20_R4_R9_R1_candidate_authorities.txt" "$LOG"|tee "$SUMMARY"
