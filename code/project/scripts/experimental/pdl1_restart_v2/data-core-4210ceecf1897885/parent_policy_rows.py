"""Strict Policy-only construction from bound evidence, Visits and group credit."""
import copy
import hashlib
import json
import math
from parent_visits import recover

AA='ACDEFGHIKLMNPQRSTVWY'
def digest(v):
    return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(',',':'),allow_nan=False).encode()).hexdigest()

def construct(plan, credit, search):
    if credit['source_plan_sha256']!=plan['plan_sha256']:
        raise ValueError('Credit belongs to another plan')
    if digest({k:v for k,v in plan.items() if k!='plan_sha256'})!=plan['plan_sha256']:
        raise ValueError('Plan content differs')
    if digest({k:v for k,v in credit.items() if k!='dataset_sha256'})!=credit['dataset_sha256']:
        raise ValueError('Credit content differs')
    credits={g['source_group_sha256']:g for g in credit['groups']}
    if len(credits)!=len(credit['groups']) or set(credits)!={g['group_sha256'] for g in plan['groups']}:
        raise ValueError('Credit group inventory differs')
    rows=[]
    for group in plan['groups']:
        evidence=[e for e in search['internal_node_evidence']['records'] if
                  str(e['root_id'])==str(group['root_id']) and str(e['node_id'])==str(group['node_id']) and
                  e['recoverable_state_sha256']==group['state_sha256']]
        if len(evidence)!=1:raise ValueError('Parent evidence is not unique')
        e=evidence[0]
        if digest(e['recoverable_state'])!=group['state_sha256']:raise ValueError('Parent state hash differs')
        result=recover(e,search['tree_snapshots'])
        targets=copy.deepcopy(result['policy_target'])
        by_action={(x['position'],x['amino_acid']):x for x in targets}
        cg=credits[group['group_sha256']]
        planned={(x['position'],x['amino_acid']) for x in group['actions']}
        if len(cg['actions'])!=len(planned) or {(x['position'],x['amino_acid']) for x in cg['actions']}!=planned:
            raise ValueError('Credit action inventory differs')
        for target in targets:
            target['amino_acid_index']=AA.index(target['amino_acid'])
            target['reward_advantage']=0.0
            target['counterfactual_measured']=False
        for action in cg['actions']:
            key=(action['position'],action['amino_acid']);target=by_action.get(key)
            if target is None or target['visit_count']<=0:raise ValueError('Credit action has no actual Visit support')
            adv=float(action['reward_advantage'])
            if not math.isfinite(adv) or abs(adv)>2:raise ValueError('Invalid advantage')
            target.update(reward_advantage=adv,counterfactual_measured=True,
                          counterfactual_outcome_type=action.get('counterfactual_outcome_type'))
        identity={'contract':'PDL1_PARENT_POLICY_SAMPLE_V2','task_id':e['task_id'],
                  'root_id':group['root_id'],'node_id':group['node_id'],
                  'state_sha256':group['state_sha256'],'plan_sha256':plan['plan_sha256'],
                  'credit_sha256':credit['dataset_sha256'],'snapshot':result['snapshot_fingerprint']}
        rows.append({**identity,'training_sample_id':digest(identity),'supervision_mode':'POLICY_ONLY',
                     'policy_target':targets,'parent_state':result['parent_state'],
                     'input_fingerprint':e['input_fingerprint'],
                     'packing_feature_fingerprint':e['packing_feature_fingerprint'],
                     'counterfactual_credit_applied':True,
                     'counterfactual_credit_informative':any(abs(x['reward_advantage'])>1e-12 for x in targets)})
    return rows
