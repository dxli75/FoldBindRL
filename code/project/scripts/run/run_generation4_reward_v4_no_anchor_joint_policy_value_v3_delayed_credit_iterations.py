#!/usr/bin/env python3
import argparse,json,os,subprocess,time
from pathlib import Path
TARGET='pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit';MAX_ITERATIONS=15
def load(path):return json.loads(Path(path).read_text())
def write(path,doc):Path(path).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n')
def free(gpu):return int(subprocess.check_output(['nvidia-smi','--query-gpu=memory.free','--format=csv,noheader,nounits','-i',str(gpu)],text=True).strip().splitlines()[0])
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--python',type=Path,required=True);ap.add_argument('--queue',type=Path,required=True);ap.add_argument('--iteration-count',type=int,default=MAX_ITERATIONS);ap.add_argument('--completed-iteration-count',type=int,default=0);ap.add_argument('--physical-gpu-id',type=int,required=True);ap.add_argument('--minimum-free-mib',type=int,default=11000);ap.add_argument('--progress',type=Path,required=True);a=ap.parse_args();p=a.project.resolve()
 if a.iteration_count!=MAX_ITERATIONS or not 0<=a.completed_iteration_count<MAX_ITERATIONS:raise RuntimeError('formal V3 supervisor requires iterations 1..15')
 initializer=p/'scripts/run/initialize_generation4_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_transaction.py';transaction=p/'scripts/run/run_generation4_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_full_transaction.py'
 if not initializer.is_file() or not transaction.is_file():raise RuntimeError('formal V3 transaction control plane not installed')
 pointer=p/'releases/model_registry'/TARGET/'CURRENT.json';completed=[{'ordinal':x,'status':'COMPLETED_BEFORE_RESUME'} for x in range(1,a.completed_iteration_count+1)]
 if not pointer.is_file():raise RuntimeError('formal V3 isolated pointer absent')
 for ordinal in range(a.completed_iteration_count+1,MAX_ITERATIONS+1):
  while free(a.physical_gpu_id)<a.minimum_free_mib:write(a.progress,{'status':'WAITING_FOR_GPU','ordinal':ordinal,'gpu':a.physical_gpu_id,'gpu_free_mib':free(a.physical_gpu_id),'completed_iterations':completed});time.sleep(30)
  generation=int(load(pointer)['generation'])
  if generation!=ordinal-1:raise RuntimeError(f'V3 lineage mismatch: ordinal={ordinal} generation={generation}')
  init_result=Path('/tmp/a_x')/f'121R3G_B_B_R73_R89_R195_V3_initialize_{ordinal:02d}.json';subprocess.run([str(a.python),str(initializer),'--project',str(p),'--queue',str(a.queue),'--iteration-ordinal',str(ordinal),'--result',str(init_result)],env={**os.environ,'PYTHONPATH':str(p/'src')},check=True);init=load(init_result);state=Path(init['state']);result=state.parent/'full_transaction.complete.json'
  write(a.progress,{'status':'RUNNING','ordinal':ordinal,'generation':generation,'state':str(state),'queue_window_index':init['queue_window_index'],'queue_window_cycle':init['queue_window_cycle'],'roots_reused_from_earlier_iteration':init['roots_reused_from_earlier_iteration'],'completed_iterations':completed});subprocess.run([str(a.python),str(transaction),'--project',str(p),'--python',str(a.python),'--state',str(state),'--physical-gpu-id',str(a.physical_gpu_id),'--result',str(result)],env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id)},check=True);doc=load(result)
  completed.append({'ordinal':ordinal,'iteration_id':doc['iteration_id'],'parent_generation':generation,'queue_window_index':init['queue_window_index'],'queue_window_cycle':init['queue_window_cycle'],'roots_reused_from_earlier_iteration':init['roots_reused_from_earlier_iteration'],'promotion_executed':doc.get('promotion_executed'),'status':doc.get('status')})
  if doc.get('status')!='PASS' or not doc.get('next_iteration_eligible'):write(a.progress,{'status':'STOPPED_NOT_PROMOTED','failed_closed':True,'ordinal':ordinal,'completed_iterations':completed});return
 write(a.progress,{'status':'PASS','iteration_count':MAX_ITERATIONS,'unique_window_policy':'FIRST_11_UNIQUE_THEN_EXPLICIT_CYCLIC_REUSE_FOR_363_ROOT_QUEUE','completed_iterations':completed})
if __name__=='__main__':main()
