"""Build an isolated corrected branch plan; no search/training or installation."""
import argparse, copy, hashlib, importlib.util, json, sys
from collections import Counter
from pathlib import Path
from parent_visits import recover

def build(search, build_plan):
    records=[];skips=Counter()
    for evidence in search['internal_node_evidence']['records']:
        try: recovered=recover(evidence,search['tree_snapshots'])
        except ValueError as e:
            if str(e)=='No child Visit mass; prior fallback prohibited':
                skips['NO_CHILD_VISITS']+=1;continue
            raise
        visits={(x['position'],x['amino_acid']):x for x in recovered['policy_target']}
        row=copy.deepcopy(evidence)
        for proposal in row['proposals']:
            key=(int(proposal['position']),str(proposal['amino_acid']))
            observed=visits.get(key)
            if proposal.get('accepted_into_tree') and observed is None:
                raise ValueError('Accepted proposal absent from final tree')
            proposal['visit_probability']=observed['visit_probability'] if observed else 0.
            if not observed or observed['visit_count']<=0:proposal['accepted_into_tree']=False
        if sum(bool(x.get('accepted_into_tree')) for x in row['proposals'])<2:
            skips['FEWER_THAN_TWO_VISITED_ACTIONS']+=1;continue
        row['node_visit_count']=recovered['child_visit_total']
        records.append(row)
    plan=build_plan(records,maximum_states_per_root=1,maximum_actions_per_state=2,threshold=.25)
    return plan,dict(skips)

def main():
    ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True)
    ap.add_argument('--search',type=Path,required=True);ap.add_argument('--output',type=Path,required=True)
    a=ap.parse_args();a.output.mkdir(parents=True,exist_ok=False)
    source=a.project/'src/foldbindrl/mcts/counterfactual_branching.py'
    spec=importlib.util.spec_from_file_location('branching',source);module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
    search=json.loads(a.search.read_text());plan,skips=build(search,module.build_plan)
    report={'status':'PASS','scope':'ISOLATED_PLAN_ONLY','training_started':False,'search_started':False,
            'group_count':len(plan['groups']),'branch_count':sum(len(x['branches']) for x in plan['groups']),
            'skipped_evidence':skips,'source_sha256':hashlib.sha256(source.read_bytes()).hexdigest(),
            'search_file_sha256':hashlib.sha256(a.search.read_bytes()).hexdigest(),
            'limitations':['No guarantee of 32 eligible groups','Not integrated into 10-round runtime',
                           'Old counterfactual outcome labels must not be attached to a changed plan']}
    (a.output/'plan.json').write_text(json.dumps(plan,indent=2))
    (a.output/'report.json').write_text(json.dumps(report,indent=2));print(json.dumps(report))
if __name__=='__main__':main()
