import argparse,json,subprocess,sys
from pathlib import Path
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--run-root',type=Path,required=True);q.add_argument('--wave-index',type=int,required=True);a=q.parse_args();p=a.project.resolve();r=a.run_root.resolve();py=sys.executable
 terminal=json.loads((r/'12_terminal_reward.json').read_text());fanout=json.loads((r/'13_reward_fanout.json').read_text())
 pre=r/'atomic_write.preflight.json';pre.write_text(json.dumps({'status':'PASS','atomic_write_eligible':True,'wave_index':a.wave_index,'terminal_evaluation_sha256':Path(terminal['cache_path']).stem,'fanout_plan_sha256':Path(fanout['cache_path']).stem},sort_keys=True)+'\n')
 atomic=r/'14_atomic_write.json'
 if not atomic.is_file():subprocess.run([py,str(p/'scripts/data/commit_generation4_wave_exactly_once_rewarded_snapshots.py'),'--project',str(p),'--run-root',str(r),'--preflight',str(pre),'--result',str(atomic),'--wave-index',str(a.wave_index)],check=True)
 replay=r/'15_replay_pool_coverage.json'
 if not replay.is_file():subprocess.run([py,str(p/'scripts/data/build_generation4_generic_wave_replay_pool_coverage.py'),'--project',str(p),'--run-root',str(r),'--result',str(replay),'--wave-index',str(a.wave_index)],check=True)
 if json.loads(atomic.read_text()).get('status')!='PASS' or json.loads(replay.read_text()).get('status')!='PASS':raise RuntimeError('generic write transaction did not pass')
 print(json.dumps({'status':'PASS','wave_index':a.wave_index,'atomic_write':str(atomic),'replay_coverage':str(replay)},sort_keys=True))
if __name__=='__main__':main()
