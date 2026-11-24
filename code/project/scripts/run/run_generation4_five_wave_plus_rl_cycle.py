#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,os,subprocess,sys,tempfile
from pathlib import Path

def load(path):return json.loads(Path(path).read_text())
def atomic(path,doc):
    path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def gpu_preflight(gpu):
    minimum=int(os.environ.get('MIN_FREE_MIB','11000'));q=subprocess.run(['nvidia-smi','-i',str(gpu),'--query-gpu=memory.free','--format=csv,noheader,nounits'],capture_output=True,text=True,check=True);free=int(q.stdout.strip())
    apps=subprocess.run(['nvidia-smi','-i',str(gpu),'--query-compute-apps=pid,process_name,used_memory','--format=csv,noheader,nounits'],capture_output=True,text=True,check=True)
    if free<minimum:raise RuntimeError(f'RL_PRECOMPUTE_GUARD: GPU{gpu} free memory {free} MiB below {minimum} MiB')
    return {'physical_gpu_id':gpu,'free_mib':free,'minimum_free_mib':minimum,'concurrent_compute_processes_allowed':True,'compute_processes':[x for x in apps.stdout.splitlines() if x.strip()]}
def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--launch-config',type=Path,required=True);a=q.parse_args();p=a.project.resolve();c=load(a.launch_config);py=sys.executable
    if c.get('status')!='PASS' or not c.get('launch_eligible'):raise RuntimeError('Cycle launch config is not eligible')
    state=Path(c['cycle_state']);root=state.parent;root.mkdir(parents=True,exist_ok=True)
    subprocess.run([py,str(p/'scripts/run/run_generation4_checkpoint_scoped_five_wave_cycle.py'),'--project',str(p),'--cycle-id',c['cycle_id'],'--wave0-authority',c['wave0_authority'],'--bootstrap-coverage',c['bootstrap_coverage'],'--checkpoint',c['checkpoint'],'--native-feature',c['native_feature'],'--historical-training-view',c['historical_training_view'],'--lineage-authority',c['lineage_authority'],'--state',str(state),'--physical-gpu-id',str(c['physical_gpu_id'])],check=True)
    collected=load(state)
    if sorted(collected.get('completed_cycle_waves',[]))!=[0,1,2,3,4] or collected.get('status')!='DATA_COLLECTION_PASS' or collected.get('training_completed') or collected.get('promotion_completed'):raise RuntimeError('RL_PRECOMPUTE_GUARD: five-Wave collection state differs')
    qualification=Path(collected.get('training_qualification',''))
    if not qualification.is_file() or load(qualification).get('status')!='PASS':raise RuntimeError('RL_PRECOMPUTE_GUARD: training qualification missing')
    atomic(root/'00_rl_precompute_guard.json',{'contract':'generation4-wave4-to-rl-precompute-guard-v1','status':'PASS','cycle_id':c['cycle_id'],'completed_cycle_waves':[0,1,2,3,4],'training_qualification':str(qualification),'gpu':gpu_preflight(int(c['physical_gpu_id'])),'concurrent_gpu_processes_allowed':True})
    subprocess.run([py,str(p/'scripts/run/run_checkpoint_scoped_cycle_training_transaction.py'),'--project',str(p),'--cycle-id',c['cycle_id'],'--cycle-state',str(state),'--checkpoint',c['checkpoint'],'--physical-gpu-id',str(c['physical_gpu_id']),'--max-epochs',str(c['maximum_training_epochs']),'--patience',str(c['early_stopping_patience'])],check=True)
    final=load(state)
    if final.get('status')!='PASS' or not final.get('training_completed') or not final.get('promotion_completed'):raise RuntimeError('five-Wave plus RL Cycle did not complete')
    result={**final,'contract':'generation4-five-wave-plus-rl-integrated-cycle-completion-v1','full_cycle_complete':True,'next_stage':'BUILD_NEXT_CHECKPOINT_SCOPED_CYCLE'};out=root/'full_cycle.complete.json';out.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
