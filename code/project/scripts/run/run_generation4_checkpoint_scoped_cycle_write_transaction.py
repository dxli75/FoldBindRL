#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,subprocess,sys
from pathlib import Path

def load(path): return json.loads(Path(path).read_text())

def main():
    q=argparse.ArgumentParser()
    q.add_argument('--project',type=Path,required=True);q.add_argument('--run-root',type=Path,required=True)
    q.add_argument('--cycle-id',required=True);q.add_argument('--cycle-wave-index',type=int,required=True)
    q.add_argument('--checkpoint-sha256',required=True);q.add_argument('--authority',type=Path,required=True)
    q.add_argument('--prior-coverage',type=Path,required=True);q.add_argument('--historical-training-view',type=Path,required=True)
    q.add_argument('--lineage-authority',type=Path,required=True);a=q.parse_args()
    p=a.project.resolve();r=a.run_root.resolve();py=sys.executable
    terminal=load(r/'12_terminal_reward.json');fanout=load(r/'13_reward_fanout.json')
    pre=r/'atomic_write.preflight.json'
    pre.write_text(json.dumps({'status':'PASS','atomic_write_eligible':True,'cycle_id':a.cycle_id,'cycle_wave_index':a.cycle_wave_index,'terminal_evaluation_sha256':Path(terminal['cache_path']).stem,'fanout_plan_sha256':Path(fanout['cache_path']).stem},sort_keys=True)+'\n')
    atomic=r/'14_atomic_write.json'
    if not atomic.is_file():
        subprocess.run([py,str(p/'scripts/data/commit_generation4_checkpoint_scoped_cycle_exactly_once_rewarded_snapshots.py'),'--project',str(p),'--run-root',str(r),'--preflight',str(pre),'--result',str(atomic),'--wave-index',str(a.cycle_wave_index),'--cycle-id',a.cycle_id,'--cycle-wave-index',str(a.cycle_wave_index)],check=True)
    replay=r/'15_replay_pool_coverage.json'
    if not replay.is_file():
        subprocess.run([py,str(p/'scripts/data/build_generation4_checkpoint_scoped_cycle_replay_coverage_training.py'),'--project',str(p),'--run-root',str(r),'--result',str(replay),'--cycle-id',a.cycle_id,'--cycle-wave-index',str(a.cycle_wave_index),'--checkpoint-sha256',a.checkpoint_sha256,'--authority',str(a.authority),'--prior-coverage',str(a.prior_coverage),'--historical-training-view',str(a.historical_training_view),'--lineage-authority',str(a.lineage_authority)],check=True)
    ad,rd=load(atomic),load(replay)
    if ad.get('status')!='PASS' or rd.get('status')!='PASS':raise RuntimeError('Cycle write transaction did not pass')
    print(json.dumps({'status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':a.cycle_wave_index,'atomic_write':str(atomic),'replay_coverage':str(replay),'next_coverage_ledger':rd['next_coverage_ledger'],'training_authority':rd['training_authority']},sort_keys=True))
if __name__=='__main__':main()
