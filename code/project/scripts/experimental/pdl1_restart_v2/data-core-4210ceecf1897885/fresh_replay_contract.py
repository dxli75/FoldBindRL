"""Explicit new-run fragment inventory; no globbing of historical replay."""
import copy
import math
from search_input_capture import digest

HELDOUT = ('HHH_bc_14026','HHH_ems_00334','HHH_ems_01688',
           'HHH_ems_02374','HHH_ems_03688','HHH_ems_04467')

def assemble(run_id, fragments):
    if not run_id or not 1 <= len(fragments) <= 10:
        raise ValueError('Explicit new run and one to ten ordered fragments required')
    rows=[]; samples={}; seen_roots=set(); cf_targets={}; input_splits={}
    for ordinal, fragment in enumerate(fragments, 1):
        if fragment['contract']!='PDL1_RESTART_V2_FRESH_FRAGMENT' or fragment['run_id']!=run_id:
            raise ValueError('Historical or foreign fragment refused')
        if fragment['iteration_ordinal']!=ordinal:raise ValueError('Non-contiguous iteration inventory')
        roots=fragment['collection_root_ids']
        if len(roots)!=32 or len(set(roots))!=32 or seen_roots.intersection(roots):
            raise ValueError('Collection roots must be 32 new identities per round')
        seen_roots.update(roots)
        if digest({k:v for k,v in fragment.items() if k!='artifact_sha256'})!=fragment['artifact_sha256']:
            raise ValueError('Fragment content differs')
        if not fragment['records']:raise ValueError('Empty replay fragment')
        for entry in fragment['records']:
            row=copy.deepcopy(entry['row']); sample=entry['sample']
            if digest(sample)!=entry['sample_sha256']:raise ValueError('Sample content differs')
            base=sample['base'];sid=base['scaffold_id']; key=row['training_sample_id']
            if not sid or row['scaffold_id']!=sid or row['root_id']!=base['root_id']:
                raise ValueError('Row/sample identity differs')
            if key in samples:raise ValueError('Duplicate observation identity')
            mode=row.get('supervision_mode')
            if mode=='POLICY_ONLY':
                if row.get('value_target') is not None or row.get('failure_stage') is not None:
                    raise ValueError('Fabricated parent Value/failure supervision')
                if not row.get('policy_target'):raise ValueError('Policy-only row has no target')
            elif mode in ('POLICY_AND_VALUE','VALUE_ONLY'):
                value=row.get('value_target')
                if isinstance(value,bool) or not isinstance(value,(float,int)) or not math.isfinite(value):
                    raise ValueError('Reliable Value label missing')
                if not row.get('failure_stage'):raise ValueError('Failure label missing')
            else:raise ValueError('Explicit supervision mode required')
            targets=row.get('policy_target') or []
            coordinates=set(); probability=0.
            for action in targets:
                coord=(action['position'],action['amino_acid_index'])
                if coord in coordinates:raise ValueError('Duplicate target action')
                coordinates.add(coord)
                prob=action['visit_probability'];adv=action.get('reward_advantage',0.)
                if not math.isfinite(prob) or prob<0 or not math.isfinite(adv) or abs(adv)>2:
                    raise ValueError('Invalid Policy label')
                probability+=prob
            if targets and abs(probability-1)>1e-6:raise ValueError('Visit mass is not normalized')
            # Compare numerical model input, not provenance fingerprints.
            encoded={k:v for k,v in base['encoded'].items() if k!='input_fingerprint'}
            view={k:v for k,v in sample.items() if k!='base' and not k.endswith('fingerprint')}
            input_id=digest({'encoded':encoded,'packing':view})
            split='validation' if sid in HELDOUT else 'train'
            if input_id in input_splits and input_splits[input_id]!=split:
                raise ValueError('Same model input crosses heldout boundary')
            input_splits[input_id]=split
            if row.get('counterfactual_credit_applied'):
                signature=digest(sorted([(x['position'],x['amino_acid_index'],x['visit_probability'],
                    x.get('reward_advantage',0.),x.get('counterfactual_measured',False)) for x in targets]))
                if input_id in cf_targets and cf_targets[input_id]!=signature:
                    raise ValueError('Conflicting counterfactual labels require explicit resolution')
                cf_targets[input_id]=signature
                row['counterfactual_credit_informative']=any(abs(x.get('reward_advantage',0.))>1e-12 for x in targets)
            row['model_input_content_sha256']=input_id
            rows.append(row);samples[key]=copy.deepcopy(entry)
    train=[r for r in rows if r['scaffold_id'] not in HELDOUT]
    validation=[r for r in rows if r['scaffold_id'] in HELDOUT]
    if not train or not validation:raise ValueError('Empty scaffold split')
    return rows,samples,train,validation
