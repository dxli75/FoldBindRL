#!/usr/bin/env python3
import argparse,json,subprocess,time,traceback
from pathlib import Path
def gpu(g):
 free=int(subprocess.check_output(['nvidia-smi','-i',str(g),'--query-gpu=memory.free','--format=csv,noheader,nounits'],text=True).strip());procs=subprocess.run(['nvidia-smi','-i',str(g),'--query-compute-apps=pid','--format=csv,noheader,nounits'],capture_output=True,text=True).stdout.strip().splitlines();return free,[x for x in procs if x.strip()]
def write(p,x):Path(p).write_text(json.dumps(x,sort_keys=True)+'\n')
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',required=True);q.add_argument('--python',required=True);q.add_argument('--runner',required=True);q.add_argument('--gpu',type=int,required=True);q.add_argument('--minimum-free-mib',type=int,required=True);q.add_argument('--progress',required=True);q.add_argument('--allow-concurrent',action='store_true');a=q.parse_args();p=Path(a.project);items=[]
 for g in (0,1,3,5):
  z=p/'runs/generation4_matched_budget_evaluations'/f'generation{g:04d}'/'R57_authority.json'
  if not z.is_file():raise RuntimeError(f'generation {g} authority result missing')
  items.append((g,z))
 state={'contract':'r73-r58-four-generation-matched-progress-v1','status':'WAITING_FOR_GPU','gpu':a.gpu,'minimum_free_mib':a.minimum_free_mib,'completed_generations':[],'active_generation':None,'failure':None};write(a.progress,state)
 try:
  for g,z in items:
   complete=z.parent/'matched_evaluation.complete.json'
   if complete.is_file() and json.loads(complete.read_text()).get('status')=='PASS':state['completed_generations'].append(g);continue
   while True:
    free,procs=gpu(a.gpu);state.update(status='WAITING_FOR_GPU',active_generation=g,gpu_free_mib=free,gpu_processes=procs);write(a.progress,state)
    if free>=a.minimum_free_mib and (a.allow_concurrent or not procs):break
    time.sleep(60)
   state['status']='RUNNING';write(a.progress,state);subprocess.run([a.python,a.runner,'--project',str(p),'--authority-result',str(z),'--gpu',str(a.gpu)],check=True)
   state['completed_generations'].append(g);write(a.progress,state)
  state.update(status='COMPLETE',active_generation=None);write(a.progress,state)
 except Exception as e:
  state.update(status='FAILED',failure={'type':type(e).__name__,'message':str(e),'traceback':traceback.format_exc()});write(a.progress,state);raise
if __name__=='__main__':main()
