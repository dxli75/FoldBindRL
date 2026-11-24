#!/usr/bin/env python3
from __future__ import annotations
import argparse,json,os,subprocess,sys
from pathlib import Path

def load(path):return json.loads(Path(path).read_text())
def passed(path):
    try:return Path(path).is_file() and load(path).get('status')=='PASS'
    except Exception:return False
def run(argv,stdout,stderr,env):
    with Path(stdout).open('w') as out,Path(stderr).open('w') as err:p=subprocess.run(argv,stdout=out,stderr=err,env=env)
    if p.returncode:raise RuntimeError('command failed rc=%d: %s'%(p.returncode,argv[1]))
def materialize(stdout,result):
    docs=[]
    for line in Path(stdout).read_text().splitlines():
        try:
            row=json.loads(line)
            if isinstance(row,dict):docs.append(row)
        except json.JSONDecodeError:pass
    if not docs or docs[-1].get('status')!='PASS':raise RuntimeError('command emitted no terminal PASS JSON')
    Path(result).write_text(json.dumps(docs[-1],sort_keys=True)+'\n')

def main():
    q=argparse.ArgumentParser()
    q.add_argument('--project',type=Path,required=True);q.add_argument('--run-root',type=Path,required=True)
    q.add_argument('--cycle-id',required=True);q.add_argument('--cycle-wave-index',type=int,required=True)
    q.add_argument('--authority',type=Path,required=True);q.add_argument('--prior-coverage',type=Path,required=True);q.add_argument('--search-ledger',type=Path,required=True);q.add_argument('--prior-terminal-ledger',type=Path)
    q.add_argument('--checkpoint',type=Path,required=True);q.add_argument('--native-feature',type=Path,required=True)
    q.add_argument('--historical-training-view',type=Path,required=True);q.add_argument('--lineage-authority',type=Path,required=True)
    q.add_argument('--physical-gpu-id',type=int,default=3);a=q.parse_args()
    p=a.project.resolve();r=a.run_root.resolve();r.mkdir(parents=True,exist_ok=True);py=sys.executable
    authority=load(a.authority);coverage=load(a.prior_coverage);checkpoint_sha=a.checkpoint.stem
    if str(authority.get('cycle_id'))!=a.cycle_id or str(coverage.get('cycle_id'))!=a.cycle_id:raise RuntimeError('Cycle identity differs')
    if int(coverage.get('next_cycle_wave_index',-1))!=a.cycle_wave_index:raise RuntimeError('Cycle wave coverage is not contiguous')
    if len(checkpoint_sha)!=64 or str(authority.get('active_checkpoint_sha256') or authority.get('checkpoint_sha256'))!=checkpoint_sha:raise RuntimeError('fixed Cycle checkpoint differs')
    env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id)}
    config=p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json'
    search=r/'01_search.json'
    if not passed(search):run([py,str(p/'scripts/run/run_generation4_checkpoint_scoped_cycle_search.py'),'--project',str(p),'--authority',str(a.authority),'--ledger',str(a.search_ledger),*(['--terminal-ledger',str(a.prior_terminal_ledger)] if a.prior_terminal_ledger else []),'--config',str(config),'--checkpoint',str(a.checkpoint),'--native_feature',str(a.native_feature),'--output',str(search),'--wave-index',str(a.cycle_wave_index),'--physical-gpu-id',str(a.physical_gpu_id)],r/'01_search.stdout',r/'01_search.stderr',env)
    portfolio=r/'02_terminal_portfolio.json'
    if not passed(portfolio):run([py,str(p/'scripts/data/build_generation4_checkpoint_scoped_cycle_terminal_portfolio.py'),'--project',str(p),'--repaired-search',str(load(search)['cache_path']),'--authority',str(a.authority),'--config',str(config),'--output',str(portfolio)],r/'02_terminal_portfolio.stdout',r/'02_terminal_portfolio.stderr',env)
    workplan=r/'03_esmfold_workplan.json'
    if not passed(workplan):
        run([py,str(p/'scripts/data/build_mcts_portfolio_esmfold_workplan.py'),'--project-root',str(p),'--portfolio',str(load(portfolio)['portfolio']),'--write'],r/'03_esmfold_workplan.stdout',r/'03_esmfold_workplan.stderr',env);materialize(r/'03_esmfold_workplan.stdout',workplan)
    cfg=load(config);esmfold=r/'04_esmfold_run.json'
    if not passed(esmfold):
        run([py,str(p/'scripts/run/run_terminal_workplan_esmfold.py'),'--project-root',str(p),'--terminal-workplan',str(load(workplan)['cache_path']),'--esm-fold',str(cfg['esm_fold']),'--mkdssp',str(cfg['mkdssp']),'--work-root',str(r/'esmfold_work'),'--physical-gpu-id',str(a.physical_gpu_id),'--request-limit','0','--timeout',str(cfg['esmfold']['timeout_seconds']),'--write'],r/'04_esmfold_run.stdout',r/'04_esmfold_run.stderr',env);materialize(r/'04_esmfold_run.stdout',esmfold)
    atomic_plan=r/'atomic_write_plan.json';writer=p/'scripts/run/run_generation4_checkpoint_scoped_cycle_write_transaction.py'
    atomic_plan.write_text(json.dumps({'status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':a.cycle_wave_index,'argv':[py,str(writer),'--project',str(p),'--run-root',str(r),'--cycle-id',a.cycle_id,'--cycle-wave-index',str(a.cycle_wave_index),'--checkpoint-sha256',checkpoint_sha,'--authority',str(a.authority),'--prior-coverage',str(a.prior_coverage),'--historical-training-view',str(a.historical_training_view),'--lineage-authority',str(a.lineage_authority)]},sort_keys=True)+'\n')
    final=r/'full_transaction.complete.json'
    if not passed(final):
        tailenv={**env,'PROJECT':str(p),'PYTHON':py,'RUN_ROOT':str(r),'WAVE_INDEX':str(a.cycle_wave_index),'ATOMIC_WRITE_PLAN':str(atomic_plan),'PHYSICAL_GPU_ID':str(a.physical_gpu_id)}
        run(['bash',str(p/'scripts/run/run_generation4_dynamic_wave_reward_tail.sh')],r/'reward_tail.stdout',r/'reward_tail.stderr',tailenv)
        replay=load(r/'15_replay_pool_coverage.json')
        if replay.get('status')!='PASS' or replay.get('cycle_id')!=a.cycle_id:raise RuntimeError('Cycle training authority was not committed')
        final.write_text(json.dumps({'contract':'generation4-checkpoint-scoped-cycle-full-wave-completion-v1','status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':a.cycle_wave_index,'checkpoint_sha256':checkpoint_sha,'search':str(search),'atomic_write':str(r/'14_atomic_write.json'),'replay_coverage':str(r/'15_replay_pool_coverage.json'),'next_coverage_ledger':replay['next_coverage_ledger'],'training_authority':replay['training_authority'],'training_authority_sha256':replay['training_authority_sha256']},sort_keys=True)+'\n')
    print(final.read_text(),end='')
if __name__=='__main__':main()
