"""Single-GPU deployment of recovered Policy+Value4 code, no training or MCTS."""
import argparse
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE=Path(__file__).resolve().parent
DEFAULT_DEPLOYMENT=None
ROOT_ID='ad26bd349ed8047c3e923cc27a2fd517c8bba5837c9ec820a243c4db3cbeef2d'
CP='2cb9b19b3517b4dc98dfecd532e0fcc6ecd599a93f121095f28ddcf5a1a83604'
PORT='cache/generation4_mcts_root_portfolios/b0fa01856c0693ff40959c2d5b64a87f6acad742145f0bcd2dd6fb10ee2f0311.json'
SPLIT='configs/training/generation4_reward_v4_no_anchor_static_seed_split_1c047169ff790affbed2dfd025db3af14d2ff10f6887c8de8e3dc8b4aa62d3c9.json'

def load(p):return json.loads(Path(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for b in iter(lambda:f.read(8*1024**2),b''):h.update(b)
    return h.hexdigest()
def write(p,data):
    p=Path(p);p.parent.mkdir(parents=True,exist_ok=True)
    fd,t=tempfile.mkstemp(dir=p.parent,prefix='.write_')
    with os.fdopen(fd,'w') as f:
        json.dump(data,f,indent=2,allow_nan=False);f.write('\n');f.flush();os.fsync(f.fileno())
    os.replace(t,p)
def require(ok,msg):
    if not ok:raise RuntimeError(msg)
def module(p,name):
    s=importlib.util.spec_from_file_location(name,p);m=importlib.util.module_from_spec(s);sys.modules[name]=m;s.loader.exec_module(m);return m
def package_check():
    for rel,h in load(HERE/'PACKAGE_SHA256.json').items():
        require(sha(HERE/rel)==h,'Package changed: '+rel)

def prepare(args):
    package_check()
    require(args.deployment is not None, 'start/prepare requires --deployment')
    require(args.checkpoint is not None, 'start/prepare requires --checkpoint')
    dep=args.deployment.resolve();project=dep/'project'
    require((project/'pyproject.toml').is_file(),'Missing restored project: '+str(project))
    config=load(dep/'runtime_config.json')
    original_settings=load(HERE/'original_settings.json')
    for k,v in original_settings.items():
        group,key=k.split('.')
        require(config[group][key]==v,'Original generation/evaluation parameter differs: '+k)
    cp=args.checkpoint or project/'runs/pdl1_restart_v2'/dep.name/'cache/generation4_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_quarantined_candidates'/(CP+'.pt')
    cp=cp.resolve()
    require(cp.is_file(),'Missing trained checkpoint: '+str(cp))
    require(sha(cp)==cp.stem,'Checkpoint SHA256 does not match filename')
    require(cp.with_suffix('.json').is_file(),'Missing checkpoint sidecar')
    root_ids=load(args.roots) if args.roots else [args.root_id]
    require(isinstance(root_ids,list) and root_ids and all(isinstance(r,str) for r in root_ids),'Roots must be a JSON list of root IDs')
    require(len(set(root_ids))==len(root_ids),'Duplicate roots')
    portfolio=load(project/PORT)
    roots=[next((r for r in portfolio['roots'] if r['root_id']==rid),None) for rid in root_ids]
    require(all(r is not None for r in roots),'Root missing from portfolio')
    memberships={r['root_id']:r['split'] for r in load(project/SPLIT)['roots']}
    require(all(r in memberships for r in root_ids),'Root missing from split manifest')
    require(all(r['root_tier']=='TIER_B_UNVERIFIED_QUERYABLE' for r in roots),'This PV4 entry requires source-context queryable roots')
    require(args.seed is None or 0<=args.seed<2**63,'Seed must be in 0..2**63-1')
    require(args.attempts>=1 and args.attempt_start>=0,'Invalid attempt count or start')
    # Keep runtime numeric/physical parameters unchanged; resolve paths only.
    def path(v):
        p=Path(v)
        return p if p.is_absolute() else project/p
    for group,keys in [('artifacts',list(config['artifacts'])),('on_demand_packing',['rotamer_index_artifact','geometry_audit','receptor'])]:
        for k in keys:
            p=path(config[group][k]);require(p.exists(),'Missing resource: '+str(p));config[group][k]=str(p)
    require('esm_fold' in config, 'Configure esm_fold in runtime_config.json')
    config['mkdssp']=str(project/'deployment_tools/mkdssp')
    config['boltz_executable']=str(project/'deployment_tools/boltz')
    require('boltz_python' in config, 'Configure boltz_python in runtime_config.json')
    require('boltz_cache' in config, 'Configure boltz_cache in runtime_config.json')
    for k in ('esm_fold','mkdssp','boltz_executable','boltz_python'):
        require(Path(config[k]).is_file(),'Missing executable: '+config[k])
    for name in ('boltz2_conf.ckpt','boltz2_aff.ckpt','mols/NUL.pkl'):
        require((Path(config['boltz_cache'])/name).is_file(),'Missing Boltz asset: '+name)
    context=load(config['artifacts']['context'])
    root_files=[]
    for root in roots:
        ctx=next(c for c in context['contexts'] if c['context_id']==root['source_context_id'])
        scaffold=next(s for s in context['scaffolds'] if s['scaffold_static_id']==ctx['scaffold_static_id'])
        pdb=Path(config['artifacts']['scaffold_root'])/scaffold['relative_path']
        require(sha(pdb)==scaffold['structure_sha256'],'Scaffold differs: '+str(pdb))
        mask=project/'cache/geometry_bound_design_position_masks'/(root['geometry_design_mask_sha256']+'.json')
        require(mask.is_file(),'Missing design mask: '+str(mask))
        root_files.extend([pdb,mask])
    # Capture the original project and all file inputs used by this deployment.
    pinned={}
    def pin(p):
        p=Path(p).resolve();require(p.is_file(),'Missing pinned file: '+str(p));pinned[str(p)]=sha(p)
    for folder in ('src','scripts','configs','deployment_tools'):
        for p in (project/folder).rglob('*'):
            if p.is_file() and p.suffix in ('.py','.sh','.json','.yaml','.yml','') and '__pycache__' not in p.parts:pin(p)
    for p in (cp,cp.with_suffix('.json'),project/PORT,project/SPLIT,*root_files):pin(p)
    # Fail before GPU work if frozen encoder/evaluation implementations differ.
    for rel,h in load(HERE/'project_source_hashes.json').items():
        require(sha(project/rel) in (h if isinstance(h,list) else [h]),'Original implementation differs: '+rel)
    for group in ('artifacts','on_demand_packing'):
        for v in config[group].values():
            if isinstance(v,str) and Path(v).is_file():pin(v)
    for p in (project/'cache/rotamer_indices').glob('*.sqlite'):pin(p)
    for k in ('esm_fold','mkdssp','boltz_executable'):pin(config[k])
    # Include local wrapper helpers and DSSP resources without bundling private data.
    for p in (project/'deployment_tools').rglob('*'):
        if p.is_file():pin(p)
    verified=path(config['artifacts']['verified_contexts'])
    pin(verified)
    args.output_parent.mkdir(parents=True,exist_ok=True)
    run=Path(tempfile.mkdtemp(prefix='policy_value4_',dir=args.output_parent.resolve()))
    write(run/'runtime_config.json',config)
    manifest=dict(contract='POLICY_VALUE4_4090_DEPLOYMENT_TEST_V1',project=str(project),root_ids=root_ids,root_splits={r:memberships[r] for r in root_ids},seed=args.seed,attempt_indices=list(range(args.attempt_start,args.attempt_start+args.attempts)),models={'trained':{'path':str(cp),'sha256':sha(cp)}},split=str(project/SPLIT),config_sha256=sha(run/'runtime_config.json'),sampler_sha256=sha(HERE/'policy_sampling.py'),package=load(HERE/'PACKAGE_SHA256.json'),input_hashes=pinned,scope='FROZEN_PV4_GENERATION',training_enabled=False,mcts=False,gpu=0,global_joint_packing_verified=False)
    write(run/'RUN.json',manifest)
    write(run/'run_binding.json',{'sha256':sha(run/'RUN.json')})
    print('RUN:',run,flush=True)
    return run

def check_run(run):
    package_check()
    require(sha(run/'RUN.json')==load(run/'run_binding.json')['sha256'],'Run scope/checkpoint binding changed')
    d=load(run/'RUN.json')
    require(d['package']==load(HERE/'PACKAGE_SHA256.json'),'Resume package changed')
    require(sha(run/'runtime_config.json')==d['config_sha256'],'Resume configuration changed')
    for p,h in d['input_hashes'].items():require(sha(p)==h,'Input changed: '+p)
    return d

def verify_stage(run,name):
    p=run/(name+'.complete.json')
    if not p.exists():return False
    hashes=load(p);require(bool(hashes),'Empty receipt: '+name)
    for rel,h in hashes.items():require(sha(run/rel)==h,'Stage output changed: '+rel)
    return True
def commit(run,name):
    files={p.relative_to(run).as_posix():sha(p) for p in (run/name).rglob('*') if p.is_file() and p.suffix in ('.json','.pdb','.cif')}
    require(bool(files),'No stage output: '+name)
    write(run/(name+'_pins.json'),{p.name:sha(p) for p in (run/name).glob('*.json')})
    write(run/(name+'.complete.json'),files)

def execute(run,preflight=False):
    import fcntl
    with (run/'run.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        d=check_run(run)
        os.environ.update(EXPANSION_ROOT=str(run),CUDA_VISIBLE_DEVICES='0',PYTHONDONTWRITEBYTECODE='1',PYTHONPATH=os.pathsep.join([str(HERE),str(Path(d['project'])/'src')]))
        sys.path.insert(0,str(HERE));sys.path.insert(0,str(Path(d['project'])/'src'))
        if preflight:
            print('PASS: files pinned; GPU generation not started');return
        stamp=datetime.datetime.now().strftime('%Y%m%d_%H%M%S')
        try:
            if not verify_stage(run,'generation'):
                print('STAGE generation [execute]',flush=True)
                adapter=module(HERE/'gpu0_policy_real_smoke/run.py','generation_adapter')
                selection=module(HERE/'selection.py','selection_audit')
                dest=run/'generation';dest.mkdir(exist_ok=True);rows=[]
                for root in d['root_ids']:
                    for i in d['attempt_indices']:
                        folder=dest/root/f'seed{i:02d}';folder.mkdir(parents=True,exist_ok=True)
                        adapter.execute(folder,attempt_index=i,root_id=root,formal=True)
                        for label in d['models']:
                            p=folder/(label+'.json');r=load(p);selection.audit_selection(r)
                            rows.append(dict(root_id=root,model=label,attempt_index=i,seed=r['seed'],status=r['status'],sequence=r['sequence'],accepted_mutations=r['accepted_mutations'],evaluation_eligible=r['status'] in ('BUDGET_REACHED','NO_LEGAL_ACTION') and r['accepted_mutations']>0,trajectory=str(p),trajectory_sha256=sha(p)))
                        write(dest/'attempts.json',rows)
                write(dest/'RESULT.json',dict(status='GENERATION_COMPLETE_EVALUATION_PENDING',total_attempts=len(rows),eligible_attempts=sum(r['evaluation_eligible'] for r in rows)))
                commit(run,'generation')
            else:print('STAGE generation [reuse]',flush=True)
            def stage(name,folder):
                if verify_stage(run,name):print('STAGE',name,'[reuse]',flush=True);return
                print('STAGE',name,'[execute]',flush=True)
                log=run/(name+'_'+stamp+'.log')
                with log.open('w') as f:
                    r=subprocess.run([sys.executable,'-u',str(HERE/folder/'run.py')],env=os.environ.copy(),stdout=f,stderr=subprocess.STDOUT,cwd=HERE)
                require(r.returncode==0,f'{name} failed; inspect {log}')
                commit(run,name)
            if load(run/'generation/RESULT.json')['eligible_attempts']==0:
                check_run(run)
                write(run/'STATUS.json',dict(status='COMPLETE_NO_ELIGIBLE_CANDIDATES',end_to_end_evaluation_exercised=False,reason='Original packing/stopping rules produced no terminal candidates; no resampling'))
                print((run/'STATUS.json').read_text());return
            stage('monomer','gpu0_policy_formal37_monomer')
            stage('gate','gpu0_policy_formal37_gate')
            passing=any(r['monomer_gate']['gate_status']=='PASS' for r in load(run/'gate/attempt_gate_results.json'))
            if passing:
                stage('complex','gpu0_policy_formal37_complex');stage('interface','gpu0_policy_formal37_interface')
            elif not verify_stage(run,'interface'):
                write(run/'interface/attempt_results.json',[]);write(run/'interface/unique_results.json',[])
                write(run/'interface/report.json',dict(status='SKIPPED_NO_PASSING_MONOMERS'));commit(run,'interface')
            stage('reward','gpu0_policy_formal37_reward')
            check_run(run)
            write(run/'STATUS.json',dict(status='PASS' if passing else 'COMPLETE_MONOMER_FILTERED',end_to_end_evaluation_exercised=passing,training_executed=False,mcts_executed=False,scope=d['scope'],reward_report=str(run/'reward/report.json'),global_joint_packing_verified=False))
            print((run/'STATUS.json').read_text())
        except BaseException as exc:
            write(run/'STATUS.json',dict(status='INTERRUPTED' if isinstance(exc,KeyboardInterrupt) else 'FAILED',error=str(exc),resume=f'bash start.sh resume --run {run}'))
            raise

def main():
    p=argparse.ArgumentParser();p.add_argument('command',choices=['start','resume','prepare']);p.add_argument('--run',type=Path)
    p.add_argument('--deployment',type=Path,default=DEFAULT_DEPLOYMENT);p.add_argument('--checkpoint',type=Path);p.add_argument('--root-id',default=ROOT_ID);p.add_argument('--attempts',type=int,default=1)
    p.add_argument('--roots',type=Path,help='JSON array of root IDs')
    p.add_argument('--seed',type=int,default=None,help='Base seed; omit to retain original historical seed mapping')
    p.add_argument('--attempt-start',type=int,default=8)
    p.add_argument('--output-parent',type=Path,default=Path('runs/generation'))
    a=p.parse_args()
    if a.command=='resume':
        require(a.run is not None,'resume requires --run');run=a.run.resolve()
    else:
        require(a.run is None,'Use --output-parent for a new run');run=prepare(a)
    print('RESUME: bash start.sh resume --run '+str(run),flush=True)
    execute(run,preflight=a.command=='prepare')
if __name__=='__main__':main()
