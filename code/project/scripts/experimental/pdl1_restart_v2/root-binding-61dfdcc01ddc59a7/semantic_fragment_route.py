"""Bind private verified state arrays and exact parent samples into fresh replay."""
import argparse,copy,hashlib,json,os,tempfile
from pathlib import Path
from search_input_capture import digest
from root_identity_binding import bind_roots

ENCODED=('binder_features','binder_coordinates','target_anchor_features','target_anchor_coordinates',
 'interaction_opportunity','legal_action_mask','state_action_mask','pose_features','state_features',
 'binder_valid_mask','target_anchor_valid_mask')
AA='ACDEFGHIKLMNPQRSTVWY'
def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def atomic(p,d):
    p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.fragment-')
    with os.fdopen(fd,'w') as f:json.dump(d,f,sort_keys=True,allow_nan=False);f.write('\n')
    os.replace(tmp,p)
def semantic(record):
    return dict(root_id=str(record['root_id']),source_context_id=str(record['source_context_id']),
        sequence=str(record['state_sequence']),mutation_history=record['state_mutation_history'],
        remaining_budget=int(record['state_remaining_budget']))
def packed_array(array):
    import numpy as np
    a=np.asarray(array)
    if a.dtype.kind not in 'biuf' or not np.isfinite(a).all():raise ValueError('Nonfinite or unsupported tensor')
    return dict(dtype=a.dtype.str,shape=list(a.shape),values=a.tolist())
def sample_for(record,archive):
    prefix=str(record['training_sample_id'])+'__'
    encoded={k:packed_array(archive[prefix+k]) for k in ENCODED}
    encoded['input_fingerprint']=record['input_fingerprint']
    sample={'base':dict(root_id=record['root_id'],context_id=record['source_context_id'],
        scaffold_id=record['scaffold_id'],pose_id=record['pose_id'],encoded=encoded)}
    for key in ('packing_action_mask','packing_action_features','packing_state_features','proposal_action_mask'):
        sample[key]=packed_array(archive[prefix+key])
    current=packed_array(archive[prefix+'packing_features_current'])
    if current['shape']!=[1] or current['dtype']!='|b1':raise ValueError('Packing validity flag differs')
    sample.update(packing_features_current=bool(current['values'][0]),
        packing_feature_fingerprint=record['packing_feature_fingerprint'],
        policy_action_view_fingerprint=record['policy_action_view_fingerprint'])
    return sample
def build_entries(data,authority,archive):
    if data.get('contract')!='PDL1_RESTART_V2_ENRICHED_REPLAY':raise ValueError('Fresh enriched replay required')
    if authority.get('exact_state_history_verified') is not True or authority.get('private_search_binding_verified') is not True:
        raise ValueError('Corrected private state tensors required; legacy tensors refused')
    index={}
    for record in authority['records']:index.setdefault(digest(semantic(record)),[]).append(record)
    parents=data['parent_policy_entries'];n=data['base_record_count']
    if len(data['records'])!=n+len(parents) or data['records'][n:]!=[e['row'] for e in parents]:
        raise ValueError('Parent observation inventory differs')
    entries=[]
    for source in data['records'][:n]:
        row=copy.deepcopy(source);members=index.get(digest(row['semantic_state']),[])
        if not members:raise ValueError('Semantic state has no verified tensor')
        samples=[sample_for(m,archive) for m in members]
        if len({digest(s) for s in samples})!=1:raise ValueError('Equivalent state has conflicting tensors')
        sample=samples[0];base=sample['base']
        if row['root_id']!=base['root_id'] or row.get('scaffold_id',base['scaffold_id'])!=base['scaffold_id']:
            raise ValueError('Value row identity differs')
        if row.get('failure_stage') not in ('PASS','MONOMER_FAIL','COMPLEX_FAIL'):raise ValueError('Missing failure label')
        value=row.get('value_target')
        import math
        if isinstance(value,bool) or not isinstance(value,(float,int)) or not math.isfinite(value):raise ValueError('Missing Value label')
        row.update(scaffold_id=base['scaffold_id'],pose_id=base['pose_id'],
            supervision_mode='POLICY_AND_VALUE' if row.get('policy_target') else 'VALUE_ONLY')
        for action in row.get('policy_target') or []:
            aa=AA.index(action['amino_acid'])
            if action.get('amino_acid_index',aa)!=aa:raise ValueError('Action coordinate differs')
            action['amino_acid_index']=aa
            if action['visit_probability']>0:
                pos=action['position']
                for mask in (base['encoded']['legal_action_mask'],base['encoded']['state_action_mask'],sample['proposal_action_mask']):
                    if type(pos) is not int or not 0<=pos<mask['shape'][0] or not mask['values'][pos][aa]:
                        raise ValueError('Positive Policy mass outside tensor mask')
        entries.append(dict(row=row,sample=sample,sample_sha256=digest(sample)))
    for entry in parents:
        if digest(entry['sample'])!=entry['sample_sha256']:raise ValueError('Parent tensor hash differs')
        row=entry['row']
        if row.get('supervision_mode')!='POLICY_ONLY' or row.get('value_target') is not None or row.get('failure_stage') is not None:
            raise ValueError('Parent acquired fake Value/failure label')
        entries.append(copy.deepcopy(entry))
    if len(entries)!=data['record_count'] or len({e['row']['training_sample_id'] for e in entries})!=len(entries):
        raise ValueError('Observation count or identity differs')
    return entries
