#!/usr/bin/env python3
import argparse,json,os,subprocess,time
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def write(p,d):Path(p).write_text(json.dumps(d,sort_keys=True)+'\n')
def free(gpu):
 x=subprocess.check_output(['nvidia-smi','--query-gpu=memory.free','--format=csv,noheader,nounits','-i',str(gpu)],text=True).strip().splitlines()[0];return int(x)
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--python',type=Path,required=True);q.add_argument('--iteration-count',type=int,required=True);q.add_argument('--completed-iteration-count',type=int,default=0);q.add_argument('--physical-gpu-id',type=int,required=True);q.add_argument('--minimum-free-mib',type=int,default=11000);q.add_argument('--progress',type=Path,required=True);a=q.parse_args();p=a.project.resolve()
 if not 1<=a.iteration_count<=100:raise RuntimeError('iteration count outside 1..100')
 states=sorted(p.glob('runs/generation4_reward_v4_no_anchor_joint_policy_value_v1_transactions/generation*/*/transaction.state.json'))
 resumable_phases=('INITIALIZED','COLLECTING','COLLECTION_COMPLETE','REWARD_V4_COMMITTED','SEMANTIC_REPLAY_V4_COMMITTED','TENSORS_V4_COMMITTED','TRAINING_COMPLETE','VALIDATION_COMPLETE')
 initial=[x for x in states if load(x).get('phase') in resumable_phases]
 queue_candidates=[Path(load(x)['queue']) for x in states if load(x).get('queue')]
 if not queue_candidates:raise RuntimeError('initial V4 queue unresolved from resumable transaction states')
 queue=queue_candidates[0].resolve()
 if not queue.is_file():raise RuntimeError('resolved initial V4 queue does not exist: '+str(queue))
 if not 0<=a.completed_iteration_count<a.iteration_count:raise RuntimeError('completed iteration count outside valid range')
 completed=[{'ordinal':i,'status':'COMPLETED_BEFORE_RESUME'} for i in range(1,a.completed_iteration_count+1)]
 for ordinal in range(a.completed_iteration_count+1,a.iteration_count+1):
  while free(a.physical_gpu_id)<a.minimum_free_mib:write(a.progress,{'status':'WAITING_FOR_GPU','ordinal':ordinal,'gpu':a.physical_gpu_id,'gpu_free_mib':free(a.physical_gpu_id),'minimum_free_mib':a.minimum_free_mib,'completed_iterations':completed});time.sleep(30)
  pointer=load(p/'releases/model_registry/pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v1/CURRENT.json');generation=int(pointer['generation']);candidates=[x for x in initial if load(x).get('parent_generation')==generation]
  if candidates:sp=candidates[0];initial.remove(sp)
  else:
   ir=Path('/tmp/a_x')/('121R3G_B_B_R73_R89_R58_JOINT_initialize_%02d.json'%ordinal);subprocess.run([a.python,p/'scripts/run/initialize_generation4_reward_v4_no_anchor_joint_policy_value_v1_transaction.py','--project',p,'--queue',queue,'--iteration-ordinal',str(ordinal),'--result',ir],env={**os.environ,'PYTHONPATH':str(p/'src')},check=True);sp=Path(load(ir)['state'])
  result=sp.parent/'full_transaction.complete.json';write(a.progress,{'status':'RUNNING','ordinal':ordinal,'generation':generation,'state':str(sp),'completed_iterations':completed})
  subprocess.run([a.python,p/'scripts/run/run_generation4_reward_v4_no_anchor_joint_policy_value_v1_full_transaction.py','--project',p,'--python',a.python,'--state',sp,'--physical-gpu-id',str(a.physical_gpu_id),'--result',result],env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id)},check=True)
  d=load(result);completed.append({'ordinal':ordinal,'iteration_id':d['iteration_id'],'parent_generation':generation,'promotion_executed':d['promotion_executed']})
  if not d['next_iteration_eligible']:
   write(a.progress,{'status':'STOPPED_NOT_PROMOTED','completed_iterations':completed,'failed_closed':True});return
 write(a.progress,{'status':'PASS','completed_iterations':completed,'iteration_count':a.iteration_count})
if __name__=='__main__':main()
