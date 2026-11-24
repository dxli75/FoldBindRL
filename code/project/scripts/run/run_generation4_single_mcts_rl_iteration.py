#!/usr/bin/env python3
import argparse,hashlib,json,os,shutil,subprocess,sys,tempfile
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def atomic(p,d):
 p=Path(p);p.parent.mkdir(parents=True,exist_ok=True);fd,t=tempfile.mkstemp(dir=p.parent);os.close(fd);Path(t).write_text(json.dumps(d,sort_keys=True)+'\n');os.replace(t,p)
def run(x,env):subprocess.run(x,check=True,env=env)
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--iteration-id',required=True);q.add_argument('--source-production-authority',type=Path,required=True);q.add_argument('--root-count',type=int,default=32);q.add_argument('--native-feature',type=Path,required=True);q.add_argument('--historical-training-view',type=Path,required=True);q.add_argument('--lineage-authority',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,default=3);q.add_argument('--max-epochs',type=int,default=20);q.add_argument('--patience',type=int,default=4);a=q.parse_args();p=a.project.resolve();py=sys.executable;env={**os.environ,'PYTHONPATH':str(p/'src')}
 init=Path('/tmp/a_x')/(a.iteration_id+'.initialize.json');run([py,str(p/'scripts/run/initialize_generation4_single_mcts_rl_iteration.py'),'--project',str(p),'--iteration-id',a.iteration_id,'--result',str(init)],env);state_path=Path(load(init)['state']);state=load(state_path);root=state_path.parent
 auth_result=root/'00_collection_authority.json'
 if not auth_result.is_file():run([py,str(p/'scripts/run/build_generation4_single_iteration_collection_authority.py'),'--project',str(p),'--iteration-state',str(state_path),'--source-production-authority',str(a.source_production_authority),'--root-count',str(a.root_count),'--result',str(auth_result)],env)
 auth=load(auth_result)
 collection=root/'collection0000';complete=collection/'full_transaction.complete.json'
 search_ledger_result=root/'00_search_ledger.json'
 if not search_ledger_result.is_file():
  authority_doc=load(auth['collection_authority']);coverage_doc=load(auth['bootstrap_coverage']);tasks=authority_doc['tasks']
  ledger={**coverage_doc,'completed_cycle_wave_index':-1,'fresh_tree_ids':sorted(str(x['tree_id']) for x in tasks),'restored_tree_ids':[],'search_ledger_role':'PRE_WAVE_FRESH_TREE_AUTHORITY'}
  payload=(json.dumps(ledger,sort_keys=True,separators=(',',':'))+'\n').encode();digest=hashlib.sha256(payload).hexdigest();ledger_root=p/'cache/generation4_checkpoint_scoped_cycle_search_ledgers';ledger_root.mkdir(parents=True,exist_ok=True);ledger_path=ledger_root/(digest+'.json')
  if ledger_path.exists() and ledger_path.read_bytes()!=payload:raise RuntimeError('search ledger content collision')
  if not ledger_path.exists():ledger_path.write_bytes(payload)
  atomic(search_ledger_result,{'status':'PASS','search_ledger':str(ledger_path),'search_ledger_sha256':digest})
 search_ledger=load(search_ledger_result)['search_ledger']
 if not complete.is_file():run([py,str(p/'scripts/run/run_generation4_checkpoint_scoped_cycle_full_wave.py'),'--project',str(p),'--run-root',str(collection),'--cycle-id',a.iteration_id,'--cycle-wave-index','0','--authority',auth['collection_authority'],'--prior-coverage',auth['bootstrap_coverage'],'--search-ledger',str(search_ledger),'--checkpoint',state['parent_checkpoint'],'--native-feature',str(a.native_feature),'--historical-training-view',str(a.historical_training_view),'--lineage-authority',str(a.lineage_authority),'--physical-gpu-id',str(a.physical_gpu_id)],env)
 done=load(complete);source=Path(done['training_authority']);replay=Path(state['replay_namespace']);replay.mkdir(parents=True,exist_ok=True);target=replay/source.name
 if target.exists() and target.read_bytes()!=source.read_bytes():raise RuntimeError('Reward V3 replay collision')
 if not target.exists():shutil.copy2(source,target)
 state=load(state_path);state.update({'status':'REPLAY_COMMITTED','mcts_collection_completed':True,'reward_completed':True,'replay_committed':True,'collection_result':str(complete),'collection_authority':auth['collection_authority'],'training_authority':str(target)});atomic(state_path,state)
 run([py,str(p/'scripts/run/run_generation4_single_iteration_training_transaction.py'),'--project',str(p),'--iteration-state',str(state_path),'--training-authority',str(target),'--collection-authority',auth['collection_authority'],'--physical-gpu-id',str(a.physical_gpu_id),'--max-epochs',str(a.max_epochs),'--patience',str(a.patience)],env)
 print(state_path.read_text(),end='')
if __name__=='__main__':main()