def main():
    import numpy as np
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True)
    q.add_argument('--cycle-id',required=True)
    for name in ('dataset','cycle-authority','result'):q.add_argument('--'+name,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    allowed=a.project.resolve()/'runs/pdl1_restart_v2';root.relative_to(allowed)
    if root==allowed:raise ValueError('Private run child required')
    for path in (a.dataset,a.result):path.resolve().relative_to(root)
    run=load(root/'RUN.json');state=load(a.result.parent/'transaction.state.json');data=load(a.dataset)
    if run.get('contract')!='PDL1_RESTART_V2_RUN_MANIFEST' or run.get('iteration_count')!=10:
        raise ValueError('Ten-round run manifest required')
    if data.get('iteration_ordinal')!=state['iteration_ordinal'] or not 1<=state['iteration_ordinal']<=10:
        raise ValueError('Iteration binding differs')
    if state['run_id']!=run['run_id'] or data['run_id']!=run['run_id'] or state['iteration_id']!=a.cycle_id or data['cycle_id']!=a.cycle_id:
        raise ValueError('Run/cycle differs')
    cycle=load(a.cycle_authority)
    if cycle.get('status')!='PASS' or cycle.get('cycle_id')!=a.cycle_id:raise ValueError('Collection authority differs')
    window=run['collection_windows'][state['iteration_ordinal']-1]
    runtime_to_source=bind_roots(window,cycle['tasks'],a.cycle_id)
    source=Path(data['source_snapshot_tensor_authority']).resolve();source.relative_to(root)
    receipt=load(a.result.parent/'24_snapshot_tensors.json')
    if receipt.get('status')!='PASS' or Path(receipt['tensor_authority']).resolve()!=source or receipt['tensor_authority_sha256']!=sha(source):
        raise ValueError('State tensor receipt differs')
    authority=load(source)
    if authority.get('status')!='PASS' or authority.get('cycle_id')!=a.cycle_id:raise ValueError('State tensor authority differs')
    archive_path=Path(authority['tensor_archive']).resolve();archive_path.relative_to(root)
    if sha(archive_path)!=authority['tensor_archive_sha256']:raise ValueError('Tensor archive changed')
    with np.load(archive_path,allow_pickle=False) as archive:entries=build_entries(data,authority,archive)
    if any(e['row']['root_id'] not in runtime_to_source for e in entries):raise ValueError('Foreign root in fragment')
    fragment=dict(contract='PDL1_RESTART_V2_FRESH_FRAGMENT',run_id=run['run_id'],
        iteration_ordinal=state['iteration_ordinal'],iteration_id=state['iteration_id'],
        parent_checkpoint_sha256=state['parent_checkpoint_sha256'],collection_root_ids=window,
        source_dataset_sha256=sha(a.dataset),source_tensor_authority_sha256=sha(source),
        runtime_to_source_root_ids=runtime_to_source,records=entries)
    fragment['artifact_sha256']=digest(fragment)
    path=root/'fragments'/(fragment['artifact_sha256']+'.json')
    if path.exists() and load(path)!=fragment:raise ValueError('Fragment collision')
    atomic(path,fragment)
    auth=dict(contract='PDL1_RESTART_V2_FRAGMENT_AUTHORITY',status='PASS',source_dataset_sha256=sha(a.dataset),
        fragment=dict(path=str(path),artifact_sha256=fragment['artifact_sha256'],
            parent_checkpoint_sha256=state['parent_checkpoint_sha256'],iteration_id=state['iteration_id']))
    target=root/'fragment_authorities'/(digest(auth)+'.json');atomic(target,auth)
    report=dict(status='PASS',tensor_authority=str(target),training_record_count=len(entries),
        parent_policy_count=len(data['parent_policy_entries']),training_executed=False)
    atomic(a.result,report);print(json.dumps(report))
if __name__=='__main__':main()
