#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
SOURCE="$OUT/121R2V_R5C_wave0_snapshot_receipt.json"
STORE="$PROJECT/cache/generation4_terminal_candidate_portfolios"
RESULT="$OUT/121R2W_wave0_terminal_candidate_portfolio.json"
SUMMARY="$OUT/121R2W_SUMMARY.txt"
cd "$PROJECT";mkdir -p "$STORE"

"$PYTHON" - "$PROJECT" "$SOURCE" "$STORE" "$RESULT" <<'PY'
import hashlib,json,os,sys,tempfile
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical
p=Path(sys.argv[1]);source_path=Path(sys.argv[2]);store=Path(sys.argv[3]);result_path=Path(sys.argv[4])
def digest(v):return hashlib.sha256(canonical(v)).hexdigest()
def write(path,value):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(prefix='.'+path.name+'.',dir=str(path.parent))
 try:
  with os.fdopen(fd,'w',encoding='utf-8') as h:json.dump(value,h,sort_keys=True,separators=(',',':'));h.write('\n');h.flush();os.fsync(h.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
receipt=json.loads(source_path.read_text())
if receipt.get('status')!='PASS' or int(receipt.get('total_simulation_count',-1))!=24:raise RuntimeError('Wave0 receipt is not complete')
cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());source=json.loads((p/cfg['artifacts']['context']).read_text());contexts={str(x['context_id']):x for x in source['contexts']};statics={str(x['scaffold_static_id']):x for x in source['scaffolds']}
queues={};eligible_count=0
for tree_row in receipt['snapshots']:
 snap=json.loads(Path(tree_row['snapshot_path']).read_text());nodes={str(x['node_id']):x for x in snap['nodes']};ctx=contexts[str(snap['context_id'])];static=statics[str(ctx['scaffold_static_id'])];candidates=[]
 for node in nodes.values():
  if not node['mutation_history'] or not node['terminal_compatible_packing_fingerprints']:continue
  path=[];cur=node
  while cur is not None:
   path.append(str(cur['node_id']));parent=cur.get('parent_node_id');cur=None if parent is None else nodes[str(parent)]
  path.reverse();context_sequence_key=digest({'contract':'interleaved-context-sequence-key-v1','context_id':node['context_id'],'sequence':node['sequence']});identity={'contract':'mcts-novel-terminal-request-identity-v1','task_id':snap['task_id'],'node_id':node['node_id'],'sequence':node['sequence'],'path_fingerprint':digest(path)};request_id=digest(identity);visits=int(node['visits']);mean=float(node['value_sum'])/visits if visits else 0.0
  candidates.append({'contract':'mcts-novel-terminal-request-v1','request_id':request_id,'task_id':str(snap['task_id']),'root_id':str(snap['root_id']),'context_id':str(node['context_id']),'scaffold_id':str(static['scaffold_id']),'pose_id':str(ctx['pose_id']),'node_id':str(node['node_id']),'context_sequence_key':context_sequence_key,'sequence':str(node['sequence']),'mutation_history':[list(x) for x in node['mutation_history']],'remaining_budget':int(node['remaining_budget']),'terminal_compatible_packing_fingerprints':list(node['terminal_compatible_packing_fingerprints']),'search_path_node_ids':path,'path_fingerprint':digest(path),'node_visit_count':visits,'node_mean_current_value':mean,'source_snapshot_fingerprint':str(tree_row['snapshot_fingerprint']),'root_tier':str(tree_row['tier']),'structure_evaluation_status':'PENDING_ESMFOLD_THEN_BOLTZ','native_terminal_backup_status':'BLOCKED_PENDING_TERMINAL_TRUTH'})
 candidates.sort(key=lambda x:(-x['node_visit_count'],-x['node_mean_current_value'],x['node_id']));eligible_count+=len(candidates);queues[str(snap['root_id'])]=candidates[:2]
selected=[];request_ids=set();sequence_keys=set()
while len(selected)<8:
 progressed=False
 for root_id in sorted(queues):
  while queues[root_id] and len(selected)<8:
   c=queues[root_id].pop(0)
   if c['request_id'] in request_ids or c['context_sequence_key'] in sequence_keys:continue
   selected.append(c);request_ids.add(c['request_id']);sequence_keys.add(c['context_sequence_key']);progressed=True;break
 if not progressed:break
if not selected:raise RuntimeError('Wave0 produced no terminal-compatible candidate')
core={'contract':'stage121r2w-generation4-wave0-terminal-candidate-portfolio-v1','status':'PASS','target_id':'pdl1_generic_v1','generation':4,'run_id':'121R2V','wave_index':0,'source_wave_receipt_fingerprint':str(receipt['receipt_fingerprint']),'eligible_candidate_count':eligible_count,'selected_candidate_count':len(selected),'represented_root_count':len({x['root_id'] for x in selected}),'tier_a_selected_count':sum(x['root_tier'].startswith('TIER_A') for x in selected),'tier_b_selected_count':sum(x['root_tier'].startswith('TIER_B') for x in selected),'global_candidate_limit':8,'per_root_candidate_limit':2,'terminal_information_used_for_selection':False,'esmfold_executed':False,'dssp_executed':False,'boltz_executed':False,'native_backup_executed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'candidates':selected,'next_stage':'121R2X_BUILD_AND_LAUNCH_WAVE0_ESMFOLD_WORKPLAN'}
portfolio={**core,'portfolio_fingerprint':digest(core)};dest=store/(portfolio['portfolio_fingerprint']+'.json');write(dest,portfolio);write(result_path,{**portfolio,'portfolio_path':str(dest)})
PY

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
from pathlib import Path
r=json.loads(Path(sys.argv[1]).read_text());Path(sys.argv[2]).write_text('STAGE_121R2W_STATUS=PASS\nWAVE0_TERMINAL_CANDIDATE_PORTFOLIO_READY=true\nELIGIBLE_CANDIDATE_COUNT='+str(r['eligible_candidate_count'])+'\nSELECTED_CANDIDATE_COUNT='+str(r['selected_candidate_count'])+'\nREPRESENTED_ROOT_COUNT='+str(r['represented_root_count'])+'\nTIER_A_SELECTED_COUNT='+str(r['tier_a_selected_count'])+'\nTIER_B_SELECTED_COUNT='+str(r['tier_b_selected_count'])+'\nTERMINAL_INFORMATION_USED_FOR_SELECTION=false\nESMFOLD_EXECUTED=false\nDSSP_EXECUTED=false\nBOLTZ_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nPORTFOLIO='+r['portfolio_path']+'\nNEXT_STAGE=121R2X_BUILD_AND_LAUNCH_WAVE0_ESMFOLD_WORKPLAN\n')
PY
cat "$SUMMARY";cat "$RESULT"
