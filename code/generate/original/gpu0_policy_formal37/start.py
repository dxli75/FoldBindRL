"""Pinned primary37 Policy generation launcher. No optimizer or evaluator runs."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
from collections import Counter

M=Path('/public/ldx/x_proj/FoldBindRL_next')
B=M/'scripts/experimental/pdl1_policy_only_evaluation/79a45dcda53647eb0e48ab7e89155b77709c04ba73e4dadb5219b76603db9fe4/budget8/8d35d957bc94dd0b24d31d5ec95340d0a76d18306e849996e527ec7610b23650'
WORK=B/'formal37_generation_v1'
HERE=Path(__file__).resolve().parent
def load(p): return json.loads(p.read_text())
def validate_design_mask(path,root):
    doc=load(path)
    def fingerprint(value):
        return hashlib.sha256(json.dumps(value,sort_keys=True,separators=(',',':')).encode()).hexdigest()
    body={k:v for k,v in doc.items() if k!='artifact_sha256'}
    if doc.get('artifact_sha256')!=path.stem or fingerprint(body)!=path.stem:
        raise ValueError('Design mask semantic fingerprint differs: '+str(path))
    if doc.get('contract')!='geometry-bound-design-position-mask-collection-v1' or doc.get('target_id')!='pdl1_generic_v1':
        raise ValueError('Design mask contract/target differs')
    rows=[r for r in doc['records'] if r['context_id']==root['source_context_id']]
    if len(rows)!=1: raise ValueError('Design mask context not unique')
    row=rows[0]
    if fingerprint({k:v for k,v in row.items() if k!='mask_fingerprint'})!=row['mask_fingerprint']:
        raise ValueError('Design mask row fingerprint differs')
    if row['scaffold_id']!=root['scaffold_id'] or row['sequence_length']!=len(root['initial_sequence']):
        raise ValueError('Design mask root binding differs')
    return doc
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for chunk in iter(lambda:f.read(4194304),b''): h.update(chunk)
    return h.hexdigest()
def write(p,d):
    temp=p.with_suffix(p.suffix+'.tmp');temp.write_text(json.dumps(d,indent=2,allow_nan=False)+'\n');os.replace(temp,p)
def adapter():
    p=HERE.parent/'gpu0_policy_real_smoke/run.py'
    spec=importlib.util.spec_from_file_location('formal_adapter',p)
    mod=importlib.util.module_from_spec(spec);sys.modules[spec.name]=mod;spec.loader.exec_module(mod);mod.B=B
    return mod
def preflight():
    a=adapter();protocol=load(B/'sampling_protocol.json')
    if sha(B/'sampling_protocol.json')!=B.name: raise ValueError('Sampling protocol changed')
    cohort=Path(protocol['cohort'])
    if sha(cohort)!=protocol['cohort_sha256']: raise ValueError('Cohort changed')
    c=load(cohort);ids=protocol['generation_root_ids']
    if (len(ids)!=37 or len(set(ids))!=37 or ids!=c['generation_root_ids'] or ids!=c['evaluation_root_ids']
        or len(set(c['root_scaffold_mapping'].values()))!=14 or protocol['total_attempts']!=888
        or protocol['attempts_per_root_per_model']!=8 or set(protocol['models'])!={'initial','round05','round10'}):
        raise ValueError('Formal inventory differs')
    if protocol['temperature']!=1 or protocol['top_k'] is not None or protocol['top_p'] is not None:
        raise ValueError('Sampling rules changed')
    for key in ('value_guidance','mcts','reward_guided_selection','replacement_attempts','partial_sequence_after_rejection_is_candidate'):
        if protocol[key] is not False: raise ValueError('Forbidden generation feature: '+key)
    if protocol['models']!=c['models']: raise ValueError('Checkpoint binding differs')
    for entry in protocol['models'].values():
        if sha(Path(entry['path']))!=entry['sha256']: raise ValueError('Checkpoint changed')
    for name,h in protocol['sampling_source_sha256'].items():
        if Path(name).name!=name or sha(B/name)!=h: raise ValueError('Sampler drift')
    sampler=a.module(B/'policy_sampling.py','preflight_sampler')
    if any(protocol['paired_seeds'][r]!=[sampler.paired_seed(r,i) for i in range(8)] for r in ids):
        raise ValueError('Seed binding differs')
    split=Path(c['source_split']);port=Path(c['portfolio'])
    if sha(split)!=c['source_split_file_sha256'] or sha(port)!=c['portfolio_sha256']: raise ValueError('Source inventory drift')
    sm={r['root_id']:r for r in load(split)['roots']};pm={r['root_id']:r for r in load(port)['roots']}
    for rid in ids:
        r=pm[rid]
        if sm[rid]['split']!='LOCKED_TEST' or r['scaffold_static_id']!=c['root_scaffold_mapping'][rid]: raise ValueError('Root split mismatch')
        if r['root_tier']!='TIER_B_UNVERIFIED_QUERYABLE': raise ValueError('Unsupported initial packing tier: '+rid)
        mask=a.asset('cache/geometry_bound_design_position_masks/'+r['geometry_design_mask_sha256']+'.json')
        validate_design_mask(mask,r)
    if sha(a.T/'trajectory_protocol.json')!=a.T.name: raise ValueError('Termination protocol drift')
    config=a.asset('configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json')
    if sha(config)!='f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15': raise ValueError('Config drift')
    # Pin shared implementation and data files before any formal sampling.
    sources={str(p):sha(p) for p in (HERE/'start.py',HERE.parent/'gpu0_policy_real_smoke/run.py')}
    evaluator=a.P/'src/foldbindrl/terminal/production_terminal_evaluator.py'
    if sha(evaluator)!='fde3639e63bb473cacf7fdeb970936ef74019a7b51c57b6404709028e8fc9d3c': raise ValueError('Frozen Reward implementation changed')
    manifest={'contract':'POLICY_PRIMARY37_GENERATION_V1','protocol_sha256':B.name,'cohort_sha256':protocol['cohort_sha256'],
        'root_ids':ids,'models':protocol['models'],'total_attempts':888,'source_files':sources,
        'stage_scope':'GENERATION_ONLY_EVALUATION_PENDING','gpu':1,'historical_test_use':'UNKNOWN_USER_REPORTED',
        'packing_rejection':'END_ATTEMPT_FAILURE','interrupted_attempt_policy':'REEXECUTE_SAME_ATTEMPT_AND_SEED_IF_NO_COMMITTED_RESULT',
        'frozen_evaluation':{'reward_source_sha256':sha(evaluator),'reward_metric_config_fingerprint':'807c16cf781643d7aca7e06a02d355757691c7e9a4a5bbaf31356d82954809ed',
            'geometry_config_fingerprint':'f36117846042c490653f45517cd94f2adeea9521d45da7870f38a4eda496fa2a',
            'validity_config_fingerprint':'c9cbd4c19102f6d9f7890fbe1201e4b2bc877b079fb6e8b5f8be7934f39204f0',
            'chemistry_config_fingerprint':'653b4f2ca094f6b8c35b4a336bda4dd65efeb9e63ff2ae6e53e506a7864cf941',
            'evaluation_must_reuse_frozen_smoke_rules':True,'generation_outputs_must_not_select_or_tune_evaluator':True}}
    return a,protocol,manifest

if __name__=='__main__':raise SystemExit('Use the bundle top-level start.py only')

