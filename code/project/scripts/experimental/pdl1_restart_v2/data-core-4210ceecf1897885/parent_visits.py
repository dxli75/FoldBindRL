"""Recover final child-visit targets from an exactly bound search snapshot."""
import copy

def recover(evidence, snapshots):
    found=[s for s in snapshots if str(s.get('task_id'))==str(evidence['task_id']) and str(s.get('root_id'))==str(evidence['root_id'])]
    if len(found)!=1:raise ValueError('Expected one task/root snapshot, got '+str(len(found)))
    snap=found[0];nodes=snap['nodes'];parents=[n for n in nodes if n['node_id']==evidence['node_id']]
    if len(parents)!=1:raise ValueError('Parent node absent or duplicated')
    parent=parents[0]
    for k,v in evidence['recoverable_state'].items():
        if parent.get(k)!=v:raise ValueError('Parent state differs: '+k)
    targets=[];seen=set()
    for child in nodes:
        if child.get('parent_node_id')!=parent['node_id']:continue
        action=child['action_from_parent'];key=(int(action['position']),str(action['amino_acid']))
        if key in seen:raise ValueError('Duplicate child action')
        seen.add(key);n=child['visits']
        if isinstance(n,bool) or not isinstance(n,int) or n<0:raise ValueError('Invalid visits')
        targets.append({'position':key[0],'amino_acid':key[1],'visit_count':n,'child_node_id':child['node_id']})
    total=sum(x['visit_count'] for x in targets)
    if total<=0:raise ValueError('No child Visit mass; prior fallback prohibited')
    for x in targets:x['visit_probability']=x['visit_count']/total
    return {'parent_state':copy.deepcopy(evidence['recoverable_state']),
            'snapshot_fingerprint':snap['snapshot_fingerprint'],'policy_target':targets,
            'visit_source':'BOUND_SEARCH_FINAL_CHILD_VISITS','child_visit_total':total}
