"""GPU1 Policy+official Value, four proposals, generation through evaluation."""
import argparse,hashlib,importlib.util,json,os,subprocess,sys,tarfile,random,statistics as stats
from pathlib import Path
from collections import Counter
HERE=Path(__file__).resolve().parent
B=Path('/public/ldx/x_proj/FoldBindRL_next/scripts/experimental/pdl1_policy_only_evaluation/79a45dcda53647eb0e48ab7e89155b77709c04ba73e4dadb5219b76603db9fe4/budget8/8d35d957bc94dd0b24d31d5ec95340d0a76d18306e849996e527ec7610b23650')
WORK=B/'policy_value4_gpu1_v1'
MODELS=('initial','round05','round10')
def load(p):return json.loads(Path(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for b in iter(lambda:f.read(4194304),b''):h.update(b)
    return h.hexdigest()
def write(p,d):
    p=Path(p);tmp=p.with_suffix(p.suffix+'.tmp')
    with tmp.open('w') as f:json.dump(d,f,indent=2,allow_nan=False);f.flush();os.fsync(f.fileno())
    os.replace(tmp,p)
def module(p,name):
    spec=importlib.util.spec_from_file_location(name,p);m=importlib.util.module_from_spec(spec);sys.modules[name]=m;spec.loader.exec_module(m);return m
def preflight():
    for name,h in load(HERE/'files.json').items():
        if sha(HERE/name)!=h:raise ValueError('Package changed: '+name)
    old=module(HERE/'gpu0_policy_formal37/start.py','base_launcher')
    adapter,protocol,baseline=old.preflight()
    sampler=adapter.module(B/'policy_sampling.py','expansion_seed')
    extended_seed=lambda r,i:int.from_bytes(hashlib.sha256(('PDL1_POLICY64_V1|'+r+'|'+str(i)).encode()).digest()[:8],'big')
    if any(extended_seed(r,i)!=sampler.paired_seed(r,i) for r in protocol['generation_root_ids'] for i in range(8)):raise ValueError('Seed derivation differs')
    seeds={r:{str(i):extended_seed(r,i) for i in range(64)} for r in protocol['generation_root_ids']}
    if any(len(set(v.values()))!=64 for v in seeds.values()):raise ValueError('Seed collision')
    manifest={'contract':'POLICY_VALUE4_GPU1_V1','additional_attempts':6216,'indices':[8,63],
        'root_ids':protocol['generation_root_ids'],'models':protocol['models'],'paired_seeds':seeds,
        'cohort':protocol['cohort'],'cohort_sha256':protocol['cohort_sha256'],'base_protocol':str(B/'sampling_protocol.json'),
        'package':load(HERE/'files.json'),'frozen_evaluation':baseline['frozen_evaluation'],
        'strategy':{'proposals':4,'without_replacement':True,'value_output':'value','ties':'PROPOSAL_ORDER','packing_all_failed':'END_ATTEMPT','replacement':False,'mcts':False,'terminal_value_encoding':'TRUE_ZERO_BUDGET_WITH_SEARCH_EARLY_RETURN_REMOVED'},
        'scope':'POLICY_VALUE_BATCH_ONLY_NO_PURE_POLICY_MERGE','historical_test_use':'UNKNOWN',
        'global_joint_packing_verified':False,'gpu':1}
    return adapter,manifest
def pin(stage):
    pins={p.name:sha(p) for p in (WORK/stage).glob('*.json')}
    write(WORK/(stage+'_pins.json'),pins)
def verified(stage):
    receipt=WORK/(stage+'.complete.json')
    if not receipt.exists():return False
    for name,h in load(receipt).items():
        if sha(WORK/name)!=h:raise ValueError('Committed artifact drift: '+name)
    return True
def commit(stage):
    root=WORK/stage
    pins={str(p.relative_to(WORK)):sha(p) for p in root.rglob('*') if p.is_file() and p.suffix in ('.json','.pdb','.cif')}
    if not pins:raise ValueError('No stage output: '+stage)
    write(WORK/(stage+'.complete.json'),pins)
def run_stage(stage,script):
    if verified(stage):return
    write(WORK/'PROGRESS.json',{'status':'RUNNING','stage':stage,'pid':os.getpid()})
    env=dict(os.environ,EXPANSION_ROOT=str(WORK),PYTHONDONTWRITEBYTECODE='1')
    with (WORK/(stage+'.log')).open('ab') as log:
        subprocess.run([sys.executable,'-B','-u',str(HERE/script)],env=env,stdout=log,stderr=log,check=True)
    pin(stage);commit(stage)
def generation(adapter,manifest):
    if verified('generation'):return
    rows=[];dest=WORK/'generation';dest.mkdir(exist_ok=True)
    for rid in manifest['root_ids']:
        for i in range(8,64):
            folder=dest/rid/('seed%02d'%i);folder.mkdir(parents=True,exist_ok=True)
            adapter.execute(folder,attempt_index=i,root_id=rid,formal=True)
            for model in MODELS:
                p=folder/(model+'.json');r=load(p)
                module(HERE/'selection.py','selection_audit').audit_selection(r)
                rows.append(dict(root_id=rid,model=model,attempt_index=i,seed=r['seed'],status=r['status'],sequence=r['sequence'],accepted_mutations=r['accepted_mutations'],evaluation_eligible=r['status'] in ('BUDGET_REACHED','NO_LEGAL_ACTION') and r['accepted_mutations']>0,trajectory=str(p),trajectory_sha256=sha(p)))
            write(dest/'attempts.json',rows)
            write(WORK/'PROGRESS.json',{'status':'RUNNING','stage':'generation','completed_attempts':len(rows),'total_attempts':6216,'pid':os.getpid()})
    if len(rows)!=6216:raise ValueError('Generation inventory differs')
    write(dest/'RESULT.json',{'status':'GENERATION_COMPLETE_EVALUATION_PENDING','total_attempts':len(rows),'eligible_attempts':sum(r['evaluation_eligible'] for r in rows),'outcomes':dict(Counter(r['status'] for r in rows))})
    commit('generation')
def statistics(manifest):
    new=load(WORK/'reward/attempt_rewards.json')
    def summarize(rows):
        out={}
        for m in MODELS:
            subset=[r for r in rows if r['model']==m];valid=[r for r in subset if r['reward_status']=='PASS_REWARD_READY']
            out[m]={'attempts':len(subset),'validity_pass':len(valid),'validity_rate':len(valid)/len(subset),
                'passing_reward_mean':sum(r['terminal_reward'] for r in valid)/len(valid) if valid else None,
                'high_reward':{str(t):{'count':sum(r['terminal_reward']>=t for r in valid),'all_attempt_rate':sum(r['terminal_reward']>=t for r in valid)/len(subset)} for t in (.5,.55,.6)}}
        return out
    if len(new)!=6216:raise ValueError('Statistics inventory differs')
    keys=[(r['root_id'],r['model'],r['attempt_index']) for r in new]
    if len(set(keys))!=6216:raise ValueError('Old/new attempts overlap')
    d=WORK/'statistics';d.mkdir(exist_ok=True)
    cohort=load(manifest['cohort'])
    if sha(manifest['cohort'])!=manifest['cohort_sha256']:raise ValueError('Cohort changed')
    mapping=cohort['root_scaffold_mapping'];roots=manifest['root_ids'];groups=sorted({mapping[r] for r in roots})
    def grouped(rows):
        result={}
        for m in MODELS[1:]:
            result[m]={}
            for metric in ('validity',.5,.55,.6):
                def success(r):return r['reward_status']=='PASS_REWARD_READY' and (metric=='validity' or r['terminal_reward']>=metric)
                delta={}
                for root in roots:
                    left=[r for r in rows if r['root_id']==root and r['model']==m];right=[r for r in rows if r['root_id']==root and r['model']=='initial']
                    delta[root]=sum(map(success,left))/len(left)-sum(map(success,right))/len(right)
                by_group={g:[delta[r] for r in roots if mapping[r]==g] for g in groups}
                rng=random.Random(20260909);draws=[]
                for _ in range(5000):
                    values=[v for g in rng.choices(groups,k=len(groups)) for v in by_group[g]];draws.append(stats.mean(values))
                draws.sort();result[m][str(metric)]={'difference':stats.mean(delta.values()),'exploratory_cluster_percentile_95':[draws[124],draws[4874]]}
        return result
    write(d/'report.json',{'status':'POLICY_VALUE_STATISTICS_COMPLETE','new':summarize(new),
        'new_paired':grouped(new),'bootstrap_replicates':5000,
        'limitations':['Threshold analysis remains exploratory, no multiple-testing correction','Only 14 scaffold clusters; 4 proposals change packing success opportunities, not an isolated Value ablation','Historical test use unknown','No affinity or experimental binding claim']})
    write(d/'new_attempt_rewards.json',new)
    costs={}
    for model in MODELS:
        records=[load(Path(row['trajectory'])) for row in load(WORK/'generation/attempts.json') if row['model']==model]
        totals={key:sum(r['costs'][key] for r in records) for key in ('policy_forwards','migration_check_forwards','value_forwards','packing_calls','selection_steps','tied_best_steps','generation_seconds','model_load_seconds')}
        totals['tie_rate']=totals['tied_best_steps']/totals['selection_steps'] if totals['selection_steps'] else None
        costs[model]=totals
    write(d/'generation_costs.json',costs)
    with tarfile.open(d/'GPU1_POLICY_VALUE_EXPANSION_RESULT.tar.gz','w:gz') as t:
        for p in d.glob('*.json'):t.add(p,arcname=p.name)
        t.add(WORK/'RUN.json',arcname='RUN.json')
    commit('statistics')
def worker():
    import fcntl
    with (WORK/'worker.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        try:
            adapter,manifest=preflight()
            if manifest!=load(WORK/'RUN.json'):raise ValueError('Manifest changed')
            os.environ['EXPANSION_ROOT']=str(WORK)
            if not verified('smoke'):
                smoke=WORK/'smoke';smoke.mkdir(exist_ok=True)
                measured=adapter.execute(smoke,attempt_index=8,formal=False)
                if len(measured['results'])!=3 or any(r['costs']['value_forwards']<1 for r in measured['results']):
                    raise ValueError('Non-test smoke has not exercised successor Value for every model')
                write(smoke/'report.json',measured);commit('smoke')
            generation(adapter,manifest)
            if load(WORK/'generation/RESULT.json')['eligible_attempts']==0:
                dest=WORK/'reward';dest.mkdir(exist_ok=True)
                rows=load(WORK/'generation/attempts.json')
                write(dest/'attempt_rewards.json',[dict(root_id=r['root_id'],model=r['model'],attempt_index=r['attempt_index'],sequence=r['sequence'],generation_status=r['status'],reward_status='NO_TERMINAL_CANDIDATE',terminal_reward=None) for r in rows])
                statistics(manifest)
                write(WORK/'PROGRESS.json',{'status':'PASS','completed_additional_attempts':6216,'all_predictions_skipped':'NO_ELIGIBLE_CANDIDATES'})
                return
            run_stage('monomer','gpu0_policy_formal37_monomer/run.py')
            run_stage('gate','gpu0_policy_formal37_gate/run.py')
            if any(r['monomer_gate']['gate_status']=='PASS' for r in load(WORK/'gate/attempt_gate_results.json')):
                run_stage('complex','gpu0_policy_formal37_complex/run.py')
                run_stage('interface','gpu0_policy_formal37_interface/run.py')
            else:
                d=WORK/'interface';d.mkdir(exist_ok=True)
                write(d/'attempt_results.json',[]);write(d/'unique_results.json',[]);write(d/'report.json',{'status':'SKIPPED_NO_PASSING_MONOMERS'})
                pin('interface');commit('interface')
            run_stage('reward','gpu0_policy_formal37_reward/run.py')
            if not verified('statistics'):statistics(manifest)
            write(WORK/'PROGRESS.json',{'status':'PASS','completed_additional_attempts':6216,'result':str(WORK/'statistics/report.json'),'exploratory_grouped_statistics_complete':True})
        except Exception as e:
            write(WORK/'PROGRESS.json',{'status':'FAILED','error':str(e),'resume':'Use the same start.py --resume; do not change seeds or budget'})
            raise
def main():
    a=argparse.ArgumentParser();a.add_argument('--launch',action='store_true');a.add_argument('--resume',action='store_true');a.add_argument('--worker',action='store_true');args=a.parse_args()
    if args.worker:return worker()
    _,manifest=preflight()
    if not(args.launch or args.resume):print(json.dumps({'status':'PREFLIGHT_PASS_NOT_STARTED','run_root':str(WORK),'additional_attempts':6216}));return
    WORK.mkdir(exist_ok=True)
    import fcntl
    with (WORK/'launch.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if (WORK/'RUN.json').exists():
            if load(WORK/'RUN.json')!=manifest:raise ValueError('Run binding differs')
            if not args.resume:raise ValueError('Existing run; use --resume')
        else:write(WORK/'RUN.json',manifest)
        if (WORK/'worker.pid').exists():
            cmd=Path('/proc')/(WORK/'worker.pid').read_text().strip()/'cmdline'
            if cmd.exists() and b'--worker' in cmd.read_bytes():raise ValueError('Worker is still running')
        with (WORK/'worker.log').open('ab') as log:
            p=subprocess.Popen([sys.executable,'-B','-u',str(HERE/'start.py'),'--worker'],stdout=log,stderr=log,stdin=subprocess.DEVNULL,start_new_session=True,env=dict(os.environ,EXPANSION_ROOT=str(WORK)))
        (WORK/'worker.pid').write_text(str(p.pid));print(json.dumps({'status':'LAUNCH_REQUESTED','pid':p.pid,'run_root':str(WORK)}))
if __name__=='__main__':main()
