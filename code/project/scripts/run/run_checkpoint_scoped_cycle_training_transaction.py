#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,os,subprocess,sys,tempfile
from pathlib import Path
from foldbindrl.runtime.generation4_checkpoint_scoped_cycle_training_transaction import qualify

def load(path):return json.loads(Path(path).read_text())
def atomic(path,doc):
    path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def execute(argv,env=None):subprocess.run(argv,check=True,env=env)
def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--cycle-id',required=True);q.add_argument('--cycle-state',type=Path,required=True);q.add_argument('--checkpoint',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,default=3);q.add_argument('--max-epochs',type=int,default=20);q.add_argument('--patience',type=int,default=4);a=q.parse_args()
    p=a.project.resolve();py=sys.executable;state=load(a.cycle_state);checkpoint_sha=a.checkpoint.stem
    if state.get('contract')!='generation4-five-wave-plus-rl-cycle-state-v1' or state.get('cycle_id')!=a.cycle_id or state.get('checkpoint_sha256')!=checkpoint_sha or sorted(state.get('completed_cycle_waves',[]))!=[0,1,2,3,4]:raise RuntimeError('five-Wave Cycle state differs')
    if state.get('training_completed') or state.get('promotion_completed'):raise RuntimeError('Cycle training transaction already committed')
    wave4=load(state['wave_results']['4']);training_authority=Path(wave4['training_authority']);cycle_authority=Path(wave4['authority']);root=a.cycle_state.parent/'training';root.mkdir(parents=True,exist_ok=True)
    dataset_result=root/'01_dynamic_dataset.json'
    if not dataset_result.is_file():execute([py,str(p/'scripts/data/build_checkpoint_scoped_cycle_dynamic_state_dataset.py'),'--project',str(p),'--result',str(dataset_result),'--cycle-id',a.cycle_id,'--training-authority',str(training_authority)])
    dataset=load(dataset_result);tensor_result=root/'02_dynamic_tensors.json'
    if not tensor_result.is_file():execute([py,str(p/'scripts/data/materialize_checkpoint_scoped_cycle_dynamic_root_tensors.py'),'--project',str(p),'--result',str(tensor_result),'--cycle-id',a.cycle_id,'--dataset',dataset['dataset'],'--cycle-authority',str(cycle_authority)])
    qualification=qualify(cycle_id=a.cycle_id,checkpoint_sha256=checkpoint_sha,cycle_state_path=a.cycle_state,training_authority_path=training_authority,tensor_result_path=tensor_result);qualification_path=root/'03_training_qualification.json';atomic(qualification_path,qualification)
    preflight={'contract':'generation4-checkpoint-scoped-cycle-weighted-training-preflight-v1','status':'PASS','cycle_id':a.cycle_id,'parent_checkpoint':str(a.checkpoint),'parent_checkpoint_sha256':checkpoint_sha,'training_record_count':qualification['training_record_count'],'tensor_authority_sha256':qualification['tensor_authority_sha256'],'normalized_weighted_trainer_ready':True,'training_executed':False};preflight_path=root/'04_weighted_training_preflight.json';atomic(preflight_path,preflight)
    env={**os.environ,'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id),'PYTHONPATH':str(p/'src')};formal=root/'05_formal_training.json'
    if not formal.is_file():execute([py,str(p/'scripts/run/run_cycle_formal_training.py'),'--project',str(p),'--cycle-id',a.cycle_id,'--qualification',str(qualification_path),'--preflight',str(preflight_path),'--tensor-result',str(tensor_result),'--result',str(formal),'--gpu','0','--max-epochs',str(a.max_epochs),'--patience',str(a.patience)],env)
    validation=root/'06_independent_validation.json'
    if not validation.is_file():execute([py,str(p/'scripts/run/run_cycle_independent_validation.py'),'--project',str(p),'--cycle-id',a.cycle_id,'--formal-result',str(formal),'--preflight',str(preflight_path),'--tensor-result',str(tensor_result),'--result',str(validation)],env)
    promotion=root/'07_atomic_promotion.json'
    if not promotion.is_file():execute([py,str(p/'scripts/run/run_generation4_cycle_atomic_promotion.py'),'--project',str(p),'--result',str(promotion),'--cycle-id',a.cycle_id,'--cycle-state',str(a.cycle_state),'--validation-result',str(validation),'--formal-training-result',str(formal),'--training-authority',str(training_authority)],env)
    promoted=load(promotion)
    if promoted.get('status')!='PASS' or not promoted.get('promotion_executed') or promoted.get('cycle_id')!=a.cycle_id:raise RuntimeError('Cycle atomic promotion differs')
    state=load(a.cycle_state);state.update({'status':'PASS','training_completed':True,'promotion_completed':True,'training_result':str(formal),'validation_result':str(validation),'promotion_result':str(promotion),'candidate_checkpoint_sha256':load(formal)['candidate_checkpoint_sha256'],'promoted_checkpoint_sha256':promoted['promoted_checkpoint_sha256']});atomic(a.cycle_state,state);print(json.dumps(state,sort_keys=True))
if __name__=='__main__':main()
