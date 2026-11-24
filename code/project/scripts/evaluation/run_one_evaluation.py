#!/usr/bin/env python3
import argparse,json,os,subprocess,sys
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def passed(p):
 try:return Path(p).is_file() and load(p).get('status')=='PASS'
 except Exception:return False
def run(cmd,out,err,env):
 with Path(out).open('w') as o,Path(err).open('w') as e:r=subprocess.run(cmd,stdout=o,stderr=e,env=env)
 if r.returncode:raise RuntimeError(f'command failed rc={r.returncode}: {cmd[1]}')
def materialize(stdout,result):
 rows=[]
 for line in Path(stdout).read_text().splitlines():
  try:
   x=json.loads(line)
   if isinstance(x,dict):rows.append(x)
  except Exception:pass
 if not rows or rows[-1].get('status')!='PASS':raise RuntimeError('no terminal PASS JSON')
 Path(result).write_text(json.dumps(rows[-1],sort_keys=True)+'\n')
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--authority-result',type=Path,required=True);q.add_argument('--gpu',type=int,required=True);q.add_argument('--evaluation-mode',required=True);a=q.parse_args();p=a.project.resolve();d=load(a.authority_result);root=a.authority_result.parent;py=sys.executable
 env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.gpu)};config=p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json';cfg=load(config);cp=p/'checkpoints/mcts_policy_value'/(d['checkpoint_sha256']+'.pt');native=p/'cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json'
 search=root/'01_search.json'
 if not passed(search):run([py,str(p/'scripts/evaluation/run_generation4_evaluation_search.py'),'--project',str(p),'--authority',d['authority'],'--ledger',d['search_ledger'],'--config',str(config),'--checkpoint',str(cp),'--native_feature',str(native),'--output',str(search),'--wave-index','0','--physical-gpu-id',str(a.gpu),'--evaluation-mode',a.evaluation_mode],root/'01_search.stdout',root/'01_search.stderr',env)
 portfolio=root/'02_terminal_portfolio.json'
 if not passed(portfolio):run([py,str(p/'scripts/data/build_generation4_checkpoint_scoped_cycle_terminal_portfolio.py'),'--project',str(p),'--repaired-search',str(load(search)['cache_path']),'--authority',d['authority'],'--config',str(config),'--output',str(portfolio)],root/'02_terminal_portfolio.stdout',root/'02_terminal_portfolio.stderr',env)
 wp=root/'03_esmfold_workplan.json'
 if not passed(wp):run([py,str(p/'scripts/data/build_mcts_portfolio_esmfold_workplan.py'),'--project-root',str(p),'--portfolio',str(load(portfolio)['portfolio']),'--write'],root/'03_esmfold_workplan.stdout',root/'03_esmfold_workplan.stderr',env);materialize(root/'03_esmfold_workplan.stdout',wp)
 esm=root/'04_esmfold_run.json'
 if not passed(esm):run([py,str(p/'scripts/run/run_terminal_workplan_esmfold.py'),'--project-root',str(p),'--terminal-workplan',str(load(wp)['cache_path']),'--esm-fold',str(cfg['esm_fold']),'--mkdssp',str(cfg['mkdssp']),'--work-root',str(root/'esmfold_work'),'--physical-gpu-id',str(a.gpu),'--request-limit','0','--timeout',str(cfg['esmfold']['timeout_seconds']),'--write'],root/'04_esmfold_run.stdout',root/'04_esmfold_run.stderr',env);materialize(root/'04_esmfold_run.stdout',esm)
 done=root/'reward_stages.complete.json'
 if not passed(done):
  tailenv={**env,'PROJECT':str(p),'PYTHON':py,'RUN_ROOT':str(root),'WAVE_INDEX':'0','ATOMIC_WRITE_PLAN':str(root/'MATCHED_EVALUATION_NO_ATOMIC_WRITE'),'PHYSICAL_GPU_ID':str(a.gpu),'MATCHED_EVALUATION_ONLY':'1'}
  run(['bash',str(p/'scripts/run/run_generation4_dynamic_wave_reward_tail.sh')],root/'reward_tail.stdout',root/'reward_tail.stderr',tailenv)
 if not passed(done):raise RuntimeError('matched Reward V3 stages incomplete')
 result={'contract':'generation4-baseline-packing-ablation-evaluation-complete-v1','status':'PASS','evaluation_mode':a.evaluation_mode,'generation':d['generation'],'checkpoint_sha256':d['checkpoint_sha256'],'evaluation_id':d['evaluation_id'],'fixed_source_root_count':32,'search':str(search),'reward_stages':str(done),'training_executed':False,'replay_written':False,'promotion_executed':False};(root/'matched_evaluation.complete.json').write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
