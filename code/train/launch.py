"""Deployment orchestration of the backed-up first PD-L1 training transaction.
No surrogate rewards, historical replay, altered losses, or bypassed data gates.
"""
import argparse
import datetime
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE=Path(__file__).resolve().parent
INITIAL='0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91'
TX=Path('scripts/experimental/pdl1_restart_v2/transaction-f233262740d96d0d')
QUEUE=Path('configs/training/generation4_reward_v4_no_anchor_train_queue_a4403733a4f50cf4aad2bccc9b1b72e11993672dff811aa5c2fbda4ee1ea7879.json')

def load(p): return json.loads(Path(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for block in iter(lambda:f.read(8*1024**2),b''):h.update(block)
    return h.hexdigest()
def write(p,d):
    p=Path(p);p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.atomic-')
    with os.fdopen(fd,'w') as f:
        json.dump(d,f,sort_keys=True,indent=2);f.write('\n');f.flush();os.fsync(f.fileno())
    os.replace(tmp,p)
def digest(d):return hashlib.sha256(json.dumps(d,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def put(project,folder,d):
    b=(json.dumps(d,sort_keys=True,separators=(',',':'))+'\n').encode()
    p=project/'cache'/folder/(hashlib.sha256(b).hexdigest()+'.json')
    p.parent.mkdir(parents=True,exist_ok=True)
    if p.exists():assert p.read_bytes()==b
    else:p.write_bytes(b)
    return p
def module(p):
    spec=importlib.util.spec_from_file_location('original_supervisor',p)
    m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
def copy_file(src,dest):
    src=Path(src);dest=Path(dest)
    assert src.is_file(),f'Missing input: {src}'
    dest.parent.mkdir(parents=True,exist_ok=True)
    if dest.exists():assert sha(src)==sha(dest),f'Conflict: {dest}'
    else:shutil.copy2(src,dest)
    assert sha(src)==sha(dest)
def package_check():
    for line in (HERE/'SHA256SUMS.txt').read_text().splitlines():
        h,rel=line.split('  ',1)
        assert sha(HERE/rel)==h,f'Package changed: {rel}'

def prepare(args):
    source=args.source_project.resolve()
    cfg=load(args.config)
    assert (source/'pyproject.toml').is_file()
    assert sha(source/'checkpoints/mcts_policy_value'/f'{INITIAL}.pt')==INITIAL
    args.output_parent.mkdir(parents=True,exist_ok=True)
    deployment=Path(tempfile.mkdtemp(prefix='unified_',dir=args.output_parent.resolve()))
    project=deployment/'project';project.mkdir()
    print('DEPLOYMENT:',deployment,flush=True)
    # Clone code and resources, never historical runs/replay or environment directories.
    for folder in ('src','scripts','configs','resources','deployment_tools'):
        assert (source/folder).is_dir(),f'Missing directory: {source/folder}'
        shutil.copytree(source/folder,project/folder,ignore=shutil.ignore_patterns('__pycache__','*.pyc'))
    copy_file(source/'pyproject.toml',project/'pyproject.toml')
    for suffix in ('.pt','.json'):
        rel=Path('checkpoints/mcts_policy_value')/(INITIAL+suffix)
        copy_file(source/rel,project/rel)
    # Copy only configured input artifacts; model weights remain in their existing locations.
    migration=[]
    def relocate(v):
        if not isinstance(v,str):return v
        for prefix in (str(source)+'/','/public/ldx/x_proj/FoldBindRL_next/'):
            if v.startswith(prefix):return str(project/v[len(prefix):])
        return v
    for section,keys in (('artifacts',list(cfg['artifacts'])),('on_demand_packing',['geometry_audit','receptor','rotamer_index_artifact'])):
        for k in keys:
            value=cfg[section][k];p=Path(value)
            src=p if p.is_absolute() else source/p
            if src.is_dir():
                # scaffold resources were copied with the resources directory.
                dest=Path(relocate(value)) if p.is_absolute() else project/p
                assert dest.is_dir(),f'Unknown input directory: {src}'
            else:
                if p.is_absolute():
                    rel=src.relative_to(source);dest=project/rel
                else:dest=project/p
                copy_file(src,dest)
            if p.is_absolute():cfg[section][k]=str(dest)
            migration.append(dict(key=section+'.'+k,source=str(src),destination=str(dest)))
    index=load(cfg['on_demand_packing']['rotamer_index_artifact'])
    dbrel=Path('cache/rotamer_indices')/(index['index_sha256']+'.sqlite')
    copy_file(source/dbrel,project/dbrel)
    assert sha(project/dbrel)==index['index_sha256']
    authority=load(HERE/'evidence/source_authority.json')
    copy_file(HERE/'evidence/resolved_canonical_portfolio.json',project/'cache/generation4_mcts_root_portfolios'/(authority['portfolio_sha256']+'.json'))
    for folder,key in (('rotamer_verified_contexts','verified_context_sha256'),('generation4_queryable_mcts_contexts','queryable_context_sha256'),('geometry_bound_design_position_masks','geometry_design_mask_sha256')):
        rel=Path('cache')/folder/(authority[key]+'.json');copy_file(source/rel,project/rel)
    put(project,'generation4_reward_v4_no_anchor_source_authorities',authority)
    # Migrate queue reference paths only; preserve every root and the original ordering.
    queue=load(project/QUEUE)
    queue['source_split_config']=relocate(queue['source_split_config'])
    assert Path(queue['source_split_config']).is_file()
    for row in queue['roots']:row['design_mask_source']=relocate(row['design_mask_source'])
    write(project/QUEUE,queue)
    # Overlay reviewed deployment changes; retain both hashes and the exact diffs.
    patches=load(HERE/'patch_manifest.json')
    for entry in patches:
        dest=project/entry['file'];copy_file(dest,deployment/'before_patch'/entry['file'])
        shutil.copy2(HERE/'overlay'/entry['file'],dest)
        assert sha(dest)==entry['deployed_sha256']
    # Preserve tested ESMFold and DSSP adapters, and the Boltz --no_kernels deployment choice.
    cfg['boltz_executable']=str(project/'deployment_tools/boltz')
    cfg['mkdssp']=str(project/'deployment_tools/mkdssp')
    assert '--no_kernels' in (project/'deployment_tools/boltz_readonly.py').read_text(), 'Install the previously tested Boltz adapter first'
    for key in ('python','esm_fold','mkdssp','boltz_python','boltz_executable'):
        assert Path(cfg[key]).is_file(),f'Missing executable: {key}'
    config=deployment/'runtime_config.json';write(config,cfg)
    routes=load(project/TX/'transaction_routes.json')
    for name,row in routes['routes'].items():
        rel='scripts/experimental/pdl1_restart_v2/'+row['path'].split('/scripts/experimental/pdl1_restart_v2/',1)[1]
        row['path']=str(project/rel)
        assert sha(row['path'])==row['sha256'],f'Pinned route differs: {name}'
    assert routes['training_enabled'] is True
    write(project/TX/'transaction_routes.json',routes)
    supervisor=module(project/'scripts/experimental/pdl1_restart_v2/supervisor-e4402aeeb54f2fe3/ten_round_supervisor.py')
    # Original ten-window manifest retained for compatibility; this launcher executes ONLY round 1.
    ids=[r['root_id'] for r in queue['roots'][:320]]
    assert len(ids)==320 and len(set(ids))==320
    template=load(HERE/'evidence/collection_authority.json')
    assert ids[:32]==[t['source_root_id'] for t in template['tasks']], 'First root window differs from backup'
    root=project/'runs/pdl1_restart_v2'/deployment.name;root.mkdir(parents=True)
    cp=project/'checkpoints/mcts_policy_value'/f'{INITIAL}.pt'
    run=dict(contract='PDL1_RESTART_V2_RUN_MANIFEST',run_id=root.name,iteration_count=10,
        queue=str(project/QUEUE),queue_sha256=sha(project/QUEUE),queue_root_count=len(queue['roots']),
        collection_windows=[ids[i:i+32] for i in range(0,320,32)],initial_checkpoint=str(cp),initial_checkpoint_sha256=INITIAL,
        physical_gpu_id=0,simulations_per_root=12,route_fingerprint=supervisor.digest(routes['routes']),
        router_sha256=sha(project/TX/'transaction_router.py'),transaction_sha256=sha(project/TX/'full_transaction_private.py'))
    write(root/'RUN.json',run)
    pointer=dict(contract='PDL1_RESTART_V2_PRIVATE_POINTER',generation=0,checkpoint_path=str(cp),checkpoint_sha256=INITIAL)
    write(root/'checkpoints/CURRENT.json',pointer)
    write(root/'round01/transaction.state.json',supervisor.initialize_state(run,pointer,1))
    write(deployment/'path_migration.json',migration)
    write(deployment/'deployment.json',dict(project=str(project),run_root=str(root),config=str(config),python=cfg['python'],scope='ORIGINAL_FIRST_ROUND_32_ROOTS',max_rounds=1))
    files={str(p.relative_to(project)):sha(p) for folder in ('scripts','src','configs','deployment_tools') for p in (project/folder).rglob('*') if p.is_file() and p.suffix!='.pyc'}
    write(deployment/'code_hashes.json',files)
    write(deployment/'config_hash.json',{'sha256':sha(config)})
    print('Prepared original 32-root round. No search/training executed yet.',flush=True)
    return deployment

def execute(deployment):
    import fcntl
    deployment=deployment.resolve();d=load(deployment/'deployment.json')
    project=Path(d['project']);root=Path(d['run_root']);txn=root/'round01'
    with (deployment/'launch.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        for rel,h in load(deployment/'code_hashes.json').items():assert sha(project/rel)==h,f'Code changed since preparation: {rel}'
        assert sha(d['config'])==load(deployment/'config_hash.json')['sha256'],'Configuration changed'
        # Originals retry failed stages. A compiler killed after writing its .pt but before
        # its receipt needs an archived orphan, not deletion or a forged success receipt.
        compiled=txn/'26c_compiled_training_snapshot.pt';receipt=txn/'26c_compiled_training_snapshot.json'
        try: compiler_passed=load(receipt).get('status')=='PASS'
        except (OSError,ValueError): compiler_passed=False
        if compiled.exists() and not compiler_passed:
            dest=txn/('orphan_snapshot_'+datetime.datetime.now().strftime('%Y%m%d_%H%M%S_%f')+'.pt')
            compiled.rename(dest)
        env=dict(os.environ,PROJECT=str(project),PYTHONPATH=str(project/'src'),CUDA_VISIBLE_DEVICES='0',
            PYTHONDONTWRITEBYTECODE='1',PYTHONUNBUFFERED='1',PDL1_RESTART_V2_RUN_ROOT=str(root),
            FOLDBINDRL_RAW_PACKING_EVIDENCE_ROOT=str(project/'cache/on_demand_raw_packing_evidence'),
            FOLDBINDRL_DEPLOYMENT_CONFIG=d['config'])
        complete=txn/'full_transaction.complete.json'
        log=deployment/('launch_'+datetime.datetime.now().strftime('%Y%m%d_%H%M%S_%f')+'.log')
        print('RUN:',root, '\nLOG:',log,flush=True)
        if not complete.exists() or load(complete).get('status')!='PASS':
            args=[d['python'],str(project/TX/'full_transaction_private.py'),'--project',str(project),'--python',d['python'],
                  '--state',str(txn/'transaction.state.json'),'--physical-gpu-id','0','--result',str(complete)]
            with log.open('w') as stream:
                proc=subprocess.Popen(args,cwd=project,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
                try:
                    for line in proc.stdout: print(line,end='',flush=True);stream.write(line);stream.flush()
                    rc=proc.wait()
                except KeyboardInterrupt:
                    proc.wait();raise
            if rc:
                write(deployment/'STATUS.json',dict(status='FAILED',exit_code=rc,log=str(log),resume_supported=True))
                print('FAILED. Resume with the same deployment directory. Last stage error logs:')
                errors=sorted(txn.rglob('*.stderr'),key=lambda p:p.stat().st_mtime,reverse=True)
                for p in errors[:3]:print(str(p)+'\n'+p.read_text(errors='replace')[-4000:])
                raise SystemExit(rc)
        assert load(complete)['status']=='PASS'
        # Verify generated candidate with the original model loader in the correct environment.
        verification=deployment/'reload.json'
        code='''import json,sys,torch
from pathlib import Path
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
r=json.loads(Path(sys.argv[1]).read_text());p=Path(r['candidate_checkpoint'])
import hashlib
assert hashlib.sha256(p.read_bytes()).hexdigest()==p.stem
m=load_production_policy_value_provider(p,device=torch.device('cuda:0')).model
assert all(torch.isfinite(x).all().item() for x in m.parameters())
Path(sys.argv[2]).write_text(json.dumps({'status':'PASS','candidate':str(p),'gpu_reload':True}))
'''
        subprocess.run([d['python'],'-c',code,str(txn/'27_training.json'),str(verification)],cwd=project,env=env,check=True)
        done=load(complete)
        write(deployment/'STATUS.json',dict(status='ORIGINAL_FIRST_ROUND_COMPLETE',candidate_reload=load(verification),
            new_search_to_training_completed=True,original_transaction=done,
            native_terminal_tree_backup_verified=False,paper_reproduction_verified=False,executed_rounds=1))
        print('PASS: original first-round transaction and candidate reload completed. No second round started.')
        print('Report:',deployment/'STATUS.json')

def main():
    q=argparse.ArgumentParser()
    sub=q.add_subparsers(dest='command',required=True)
    p=sub.add_parser('start')
    p.add_argument('--source-project',type=Path,required=True)
    p.add_argument('--config',type=Path,required=True)
    p.add_argument('--output-parent',type=Path,default=Path('runs/training'))
    p.add_argument('--prepare-only',action='store_true')
    r=sub.add_parser('resume');r.add_argument('--deployment',type=Path,required=True)
    s=sub.add_parser('status');s.add_argument('--deployment',type=Path,required=True)
    args=q.parse_args();package_check()
    if args.command=='status':
        for p in (args.deployment/'STATUS.json',args.deployment/'deployment.json'):
            if p.exists():print(p.read_text())
        return
    if args.command=='start':
        if args.config is None:
            args.config=Path((args.source_project/'runs/integration_9hutqsba/deployment_config_path.txt').read_text().strip())
        deployment=prepare(args)
        print('RESUME: python '+str(HERE/'launch.py')+' resume --deployment '+str(deployment),flush=True)
        if args.prepare_only:return
    else:deployment=args.deployment
    execute(deployment)

if __name__=='__main__':main()
