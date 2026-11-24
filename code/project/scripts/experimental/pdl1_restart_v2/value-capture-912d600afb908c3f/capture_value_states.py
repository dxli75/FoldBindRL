"""Persist final real tree states separately from actual inference captures."""
import copy,json,os,tempfile
from pathlib import Path
from search_input_capture import normalize,digest

def collect(trees,initial_samples,result,encoder,cycle,checkpoint):
    snapshots=result['tree_snapshots'];records=[]
    by_task={str(t.task['task_id']):t for t in trees}
    if len(by_task)!=len(trees):raise ValueError('Duplicate tree task')
    for snapshot in snapshots:
        tree=by_task[str(snapshot['task_id'])]
        if str(tree.task['root_id'])!=str(snapshot['root_id']):raise ValueError('Snapshot root differs')
        live={str(n.node_id):n for n in tree.nodes.values()}
        for state in snapshot['nodes']:
            node=live[str(state['node_id'])]
            for key in ('sequence','remaining_budget','mutation_history','context_id'):
                if normalize(getattr(node,key))!=normalize(state[key]):raise ValueError('Snapshot state differs: '+key)
            sample=encoder.encode(initial_sample=initial_samples[str(tree.task['root_id'])],
                parent_sequence=str(tree.root_record['parent_sequence']),context=tree.context,
                node=copy.deepcopy(node),initial_budget=int(tree.root_record['initial_mcts_state']['initial_budget']))
            if sample is None:raise ValueError('Value state omitted')
            payload=normalize(sample)
            records.append(dict(task_id=str(snapshot['task_id']),root_id=str(snapshot['root_id']),
                node_id=str(node.node_id),snapshot_fingerprint=snapshot['snapshot_fingerprint'],
                state=normalize(state),sample=payload,sample_sha256=digest(payload),
                provenance='POST_SEARCH_EXACT_STATE_ENCODING_NOT_INFERENCE'))
    if not records:raise ValueError('No Value states captured')
    body=dict(contract='PDL1_RESTART_V2_REAL_VALUE_STATE_INPUTS',cycle_id=cycle,
        checkpoint_sha256=checkpoint,records=records,inference_capture_replaced=False)
    body['artifact_sha256']=digest(body);return body

def persist_value_states(trees,initial_samples,result,output,cycle,checkpoint):
    from value_state_encoder import ValueStateEncoder
    body=collect(trees,initial_samples,result,ValueStateEncoder(on_demand_mode=True),cycle,checkpoint)
    path=Path(output).resolve().parent/'value_state_inputs'/(body['artifact_sha256']+'.json')
    path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        if json.loads(path.read_text())!=body:raise ValueError('Value capture collision')
    else:
        fd,tmp=tempfile.mkstemp(dir=path.parent,prefix='.value-')
        with os.fdopen(fd,'w') as f:json.dump(body,f,sort_keys=True,allow_nan=False);f.write('\n')
        os.replace(tmp,path)
    return {**result,'exact_value_state_inputs':dict(path=str(path),artifact_sha256=body['artifact_sha256'],record_count=len(body['records']))}
