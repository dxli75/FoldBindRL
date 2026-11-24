#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
SOURCE="$OUT/121R2V_R3_wave0_tier_b_snapshot_canary.json"
STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots"
RECEIPT_STORE="$PROJECT/cache/generation4_mixed_tier_snapshot_receipts"
RESULT="$OUT/121R2V_R5A_wave0_tier_b_rebound_receipts.json"
SUMMARY="$OUT/121R2V_R5A_SUMMARY.txt"
SCHEDULE_SHA="650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae"
cd "$PROJECT"
mkdir -p "$STORE" "$RECEIPT_STORE"

"$PYTHON" - "$SOURCE" "$STORE" "$RECEIPT_STORE" "$RESULT" "$SCHEDULE_SHA" <<'PY'
import hashlib,json,os,sys,tempfile
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical
source_path,store,receipt_store,result_path=map(Path,sys.argv[1:5]);schedule_sha=sys.argv[5]
def digest(v):return hashlib.sha256(canonical(v)).hexdigest()
def write(path,value):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(prefix='.'+path.name+'.',dir=str(path.parent))
 try:
  with os.fdopen(fd,'w',encoding='utf-8') as h:json.dump(value,h,sort_keys=True,separators=(',',':'));h.write('\n');h.flush();os.fsync(h.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
source=json.loads(source_path.read_text())
if source.get('status')!='PASS' or int(source.get('snapshot_count',-1))!=4:raise RuntimeError('R3 Tier B result differs')
paths=source.get('snapshot_paths');fps=source.get('snapshot_fingerprints')
if not isinstance(paths,list) or len(paths)!=4 or not isinstance(fps,list) or len(fps)!=4:raise RuntimeError('R3 snapshot path inventory differs')
rows=[]
for path_value,expected_fp in zip(paths,fps,strict=True):
 old=json.loads(Path(path_value).read_text());old_fp=old.pop('snapshot_fingerprint')
 if old_fp!=expected_fp or digest(old)!=old_fp:raise RuntimeError('Tier B source snapshot fingerprint differs')
 if int(old['counters']['total_leaf_backup_count'])!=1 or int(next(x for x in old['nodes'] if x['parent_node_id'] is None)['visits'])!=1:raise RuntimeError('Tier B source simulation ledger differs')
 source_run=str(old['run_id']);source_workplan=str(old['search_workplan_sha256']);old['run_id']='121R2V';old['search_workplan_sha256']=schedule_sha;new_fp=digest(old);new={**old,'snapshot_fingerprint':new_fp};dest=store/(new_fp+'.json');write(dest,new)
 rows.append({'root_id':str(new['root_id']),'context_id':str(new['context_id']),'source_snapshot_fingerprint':old_fp,'rebound_snapshot_fingerprint':new_fp,'rebound_snapshot_path':str(dest),'source_run_id':source_run,'source_search_workplan_sha256':source_workplan,'completed_simulation_count':1,'required_simulation_count':2,'remaining_simulation_count':1,'tree_state_changed':False})
core={'contract':'stage121r2v-r5a-wave0-tier-b-snapshot-rebinding-v1','status':'PASS','run_id':'121R2V','wave_index':0,'search_workplan_sha256':schedule_sha,'tier_b_tree_count':4,'rebound_snapshot_count':4,'completed_simulation_count_per_tree':1,'required_simulation_count_per_tree':2,'remaining_simulation_count_per_tree':1,'wave0_completed_simulation_count_before':20,'wave0_required_simulation_count':24,'wave0_remaining_simulation_count':4,'root_tree_identity_preserved':True,'node_edge_visit_value_state_preserved':True,'gpu_execution_started':False,'terminal_evaluation_executed':False,'native_backup_executed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'snapshots':rows,'next_stage':'121R2V_R5B_RESTORE_AND_EXECUTE_ONE_TIER_B_SIMULATION_PER_TREE'}
receipt={**core,'receipt_fingerprint':digest(core)};receipt_path=receipt_store/(receipt['receipt_fingerprint']+'.json');write(receipt_path,receipt);write(result_path,{**receipt,'receipt_path':str(receipt_path)})
PY

cat >"$SUMMARY" <<EOF
STAGE_121R2V_R5A_STATUS=PASS
WAVE0_TIER_B_SNAPSHOT_IDENTITY_REBOUND=true
TIER_B_TREE_COUNT=4
COMPLETED_SIMULATIONS_PER_TREE=1
REQUIRED_SIMULATIONS_PER_TREE=2
REMAINING_SIMULATIONS_PER_TREE=1
WAVE0_COMPLETED_SIMULATION_COUNT=20
WAVE0_REQUIRED_SIMULATION_COUNT=24
WAVE0_REMAINING_SIMULATION_COUNT=4
ROOT_TREE_STATE_PRESERVED=true
GPU_EXECUTION_STARTED=false
TERMINAL_EVALUATION_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
REPLAY_BUILT=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
RESULT=$RESULT
NEXT_STAGE=121R2V_R5B_RESTORE_AND_EXECUTE_ONE_TIER_B_SIMULATION_PER_TREE
EOF
cat "$SUMMARY"
cat "$RESULT"
