#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,os,subprocess,sys,tempfile
from pathlib import Path
from foldbindrl.runtime.generation4_single_mcts_rl_training_transaction import qualify
def load(p):return json.loads(Path(p).read_text())
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def run(argv,env=None):subprocess.run(argv,check=True,env=env)
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--iteration-state',type=Path,required=True);q.add_argument('--training-authority',type=Path,required=True);q.add_argument('--collection-authority',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,default=3);q.add_argument('--max-epochs',type=int,default=20);q.add_argument('--patience',type=int,default=4);a=q.parse_args()
 p=a.project.resolve();py=sys.executable;state=load(a.iteration_state);iid=state['iteration_id'];parent=Path(state['parent_checkpoint']);root=a.iteration_state.parent/'training';root.mkdir(parents=True,exist_ok=True)
 dataset_result=root/'01_reward_v3_dataset.json'
 if not dataset_result.is_file():run([py,str(p/'scripts/data/build_generation4_single_iteration_dynamic_state_dataset.py'),'--project',str(p),'--result',str(dataset_result),'--cycle-id',iid,'--training-authority',str(a.training_authority)])
 dataset=load(dataset_result);tensor_result=root/'02_reward_v3_tensors.json'
 if not tensor_result.is_file():run([py,str(p/'scripts/data/materialize_generation4_single_iteration_dynamic_root_tensors.py'),'--project',str(p),'--result',str(tensor_result),'--cycle-id',iid,'--dataset',dataset['dataset'],'--cycle-authority',str(a.collection_authority)])
 qualification=qualify(iteration_state=a.iteration_state,training_authority=a.training_authority,tensor_result=tensor_result);qualification_path=root/'03_training_qualification.json';atomic(qualification_path,qualification)
 preflight={'contract':'generation4-single-iteration-weighted-training-preflight-v1','status':'PASS','cycle_id':iid,'parent_checkpoint':str(parent),'parent_checkpoint_sha256':state['parent_checkpoint_sha256'],'training_record_count':qualification['training_record_count'],'tensor_authority_sha256':qualification['tensor_authority_sha256'],'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','legacy_replay_used':False,'training_executed':False};preflight_path=root/'04_training_preflight.json';atomic(preflight_path,preflight)
 env={**os.environ,'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id),'PYTHONPATH':str(p/'src')};formal=root/'05_formal_training.json'
 if not formal.is_file():run([py,str(p/'scripts/run/run_cycle_formal_training.py'),'--project',str(p),'--cycle-id',iid,'--qualification',str(qualification_path),'--preflight',str(preflight_path),'--tensor-result',str(tensor_result),'--result',str(formal),'--gpu','0','--max-epochs',str(a.max_epochs),'--patience',str(a.patience)],env)
 validation=root/'06_independent_validation.json'
 if not validation.is_file():run([py,str(p/'scripts/run/run_cycle_independent_validation.py'),'--project',str(p),'--cycle-id',iid,'--formal-result',str(formal),'--preflight',str(preflight_path),'--tensor-result',str(tensor_result),'--result',str(validation)],env)
 state=load(a.iteration_state);state.update({'training_completed':True,'validation_completed':True,'candidate_checkpoint_sha256':load(formal)['candidate_checkpoint_sha256'],'training_result':str(formal),'validation_result':str(validation),'status':'VALIDATION_PASS'});atomic(a.iteration_state,state)
 promotion=root/'07_atomic_promotion.json'
 if not promotion.is_file():run([py,str(p/'scripts/run/run_generation4_single_iteration_atomic_promotion.py'),'--project',str(p),'--result',str(promotion),'--iteration-id',iid,'--iteration-state',str(a.iteration_state),'--validation-result',str(validation),'--formal-training-result',str(formal),'--training-authority',str(a.training_authority)],env)
 promoted=load(promotion);state=load(a.iteration_state);state.update({'status':'PASS','promotion_completed':True,'promotion_result':str(promotion),'next_iteration_checkpoint_sha256':promoted['promoted_checkpoint_sha256']});atomic(a.iteration_state,state);print(json.dumps(state,sort_keys=True))
if __name__=='__main__':main()
