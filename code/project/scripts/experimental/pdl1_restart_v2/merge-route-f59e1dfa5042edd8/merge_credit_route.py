"""Private transaction merge preserving exact parent Policy observations."""
import argparse, copy, hashlib, json, os, tempfile
from pathlib import Path
from parent_fragment_bridge import build_parent_entries
from search_input_capture import digest

def load(p):return json.loads(p.read_text())
def atomic(p,d):
    p.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.credit-')
    with os.fdopen(fd,'w') as f:json.dump(d,f,sort_keys=True,allow_nan=False);f.write('\n')
    os.replace(tmp,p)

def merge(base,plan,credit,search,capture,cycle,checkpoint):
    if base.get('contract')!='generation4-single-iteration-corrected-semantic-state-replay-v4' or base.get('cycle_id')!=cycle:
        raise ValueError('Base replay contract/cycle differs')
    parents=build_parent_entries(plan,credit,search,capture,cycle,checkpoint)
    rows=copy.deepcopy(base['records'])
    ids=[r['training_sample_id'] for r in rows]+[e['row']['training_sample_id'] for e in parents]
    if len(ids)!=len(set(ids)):raise ValueError('Duplicate training sample identity')
    # Do not attach by root/history alone or collapse equivalent inputs here.
    out=copy.deepcopy(base)
    out.update(contract='PDL1_RESTART_V2_ENRICHED_REPLAY',
        records=rows+[e['row'] for e in parents],record_count=len(ids),
        base_record_count=len(rows),parent_policy_entries=parents,
        parent_policy_count=len(parents),counterfactual_plan_sha256=plan['plan_sha256'],
        counterfactual_credit_dataset_sha256=credit['dataset_sha256'],
        exact_capture_sha256=capture['artifact_sha256'],
        merge_policy='KEEP_BASE_AND_EXACT_PARENT_OBSERVATIONS_NO_STATE_KEY_OVERWRITE')
    return out

def main():
    q=argparse.ArgumentParser()
    for name in ('delayed-dataset','plan','credit-dataset','output-root','result'):
        q.add_argument('--'+name,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    run=load(root/'RUN.json')
    if run.get('contract')!='PDL1_RESTART_V2_RUN_MANIFEST':raise ValueError('Private run manifest required')
    for path in (a.delayed_dataset,a.plan,a.credit_dataset,a.result):path.resolve().relative_to(root)
    txn=a.result.resolve().parent
    state=load(txn/'transaction.state.json')
    if state.get('run_id')!=run['run_id']:raise ValueError('Transaction run differs')
    plan=load(a.plan);plan_report=load(txn/'05cf_branch_plan.json')
    if plan_report.get('status')!='PASS' or plan_report.get('plan_sha256')!=plan['plan_sha256']:
        raise ValueError('Plan receipt differs')
    if Path(plan_report['plan']).resolve()!=a.plan.resolve():raise ValueError('Plan path differs')
    source=Path(plan_report['source_search']).resolve();source.relative_to(root)
    search_report=load(txn/'train_collection0000/01_search.json')
    if search_report.get('status')!='PASS' or Path(search_report['cache_path']).resolve()!=source:
        raise ValueError('Search receipt differs')
    search=load(source)
    capture_path=Path(search['exact_search_inputs']['path']).resolve();capture_path.relative_to(root)
    out=merge(load(a.delayed_dataset),plan,load(a.credit_dataset),search,load(capture_path),
        state['iteration_id'],state['parent_checkpoint_sha256'])
    out['run_id']=run['run_id'];out['iteration_ordinal']=state['iteration_ordinal']
    content_hash=hashlib.sha256((json.dumps(out,sort_keys=True,allow_nan=False)+'\n').encode()).hexdigest()
    destination=root/'cache/enriched_replays'/(content_hash+'.json')
    if destination.exists() and load(destination)!=out:raise ValueError('Existing enriched replay differs')
    atomic(destination,out)
    report={'status':'PASS','contract':'PDL1_RESTART_V2_EXACT_PARENT_CREDIT_MERGE',
        'dataset':str(destination),'dataset_sha256':hashlib.sha256(destination.read_bytes()).hexdigest(),
        'record_count':out['record_count'],'base_record_count':out['base_record_count'],
        'parent_policy_count':out['parent_policy_count'],
        'nonzero_parent_policy_count':sum(e['row']['counterfactual_credit_informative'] for e in out['parent_policy_entries']),
        'training_executed':False,'old_output_root_ignored':True}
    atomic(a.result,report);print(json.dumps(report))
if __name__=='__main__':main()
