#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
TIER_A="$OUT/121R2V_R4_R11_tier_a_continuation.json"
TIER_B="$OUT/121R2V_R5B_tier_b_continuation.json"
STORE="$PROJECT/cache/generation4_mixed_tier_wave_receipts"
RESULT="$OUT/121R2V_R5C_wave0_snapshot_receipt.json"
SUMMARY="$OUT/121R2V_R5C_SUMMARY.txt"
cd "$PROJECT";mkdir -p "$STORE"

"$PYTHON" - "$TIER_A" "$TIER_B" "$STORE" "$RESULT" <<'PY'
import hashlib,json,os,sys,tempfile
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical
a_path,b_path,store,result_path=map(Path,sys.argv[1:])
def digest(v):return hashlib.sha256(canonical(v)).hexdigest()
def write(path,value):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(prefix='.'+path.name+'.',dir=str(path.parent))
 try:
  with os.fdopen(fd,'w',encoding='utf-8') as h:json.dump(value,h,sort_keys=True,separators=(',',':'));h.write('\n');h.flush();os.fsync(h.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
a=json.loads(a_path.read_text());b=json.loads(b_path.read_text())
if a.get('status')!='PASS' or b.get('status')!='PASS':raise RuntimeError('Wave0 tier result is not PASS')
if int(a.get('tree_count',-1))!=4 or int(a.get('final_simulation_count_per_tree',-1))!=4:raise RuntimeError('Tier A final ledger differs')
if int(b.get('tree_count',-1))!=4 or int(b.get('final_simulation_count_per_tree',-1))!=2:raise RuntimeError('Tier B final ledger differs')
rows=[];root_ids=set()
for tier,required,source in [('TIER_A_VERIFIED_PRIMARY',4,a),('TIER_B_UNVERIFIED_QUERYABLE',2,b)]:
 for row in source['snapshots']:
  root_id=str(row['root_id']);path=Path(row['snapshot_path']);snap=json.loads(path.read_text());fp=snap.pop('snapshot_fingerprint')
  if fp!=str(row['snapshot_fingerprint']) or digest(snap)!=fp:raise RuntimeError('final snapshot fingerprint differs')
  root_node=next(x for x in snap['nodes'] if x['parent_node_id'] is None);visits=int(root_node['visits']);backups=int(snap['counters']['total_leaf_backup_count'])
  if visits!=required or backups!=required:raise RuntimeError('final snapshot visit/backup ledger differs')
  if root_id in root_ids:raise RuntimeError('Wave0 root duplicated')
  root_ids.add(root_id)
  rows.append({'tier':tier,'root_id':root_id,'context_id':str(snap['context_id']),'snapshot_fingerprint':fp,'snapshot_path':str(path),'root_visit_count':visits,'total_backup_count':backups,'node_count':int(snap['node_count']),'child_count':len(root_node['child_action_keys']),'packing_request_count':int(snap['counters']['on_demand_request_count']),'packing_feasible_count':int(snap['counters']['on_demand_feasible_count']),'packing_rejection_count':int(snap['counters']['on_demand_rejection_count'])})
total=sum(x['root_visit_count'] for x in rows)
if len(rows)!=8 or len(root_ids)!=8 or total!=24:raise RuntimeError('Wave0 total ledger differs')
core={'contract':'stage121r2v-r5c-generation4-wave0-snapshot-receipt-v1','status':'PASS','target_id':'pdl1_generic_v1','generation':4,'run_id':'121R2V','wave_index':0,'search_workplan_sha256':'650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae','tree_count':8,'tier_a_tree_count':4,'tier_b_tree_count':4,'tier_a_simulation_count':16,'tier_b_simulation_count':8,'total_simulation_count':24,'snapshot_count':8,'root_tree_binding_unique':True,'visit_backup_ledger_exact':True,'tier_b_childless_tree_count':sum(x['tier'].startswith('TIER_B') and x['child_count']==0 for x in rows),'terminal_evaluation_executed':False,'native_backup_executed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'snapshots':rows,'next_stage':'121R2W_BUILD_WAVE0_TERMINAL_CANDIDATE_PORTFOLIO'}
receipt={**core,'receipt_fingerprint':digest(core)};dest=store/(receipt['receipt_fingerprint']+'.json');write(dest,receipt);write(result_path,{**receipt,'receipt_path':str(dest)})
PY

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
from pathlib import Path
r=json.loads(Path(sys.argv[1]).read_text());Path(sys.argv[2]).write_text('STAGE_121R2V_R5C_STATUS=PASS\nWAVE0_SNAPSHOT_RECEIPT_COMPLETE=true\nTREE_COUNT=8\nTIER_A_TREE_COUNT=4\nTIER_B_TREE_COUNT=4\nTIER_A_SIMULATION_COUNT=16\nTIER_B_SIMULATION_COUNT=8\nWAVE0_TOTAL_SIMULATION_COUNT=24\nSNAPSHOT_COUNT=8\nROOT_TREE_BINDING_UNIQUE=true\nVISIT_BACKUP_LEDGER_EXACT=true\nTIER_B_CHILDLESS_TREE_COUNT='+str(r['tier_b_childless_tree_count'])+'\nTERMINAL_EVALUATION_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nRECEIPT='+r['receipt_path']+'\nNEXT_STAGE=121R2W_BUILD_WAVE0_TERMINAL_CANDIDATE_PORTFOLIO\n')
PY
cat "$SUMMARY";cat "$RESULT"
