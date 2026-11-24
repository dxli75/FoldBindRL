"""Materialize only tensors bound to actual fresh node-record fingerprints."""
import argparse,hashlib,json,os,tempfile
from pathlib import Path
import numpy as np
from search_input_capture import digest
from semantic_fragment_route import ENCODED
def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def atomic(p,d):
    p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.dynamic-')
    with os.fdopen(fd,'w') as f:json.dump(d,f,sort_keys=True,allow_nan=False);f.write('\n')
    os.replace(tmp,p)
def decode(v):
    dt=np.dtype(v['dtype'])
    if dt.kind not in 'biuf':raise ValueError('Unsupported tensor dtype')
    a=np.asarray(v['values'],dtype=dt)
    if list(a.shape)!=v['shape'] or not np.isfinite(a).all():raise ValueError('Invalid tensor contents')
    return a
def bind(data,capture):
    if capture.get('contract')!='PDL1_RESTART_V2_REAL_VALUE_STATE_INPUTS':raise ValueError('Fresh Value capture required')
    if digest({k:v for k,v in capture.items() if k!='artifact_sha256'})!=capture['artifact_sha256']:
        raise ValueError('Capture content differs')
    index={}
    for e in capture['records']:
        n=e['state'];key=(str(e['root_id']),str(e['node_id']),str(n['node_record_fingerprint']))
        if key in index:raise ValueError('Ambiguous node identity')
        index[key]=e
    arrays={};records=[];seen=set()
    for row in data['records']:
        sid=str(row['training_sample_id'])
        if sid in seen:raise ValueError('Duplicate sample ID')
        seen.add(sid)
        key=(str(row['root_id']),str(row['node_id']),str(row['state_snapshot_fingerprint']))
        if key not in index:raise ValueError('Training row absent from fresh node capture: '+sid)
        e=index[key];n=e['state'];sample=e['sample'];base=sample['base'];encoded=base['encoded']
        if digest(sample)!=e['sample_sha256']:raise ValueError('Sample content differs')
        if n['sequence']!=row['current_sequence'] or n['remaining_budget']!=row['remaining_budget'] or n['context_id']!=row['context_id']:
            raise ValueError('Node state differs from training row')
        if base['root_id']!=row['root_id'] or base['context_id']!=row['context_id'] or base['scaffold_id']!=row['scaffold_id']:
            raise ValueError('Captured sample identity differs')
        values={k:decode(encoded[k]) for k in ENCODED}
        for k in ('packing_action_mask','packing_action_features','packing_state_features','proposal_action_mask'):
            values[k]=decode(sample[k])
        if type(sample['packing_features_current']) is not bool:raise ValueError('Packing validity must be Boolean')
        values['packing_features_current']=np.asarray([sample['packing_features_current']],dtype=bool)
        for k,v in values.items():arrays[sid+'__'+k]=v
        records.append(dict(training_sample_id=sid,tensor_root_id=sid,root_id=row['root_id'],
            scaffold_id=base['scaffold_id'],pose_id=base['pose_id'],source_context_id=row['context_id'],
            state_snapshot_fingerprint=row['state_snapshot_fingerprint'],state_node_id=row['node_id'],
            state_sequence=n['sequence'],state_mutation_history=n['mutation_history'],state_remaining_budget=n['remaining_budget'],
            input_fingerprint=encoded['input_fingerprint'],packing_feature_fingerprint=sample['packing_feature_fingerprint'],
            policy_action_view_fingerprint=sample['policy_action_view_fingerprint'],tensor_keys=sorted(values),
            source_tree_snapshot_fingerprint=e['snapshot_fingerprint'],source_task_id=e['task_id']))
    if not records:raise ValueError('Empty dataset')
    return arrays,records
def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--cycle-id',required=True)
    for name in ('dataset','cycle-authority','result'):q.add_argument('--'+name,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    allowed=a.project.resolve()/'runs/pdl1_restart_v2';root.relative_to(allowed)
    if root==allowed:raise ValueError('Dedicated run directory required')
    a.result.resolve().relative_to(root);txn=a.result.resolve().parent
    state=load(txn/'transaction.state.json');run=load(root/'RUN.json');data=load(a.dataset)
    if run.get('contract')!='PDL1_RESTART_V2_RUN_MANIFEST' or state['run_id']!=run['run_id'] or state['iteration_id']!=a.cycle_id:
        raise ValueError('Run binding differs')
    receipt=load(txn/'23_snapshot_dataset.json')
    if receipt.get('status')!='PASS' or Path(receipt['dataset']).resolve()!=a.dataset.resolve() or receipt['dataset_sha256']!=sha(a.dataset):
        raise ValueError('Dataset receipt differs')
    if data.get('contract')!='generation4-single-iteration-structure-only-v4-one-state-one-target-dataset-v1' or data.get('cycle_id')!=a.cycle_id:
        raise ValueError('Dataset cycle differs')
    cycle=load(a.cycle_authority)
    if cycle.get('status')!='PASS' or cycle.get('cycle_id')!=a.cycle_id:raise ValueError('Cycle authority differs')
    window=run['collection_windows'][state['iteration_ordinal']-1]
    if len(window)!=32 or len(set(window))!=32 or {t['root_id'] for t in cycle['tasks']}!=set(window):raise ValueError('Root window differs')
    if any(r['root_id'] not in window for r in data['records']):raise ValueError('Foreign training root')
    sr=load(txn/'train_collection0000/01_search.json');source=Path(sr['cache_path']).resolve();source.relative_to(root)
    search=load(source)
    if sr.get('status')!='PASS' or search.get('cycle_id')!=a.cycle_id:raise ValueError('Search binding differs')
    ref=search['exact_value_state_inputs'];cp=Path(ref['path']).resolve();cp.relative_to(root);capture=load(cp)
    if capture['artifact_sha256']!=ref['artifact_sha256'] or capture['cycle_id']!=a.cycle_id or capture['checkpoint_sha256']!=state['parent_checkpoint_sha256']:
        raise ValueError('Value capture belongs to another search/checkpoint')
    arrays,records=bind(data,capture);dest=root/'cache/dynamic_state_tensors';dest.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=dest,suffix='.npz');os.close(fd);np.savez_compressed(tmp,**arrays)
    th=sha(Path(tmp));archive=dest/(th+'.npz');os.replace(tmp,archive)
    auth=dict(contract='generation4-single-iteration-structure-only-v4-tensor-authority-v1',status='PASS',
        cycle_id=a.cycle_id,cycle_wave_index=0,dataset_sha256=sha(a.dataset),records=records,
        tensor_archive=str(archive),tensor_archive_sha256=th,tensor_root_count=len(records),
        exact_state_history_verified=True,private_search_binding_verified=True,
        source_search_sha256=sha(source),source_value_capture_sha256=capture['artifact_sha256'],training_executed=False)
    raw=json.dumps(auth,sort_keys=True,allow_nan=False)+'\n';ap=dest/(hashlib.sha256(raw.encode()).hexdigest()+'.json');atomic(ap,auth)
    report=dict(status='PASS',tensor_authority=str(ap),tensor_authority_sha256=sha(ap),tensor_archive=str(archive),
        tensor_archive_sha256=th,training_record_count=len(records),training_executed=False)
    atomic(a.result,report);print(json.dumps(report))
if __name__=='__main__':main()
