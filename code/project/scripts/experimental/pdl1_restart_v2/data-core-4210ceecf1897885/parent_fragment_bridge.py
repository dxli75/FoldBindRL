"""Bind newly collected parent Policy rows to the exact captured search sample.

The caller provides fresh Value observations separately. This bridge does not
manufacture a Value target or import an old compiled training snapshot.
"""
import copy
from parent_policy_rows import construct
from search_input_capture import digest

def build_parent_entries(plan, credit, search, capture, cycle_id, checkpoint_sha256):
    if capture.get('contract')!='PDL1_RESTART_V2_EXACT_SEARCH_INPUTS':
        raise ValueError('Fresh exact-input capture required')
    if capture['run_id']!=cycle_id or capture['checkpoint_sha256']!=checkpoint_sha256:
        raise ValueError('Capture belongs to another cycle/checkpoint')
    if digest({k:v for k,v in capture.items() if k!='artifact_sha256'})!=capture['artifact_sha256']:
        raise ValueError('Capture content differs')
    reference=search['exact_search_inputs']
    if reference['artifact_sha256']!=capture['artifact_sha256']:
        raise ValueError('Search/capture binding differs')
    by_key={}
    for entry in capture['records']:
        key=(entry['task_id'],entry['root_id'],entry['node_id'])
        if key in by_key:raise ValueError('Duplicate captured parent identity')
        if digest(entry['sample'])!=entry['sample_sha256']:raise ValueError('Captured sample altered')
        by_key[key]=entry
    entries=[]
    for row in construct(plan,credit,search):
        key=(row['task_id'],row['root_id'],row['node_id'])
        entry=by_key[key];sample=entry['sample'];base=sample['base']
        if base['root_id']!=row['root_id'] or base['context_id']!=row['parent_state']['context_id']:
            raise ValueError('Parent sample root/context differs')
        if base['encoded']['input_fingerprint']!=row['input_fingerprint']:
            raise ValueError('Parent input fingerprint differs')
        if sample['packing_feature_fingerprint']!=row['packing_feature_fingerprint']:
            raise ValueError('Parent packing fingerprint differs')
        evidence=[e for e in search['internal_node_evidence']['records']
                  if (e['task_id'],e['root_id'],e['node_id'])==key]
        if len(evidence)!=1 or evidence[0]['policy_action_view_fingerprint']!=sample['policy_action_view_fingerprint']:
            raise ValueError('Parent action view differs')
        # Only true Visit mass requires an enabled action. Zero-Visit records
        # carry no loss mass, and may legitimately be masked.
        masks=[base['encoded']['legal_action_mask'],base['encoded']['state_action_mask']]
        proposal=sample.get('proposal_action_mask')
        masks.append(proposal if proposal is not None else sample['packing_action_mask'])
        for action in row['policy_target']:
            if action['visit_probability']<=0:continue
            pos=action['position'];aa=action['amino_acid_index']
            for mask in masks:
                if len(mask['shape'])!=2 or pos<0 or aa<0 or pos>=mask['shape'][0] or aa>=mask['shape'][1]:
                    raise ValueError('Policy coordinate outside captured mask')
                if not mask['values'][pos][aa]:raise ValueError('Positive Visit mass outside captured mask')
        row.update(scaffold_id=base['scaffold_id'],pose_id=base['pose_id'],
                   context_id=base['context_id'],capture_sha256=capture['artifact_sha256'])
        entries.append({'row':row,'sample':copy.deepcopy(sample),'sample_sha256':entry['sample_sha256']})
    if len(entries)!=len(plan['groups']):raise ValueError('Parent group lost in fragment bridge')
    return entries
