from __future__ import annotations
import argparse,json,os,subprocess,sys
from pathlib import Path

def run(argv,stdout,stderr,env):
 with stdout.open('w') as out,stderr.open('w') as err:
  p=subprocess.run(argv,stdout=out,stderr=err,env=env)
 if p.returncode:raise RuntimeError(f'command failed rc={p.returncode}: {argv[1]}')
def passed(path):
 if not path.is_file():return False
 try:return json.loads(path.read_text()).get('status')=='PASS'
 except Exception:return False
def materialize_last_json(stdout,result):
 docs=[]
 for line in stdout.read_text().splitlines():
  try:
   row=json.loads(line)
   if isinstance(row,dict):docs.append(row)
  except json.JSONDecodeError:pass
 if not docs or docs[-1].get('status')!='PASS':raise RuntimeError('command emitted no terminal PASS JSON')
 result.write_text(json.dumps(docs[-1],sort_keys=True)+'\n')
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--run-root',type=Path,required=True);q.add_argument('--gpu',type=int,default=3);a=q.parse_args();p=a.project.resolve();r=a.run_root.resolve();r.mkdir(parents=True,exist_ok=True);py=sys.executable
 authority=p/'cache/generation4_production_wave_authorities/c2e5ba0070b8ccdc69dea3d3386f12379719c71fc398559be266cdf7d0f079b2.json';ledger=p/'cache/generation4_production_coverage_ledgers/c2735bcddcdf8a294f768a04fce8df53b16c0a457a2c36c2437c9ac6ec8ec2fd.json';config=p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json';checkpoint=p/'checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt';native=p/'cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json'
 env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.gpu)}
 search=r/'01_search.json'
 if not passed(search):run([py,str(p/'scripts/run/run_generation4_formal_wave_search.py'),'--project',str(p),'--authority',str(authority),'--ledger',str(ledger),'--config',str(config),'--checkpoint',str(checkpoint),'--native_feature',str(native),'--output',str(search),'--wave-index','2','--physical-gpu-id',str(a.gpu)],r/'01_search.stdout',r/'01_search.stderr',env)
 sw=json.loads(search.read_text());portfolio=r/'02_terminal_portfolio.json'
 if not passed(portfolio):run([py,str(p/'scripts/data/build_generation4_wave_terminal_portfolio.py'),'--project',str(p),'--repaired-search',sw['cache_path'],'--authority',str(authority),'--config',str(config),'--output',str(portfolio)],r/'02_terminal_portfolio.stdout',r/'02_terminal_portfolio.stderr',env)
 pd=json.loads(portfolio.read_text());wp=r/'03_esmfold_workplan.json'
 if not passed(wp):run([py,str(p/'scripts/data/build_mcts_portfolio_esmfold_workplan.py'),'--project-root',str(p),'--portfolio',pd['portfolio'],'--write'],r/'03_esmfold_workplan.stdout',r/'03_esmfold_workplan.stderr',env);materialize_last_json(r/'03_esmfold_workplan.stdout',wp)
 cfg=json.loads(config.read_text());wd=json.loads(wp.read_text());esm=r/'04_esmfold_run.json'
 if not passed(esm):run([py,str(p/'scripts/run/run_terminal_workplan_esmfold.py'),'--project-root',str(p),'--terminal-workplan',wd['cache_path'],'--esm-fold',str(cfg['esm_fold']),'--mkdssp',str(cfg['mkdssp']),'--work-root',str(r/'esmfold_work'),'--physical-gpu-id',str(a.gpu),'--request-limit','0','--timeout',str(cfg['esmfold']['timeout_seconds']),'--write'],r/'04_esmfold_run.stdout',r/'04_esmfold_run.stderr',env);materialize_last_json(r/'04_esmfold_run.stdout',esm)
 atomic_plan=r/'atomic_write_plan.json';writer=p/'scripts/run/run_generation4_generic_write_transaction.py';atomic_plan.write_text(json.dumps({'status':'PASS','wave_index':2,'argv':[py,str(writer),'--project',str(p),'--run-root',str(r),'--wave-index','2']},sort_keys=True)+'\n')
 final=r/'full_transaction.complete.json'
 if not passed(final):
  tailenv={**env,'PROJECT':str(p),'PYTHON':py,'RUN_ROOT':str(r),'WAVE_INDEX':'2','ATOMIC_WRITE_PLAN':str(atomic_plan)}
  run(['bash',str(p/'scripts/run/run_generation4_dynamic_wave_reward_tail.sh')],r/'reward_tail.stdout',r/'reward_tail.stderr',tailenv)
  final.write_text(json.dumps({'status':'PASS','wave_index':2,'search':str(search),'atomic_write':str(r/'14_atomic_write.json'),'replay_coverage':str(r/'15_replay_pool_coverage.json')},sort_keys=True)+'\n')
 print(final.read_text(),end='')
if __name__=='__main__':main()
