"""Resume the original ten-round transaction through a selected round."""
import argparse
import ast
import hashlib
import json
import os
from pathlib import Path
import sys

HERE=Path(__file__).resolve().parent
def load(p):return json.loads(Path(p).read_text())
def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for b in iter(lambda:f.read(8*1024**2),b''):h.update(b)
    return h.hexdigest()
def require(ok,msg):
    if not ok:raise RuntimeError(msg)

def main():
    q=argparse.ArgumentParser(description=__doc__)
    q.add_argument('--deployment',type=Path,required=True)
    q.add_argument('--until-round',type=int,required=True)
    q.add_argument('--check-only',action='store_true')
    a=q.parse_args()
    require(1<=a.until_round<=10,'until-round must be 1..10')
    dep=a.deployment.resolve();d=load(dep/'deployment.json')
    project=Path(d['project']).resolve();root=Path(d['run_root']).resolve()
    import fcntl
    with (dep/'launch.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        for rel,h in load(dep/'code_hashes.json').items():
            require(sha(project/rel)==h,'Deployment code changed: '+rel)
        require(sha(d['config'])==load(dep/'config_hash.json')['sha256'],'Configuration changed')
        source=load(HERE/'source.json');path=project/source['supervisor_relative']
        require(sha(path)==source['sha256'],'Original supervisor differs')
        run=load(root/'RUN.json')
        require(run['iteration_count']==10 and len(run['collection_windows'])==10,'Original ten-window plan required')
        pointer=load(root/'checkpoints/CURRENT.json')
        require(sha(pointer['checkpoint_path'])==pointer['checkpoint_sha256'],'Selected checkpoint corrupted')
        require(pointer['generation']<=a.until_round,'Requested stop precedes current generation')
        print('CURRENT GENERATION:',pointer['generation'],flush=True)
        print('SELECTED CHECKPOINT:',pointer['checkpoint_sha256'],flush=True)
        print('EXECUTE THROUGH ROUND:',a.until_round,flush=True)
        # Preserve the original controller; change only its execution stop and summary.
        source_text=path.read_text()
        old='for ordinal in range(1,11):'
        require(source_text.count(old)==1,'Unexpected supervisor loop')
        code=source_text.replace(old,f'for ordinal in range(1,{a.until_round+1}):')
        old="atomic(root/'PROGRESS.json',dict(status='PASS',completed_iterations=10))"
        require(code.count(old)==1,'Unexpected supervisor summary')
        code=code.replace(old,"atomic(root/'PROGRESS.json',dict(status='EXECUTION_LIMIT_REACHED',completed_iterations="+str(a.until_round)+",planned_iterations=10))")
        ast.parse(code)
        namespace={'__name__':'bounded_original_supervisor','__file__':str(path)}
        exec(compile(code,str(path),'exec'),namespace)
        tx,routes=namespace['routes'](project)
        require(routes['training_enabled'] is True,'Training routes not enabled')
        require(namespace['digest'](routes['routes'])==run['route_fingerprint'],'Route fingerprint changed')
        require(sha(tx/'transaction_router.py')==run['router_sha256'],'Router changed')
        require(sha(tx/'full_transaction_private.py')==run['transaction_sha256'],'Transaction changed')
        require(sha(run['queue'])==run['queue_sha256'],'Queue changed')
        for ordinal in range(1,pointer['generation']+1):
            folder=root/f'round{ordinal:02d}'
            require(load(folder/'full_transaction.complete.json')['status']=='PASS','Earlier round incomplete')
            manifest=load(root/'manifests'/f'{ordinal:02d}.json')
            require(len(manifest['fragments'])==ordinal,'Earlier cumulative fragments missing')
            for item in manifest['fragments']:
                part=load(item['path'])
                actual=namespace['digest']({k:v for k,v in part.items() if k!='artifact_sha256'})
                require(actual==item['artifact_sha256']==part['artifact_sha256'],'Earlier fragment changed')
        if a.check_only:
            print('PASS: continuation inputs checked; no training started')
            return
        os.environ.update(PROJECT=str(project),PYTHONPATH=str(project/'src'),
            CUDA_VISIBLE_DEVICES='0',PYTHONDONTWRITEBYTECODE='1',PYTHONUNBUFFERED='1',
            PDL1_RESTART_V2_RUN_ROOT=str(root),FOLDBINDRL_DEPLOYMENT_CONFIG=d['config'],
            FOLDBINDRL_RAW_PACKING_EVIDENCE_ROOT=str(project/'cache/on_demand_raw_packing_evidence'))
        os.chdir(project)
        namespace['execute'](project,root,Path(d['python']))
        final=load(root/'checkpoints/CURRENT.json')
        require(final['generation']==a.until_round,'Final generation differs')
        require(sha(final['checkpoint_path'])==final['checkpoint_sha256'],'Final checkpoint corrupted')
        checks=[]
        for ordinal in range(1,a.until_round+1):
            state=load(root/f'round{ordinal:02d}/transaction.state.json')
            manifest=load(root/'manifests'/f'{ordinal:02d}.json')
            require(len(manifest['fragments'])==ordinal,'Cumulative count differs')
            if ordinal>1:
                previous=load(root/f'round{ordinal-1:02d}/full_transaction.complete.json')
                promotion=load(previous['promotion_result'])
                prior_state=load(root/f'round{ordinal-1:02d}/transaction.state.json')
                expected=prior_state['parent_checkpoint_sha256'] if previous['parent_checkpoint_fallback_executed'] else sha(previous['candidate_checkpoint'])
                require(state['parent_checkpoint_sha256']==expected,'Round parent does not match previous selection')
                # The private transition is authoritative for promotion or parent fallback.
                # Record the full receipt and parent binding for downstream audit.
                checks.append({'round':ordinal,'parent_checkpoint_sha256':state['parent_checkpoint_sha256'],
                    'previous_promotion_result':previous['promotion_result'],'previous_promotion':promotion,
                    'cumulative_fragment_count':len(manifest['fragments'])})
        report={'status':'PASS','completed_rounds':a.until_round,'planned_rounds':10,
            'selected_checkpoint':final,'round_links':checks,'source_supervisor_sha256':source['sha256']}
        namespace['atomic'](dep/'TRAINING_MODE_RESULT.json',report)
        print('PASS: execution limit reached; no later round started',flush=True)
        print('REPORT:',dep/'TRAINING_MODE_RESULT.json',flush=True)

if __name__=='__main__':main()
