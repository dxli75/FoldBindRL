from __future__ import annotations
import argparse,json,subprocess,time
from pathlib import Path
from foldbindrl.runtime.resumable_full_wave_executor import run

def free_mib(gpu:int)->int:
 p=subprocess.run(["nvidia-smi","-i",str(gpu),"--query-gpu=memory.free","--format=csv,noheader,nounits"],capture_output=True,text=True)
 if p.returncode:raise RuntimeError("nvidia-smi capacity query failed")
 return int(p.stdout.splitlines()[0].strip())
def main():
 p=argparse.ArgumentParser();p.add_argument("--project",required=True,type=Path);p.add_argument("--run-root",required=True,type=Path);p.add_argument("--resolved-plan",required=True,type=Path);p.add_argument("--result",required=True,type=Path);p.add_argument("--gpu",type=int,default=3);p.add_argument("--minimum-free-mib",type=int,default=40000);a=p.parse_args()
 wait_state=a.run_root/"tail.capacity_wait.json";deadline=time.time()+86400
 while free_mib(a.gpu)<a.minimum_free_mib:
  wait_state.write_text(json.dumps({"status":"WAITING_GPU_CAPACITY","physical_gpu_id":a.gpu,"free_mib":free_mib(a.gpu),"minimum_free_mib":a.minimum_free_mib},sort_keys=True)+"\n")
  if time.time()>deadline:raise RuntimeError("GPU capacity did not become available within 24 hours")
  time.sleep(30)
 while not a.resolved_plan.is_file():
  wait_state.write_text(json.dumps({"status":"WAITING_RESOLVED_STAGE_PLAN","physical_gpu_id":a.gpu,"free_mib":free_mib(a.gpu)},sort_keys=True)+"\n")
  if time.time()>deadline:raise RuntimeError("resolved downstream plan was not installed within 24 hours")
  time.sleep(10)
 plan=json.loads(a.resolved_plan.read_text())
 if plan.get("status")!="PASS" or int(plan.get("wave_index",-1))!=1 or not plan.get("stages"):raise RuntimeError("resolved Wave1 downstream plan differs")
 final=run(wave_index=1,stages=plan["stages"],state_path=a.run_root/"resolved_tail.state.json",environment={"CUDA_VISIBLE_DEVICES":str(a.gpu),"PYTHONPATH":str(a.project/"src")})
 a.result.write_text(json.dumps({"status":"PASS","wave_index":1,"resolved_tail_state":final},sort_keys=True)+"\n")
if __name__=="__main__":main()
