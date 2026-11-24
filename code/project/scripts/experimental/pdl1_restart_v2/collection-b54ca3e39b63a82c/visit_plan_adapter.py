"""Original plan CLI, but real final child Visits and private outputs."""
import argparse
import json
import os
from pathlib import Path
import tempfile
from build_visit_bound_plan import build

def atomic(path,doc):
    path.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=path.parent,prefix='.plan-')
    with os.fdopen(fd,'w') as f:json.dump(doc,f,sort_keys=True);f.write('\n')
    os.replace(tmp,path)

def main():
    from foldbindrl.mcts.counterfactual_branching import build_plan
    from search_input_capture import digest
    q=argparse.ArgumentParser();q.add_argument('--search',type=Path,required=True)
    q.add_argument('--output-root',type=Path,required=True);q.add_argument('--result',type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    a.search.resolve().relative_to(root);a.result.resolve().relative_to(root)
    source=json.loads(a.search.read_text());evidence=source['internal_node_evidence']
    if evidence['record_count']!=len(evidence['records']):raise ValueError('Evidence count differs')
    ref=source['exact_search_inputs'];capture_path=Path(ref['path']).resolve();capture_path.relative_to(root)
    capture=json.loads(capture_path.read_text())
    if capture['artifact_sha256']!=ref['artifact_sha256'] or digest({k:v for k,v in capture.items() if k!='artifact_sha256'})!=ref['artifact_sha256']:
        raise ValueError('Exact input capture changed')
    plan,skips=build(source,build_plan)
    target=root/'cache/visit_bound_plans'/(plan['plan_sha256']+'.json')
    if target.exists() and json.loads(target.read_text())!=plan:raise ValueError('Plan collision')
    atomic(target,plan)
    report={'contract':'generation4-v3-counterfactual-branch-plan-build-v1','status':'PASS',
            'plan':str(target),'plan_sha256':plan['plan_sha256'],'source_search':str(a.search.resolve()),
            'group_count':len(plan['groups']),'branch_count':sum(len(g['branches']) for g in plan['groups']),
            'maximum_states_per_root':1,'maximum_actions_per_state':2,
            'skipped_evidence':skips,'visit_source':'BOUND_SEARCH_FINAL_CHILD_VISITS',
            'output_root_redirected_to_private_run':True,'search_executed':False,'training_executed':False,
            'promotion_executed':False}
    atomic(a.result,report);print(json.dumps(report))

if __name__=='__main__':main()
