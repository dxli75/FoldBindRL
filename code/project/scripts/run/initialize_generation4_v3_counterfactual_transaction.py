#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile,time
from pathlib import Path
TARGET='pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_counterfactual_v1';REWARD='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE';WINDOW=32;MAX_ITERATIONS=20
def load(path):return json.loads(Path(path).read_text())
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def digest(doc):return hashlib.sha256(json.dumps(doc,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--queue',type=Path,required=True);ap.add_argument('--iteration-ordinal',type=int,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve()
 if not 1<=a.iteration_ordinal<=MAX_ITERATIONS:raise RuntimeError('formal V3 iteration ordinal outside 1..20')
 queue=load(a.queue);root_count=int(queue.get('root_count',0));window_count=root_count//WINDOW
 if queue.get('contract')!='generation4-reward-v4-no-anchor-exhaustion-safe-train-root-queue-v1' or window_count<10:raise RuntimeError('V3 queue lacks at least ten 32-root windows')
 window_index=(a.iteration_ordinal-1)%window_count;window_cycle=(a.iteration_ordinal-1)//window_count;cursor=window_index*WINDOW
 pointer_path=p/'releases/model_registry'/TARGET/'CURRENT.json';pointer=load(pointer_path);checkpoint=Path(pointer['checkpoint_path'])
 if pointer.get('target_id')!=TARGET or pointer.get('reward_version',REWARD)!=REWARD or pointer.get('status') not in ('FROZEN_BASELINE','ACTIVE') or not checkpoint.is_file() or sha(checkpoint)!=pointer['checkpoint_sha256']:raise RuntimeError('V3 isolated parent pointer differs')
 identity={'contract':'generation4-v3-counterfactual-transaction-id-v1','queue_sha256':sha(a.queue),'queue_cursor':cursor,'queue_window_index':window_index,'queue_window_cycle':window_cycle,'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'parent_generation':int(pointer['generation']),'iteration_ordinal':a.iteration_ordinal,'simulations_per_root':48,'c_puct':2.5};iid=digest(identity);root=p/'runs/generation4_v3_counterfactual_transactions'/f"generation{int(pointer['generation']):04d}"/iid;state_path=root/'transaction.state.json'
 state={'contract':'generation4-v3-counterfactual-transaction-state-v1','phase':'INITIALIZED','iteration_id':iid,'iteration_ordinal':a.iteration_ordinal,'registry_branch':TARGET,'parent_generation':int(pointer['generation']),'parent_checkpoint':str(checkpoint),'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'reward_version':REWARD,'queue':str(a.queue.resolve()),'queue_sha256':sha(a.queue),'queue_root_count':root_count,'queue_cursor':cursor,'queue_window_index':window_index,'queue_window_count':window_count,'queue_window_cycle':window_cycle,'roots_reused_from_earlier_iteration':window_cycle>0,'successful_root_target':WINDOW,'simulations_per_root':48,'c_puct':2.5,'fresh_tree_each_iteration':True,'delayed_reward_credit_required':True,'single_policy_target_required':True,'q_action_head':'EXCLUDED','locked_test_opened':False,'search_started':False,'training_started':False,'promotion_started':False,'created_unix':int(time.time())}
 if state_path.exists():
  existing=load(state_path)
  for key in ('iteration_id','parent_generation','parent_checkpoint_sha256','queue_sha256','queue_cursor','queue_window_cycle'):
   if existing.get(key)!=state.get(key):raise RuntimeError('V3 transaction initialization collision')
  state=existing
 else:atomic(state_path,state)
 out={'contract':'generation4-v3-delayed-credit-transaction-initialization-v2','status':'PASS','iteration_id':iid,'iteration_ordinal':a.iteration_ordinal,'parent_generation':int(pointer['generation']),'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'queue_window_index':window_index,'queue_window_cycle':window_cycle,'roots_reused_from_earlier_iteration':window_cycle>0,'state':str(state_path),'state_sha256':sha(state_path),'fresh_tree_required':True,'delayed_credit_required':True,'search_executed':False,'training_executed':False,'promotion_executed':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
