"""Adapt the transaction CLI to an explicit private-run fragment manifest."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

def load(p):return json.loads(p.read_text())
def digest(d):return hashlib.sha256(json.dumps(d,sort_keys=True,separators=(',',':'),allow_nan=False).encode()).hexdigest()
def atomic(p,d):
    p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.manifest-')
    with os.fdopen(fd,'w') as f:json.dump(d,f,sort_keys=True);f.write('\n')
    os.replace(tmp,p)

def assemble_inventory(root,run,state,current,previous):
    if run.get('contract')!='PDL1_RESTART_V2_RUN_MANIFEST' or run.get('iteration_count')!=10:
        raise ValueError('Explicit ten-round run manifest required')
    ordinal=state['iteration_ordinal'];run_id=run['run_id']
    if not run_id or len(run.get('collection_windows',[]))!=10:
        raise ValueError('Ten explicit root windows required')
    if type(ordinal) is not int or not 1<=ordinal<=10 or state.get('run_id')!=run_id:
        raise ValueError('State run/ordinal binding differs')
    if previous:
        if previous.get('contract')!='PDL1_RESTART_V2_EXPLICIT_FRAGMENT_MANIFEST' or previous.get('run_id')!=run_id:
            raise ValueError('Previous manifest belongs to another run')
        items=list(previous['fragments'])
    else:items=[]
    if len(items)!=ordinal-1:raise ValueError('Missing earlier iteration fragments')
    current=dict(current)
    if current.get('parent_checkpoint_sha256')!=state['parent_checkpoint_sha256']:
        raise ValueError('Current fragment parent checkpoint differs')
    if current.get('iteration_id')!=state['iteration_id']:raise ValueError('Current fragment transaction differs')
    path=Path(current['path']).resolve();path.relative_to(root)
    items.append({'path':str(path),'artifact_sha256':current['artifact_sha256']})
    seen=set()
    for index,item in enumerate(items,1):
        path=Path(item['path']).resolve();path.relative_to(root)
        part=load(path)
        if part.get('run_id')!=run_id or part.get('iteration_ordinal')!=index:
            raise ValueError('Fragment run or round differs')
        if part.get('contract')!='PDL1_RESTART_V2_FRESH_FRAGMENT':raise ValueError('Old fragment refused')
        h=digest({k:v for k,v in part.items() if k!='artifact_sha256'})
        if h!=item['artifact_sha256'] or h!=part.get('artifact_sha256'):raise ValueError('Fragment hash differs')
        roots=part['collection_root_ids']
        expected=run['collection_windows'][index-1]
        if roots!=expected or len(roots)!=32 or len(set(roots))!=32 or seen.intersection(roots):
            raise ValueError('Root window mismatch or reuse')
        seen.update(roots)
    return {'contract':'PDL1_RESTART_V2_EXPLICIT_FRAGMENT_MANIFEST',
            'run_id':run_id,'iteration_ordinal':ordinal,'fragments':items}

def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True)
    for arg in ('output-root','current-dataset','current-tensor-authority','current-state','result'):
        q.add_argument('--'+arg,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    root.relative_to(a.project.resolve()/'runs/pdl1_restart_v2')
    if root==a.project.resolve()/'runs/pdl1_restart_v2':raise ValueError('Private run subdirectory required')
    for path in (a.current_dataset,a.current_tensor_authority,a.current_state,a.result):path.resolve().relative_to(root)
    run=load(root/'RUN.json');state=load(a.current_state);authority=load(a.current_tensor_authority)
    if authority.get('contract')!='PDL1_RESTART_V2_FRAGMENT_AUTHORITY' or authority.get('status')!='PASS':
        raise ValueError('Fresh fragment authority not available; do not reuse legacy tensors')
    if authority['source_dataset_sha256']!=hashlib.sha256(a.current_dataset.read_bytes()).hexdigest():
        raise ValueError('Dataset/fragment authority differs')
    ordinal=state['iteration_ordinal'];previous_path=root/'manifests'/f'{ordinal-1:02d}.json'
    previous=load(previous_path) if ordinal>1 else None
    manifest=assemble_inventory(root,run,state,authority['fragment'],previous)
    destination=root/'manifests'/f'{ordinal:02d}.json'
    if destination.exists() and load(destination)!=manifest:raise ValueError('Existing manifest differs')
    atomic(destination,manifest)
    report={'status':'PASS','manifest':str(destination),'pair_count':ordinal,
            'legacy_replay_count':0,'training_executed':False}
    atomic(a.result,report);print(json.dumps(report))

if __name__=='__main__':main()
