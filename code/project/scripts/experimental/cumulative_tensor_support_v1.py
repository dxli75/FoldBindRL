#!/usr/bin/env python3
import importlib.util, json
from pathlib import Path

def _module(path):
    spec=importlib.util.spec_from_file_location('base_tensor_support',path)
    m=importlib.util.module_from_spec(spec); spec.loader.exec_module(m); return m

def prepare(dataset_path, authority_path):
    manifest=json.loads(Path(dataset_path).read_text())
    project=Path(manifest['project'])
    base=_module(project/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py')
    records=[]; samples={}; digests={}; conflicts={}; authorities=[]
    for round_index,pair in enumerate(manifest['pairs']):
        dataset,authority,part_samples,part_digests,part_conflicts=base.prepare(Path(pair['dataset']),Path(pair['tensor_authority']))
        authorities.append(authority)
        prefix=f'r{round_index}:'
        for row in dataset['records']:
            old=str(row['training_sample_id']); new=prefix+old; item=dict(row); item['training_sample_id']=new
            records.append(item); samples[new]=part_samples[old]; digests[new]=part_digests[old]
        conflicts.update({prefix+k:v for k,v in part_conflicts.items()})
    dataset={'contract':'generation4-cumulative-corrected-semantic-state-replay-v4','reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE','records':records}
    authority={'contract':'generation4-cumulative-corrected-semantic-state-tensor-authority-v4','source_authority_count':len(authorities)}
    return dataset,authority,samples,digests,conflicts

def collapse_model_input_equivalence(rows,samples,digests):
    # Same cross-round semantic aggregation as the production support module.
    base_groups={}
    for row in rows: base_groups.setdefault(digests[str(row['training_sample_id'])],[]).append(row)
    collapsed=[]; collapsed_samples={}
    for digest,members in sorted(base_groups.items()):
        rep=sorted(members,key=lambda x:str(x['training_sample_id']))[0]; rid=str(rep['training_sample_id'])
        policy={}
        for row in members:
            for item in row.get('policy_target') or []:
                key=(int(item['position']),int(item['amino_acid_index'])); policy[key]=policy.get(key,0.0)+float(item['visit_probability'])/len(members)
        total=sum(policy.values()); out=dict(rep)
        out.update({'training_sample_id':digest,'model_input_equivalence_id':digest,'source_semantic_state_ids':sorted(str(x['training_sample_id']) for x in members),'source_semantic_state_count':len(members),'value_target':sum(float(x['value_target']) for x in members)/len(members),'policy_target':[{'position':k[0],'amino_acid_index':k[1],'visit_probability':v/total} for k,v in sorted(policy.items())] if total else []})
        collapsed.append(out); collapsed_samples[digest]=samples[rid]
    return collapsed,collapsed_samples

def collate_packing_policy_value_inputs(items):
    # Resolve collator from the installed production support without retaining state.
    from foldbindrl.model.packing_aware_policy_value import collate_packing_policy_value_inputs as collate
    return collate(items)
