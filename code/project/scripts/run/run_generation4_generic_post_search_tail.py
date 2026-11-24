from __future__ import annotations
import argparse,json,subprocess,time
from pathlib import Path
from foldbindrl.runtime.resumable_full_wave_executor import run

def free_mib(gpu:int)->int:
 p=subprocess.run(['nvidia-smi','-i',str(gpu),'--query-gpu=memory.free','--format=csv,noheader,nounits'],capture_output=True,text=True)
 if p.returncode:raise RuntimeError('nvidia-smi capacity query failed')
 return int(p.stdout.splitlines()[0].strip())
def main():
 p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);p.add_argument('--run-root',type=Path,required=True);p.add_argument('--resolved-plan',type=Path,required=True);p.add_argument('--result',type=Path,required=True);p.add_argument('--wave-index',type=int,required=True);p.add_argument('--gpu',type=int,default=3);p.add_argument('--minimum-free-mib',type=int,default=40000);a=p.parse_args();wait=a.run_root/'tail.capacity_wait.json';deadline=time.time()+86400
 while free_mib(a.gpu)<a.minimum_free_mib:
  wait.write_text(json.dumps({'status':'WAITING_GPU_CAPACITY','wave_index':a.wave_index,'physical_gpu_id':a.gpu,'free_mib':free_mib(a.gpu),'minimum_free_mib':a.minimum_free_mib},sort_keys=True)+'\n')
  if time.time()>deadline:raise RuntimeError('GPU capacity timeout')
  time.sleep(30)
 while not a.resolved_plan.is_file():
  wait.write_text(json.dumps({'status':'WAITING_RESOLVED_STAGE_PLAN','wave_index':a.wave_index,'physical_gpu_id':a.gpu,'free_mib':free_mib(a.gpu)},sort_keys=True)+'\n')
  if time.time()>deadline:raise RuntimeError('resolved stage plan timeout')
  time.sleep(10)
 plan=json.loads(a.resolved_plan.read_text())
 if plan.get('status')!='PASS' or int(plan.get('wave_index',-1))!=a.wave_index or not plan.get('stages'):raise RuntimeError('resolved downstream plan differs')
 final=run(wave_index=a.wave_index,stages=plan['stages'],state_path=a.run_root/'resolved_tail.state.json',environment={'CUDA_VISIBLE_DEVICES':str(a.gpu),'PYTHONPATH':str(a.project/'src')})
 a.result.write_text(json.dumps({'status':'PASS','wave_index':a.wave_index,'resolved_tail_state':final},sort_keys=True)+'\n')
if __name__=='__main__':main()
