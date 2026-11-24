"""Frozen V4 numeric reward adapter; no synthetic anchor/search provenance."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile

P=Path('/public/ldx/x_proj/FoldBindRL_next/scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project')
SOURCE=Path(os.environ['EXPANSION_ROOT'])/'interface'
GATE=Path(os.environ['EXPANSION_ROOT'])/'gate/attempt_gate_results.json'
TRAJ=Path('/tmp/a_x/GPU1_POLICY_VALUE_SUCCESS8_lxtfdxq2')
def load(p): return json.loads(p.read_text())
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def check(p,h):
    if sha(p)!=h: raise ValueError('Input changed: '+str(p))
def write(p,d): p.write_text(json.dumps(d,indent=2,allow_nan=False)+'\n')
def identity(r): return (r['root_id'],r['model'],int(r['attempt_index']))

def score(row,cfg,geometric):
    if row['validity']['validity_status']!='PASS': raise ValueError('Not validity passing')
    g,c=row['geometry'],row['chemistry']
    components={'target_patch_coverage':g['target_patch_coverage'], 'patch_specificity':g['patch_specificity'],
                'interface_contact_quality':c['chemical_support_fraction']}
    complex_reward=geometric(components,cfg.complex_weights,cfg.numerical_epsilon)
    sequence_reward=c['target_patch_chemical_coverage']
    reward=geometric({'complex_interaction_reward':complex_reward,'sequence_interface_reward':sequence_reward},
        {'complex_interaction_reward':cfg.complex_interaction_reward_weight,'sequence_interface_reward':cfg.sequence_interface_reward_weight},cfg.numerical_epsilon)
    return {'components':components,'complex_interaction_reward':complex_reward,'sequence_interface_reward':sequence_reward,
            'terminal_reward':reward,'value_scale':2*reward-1,'metric_config_fingerprint':cfg.fingerprint,
            'anchor_diagnostics':'NOT_MEASURED_NOT_REQUIRED_BY_V4_SCORE','score_is_affinity':False}

def execute(out):
    evaluator=P/'src/foldbindrl/terminal/production_terminal_evaluator.py'
    check(evaluator,'fde3639e63bb473cacf7fdeb970936ef74019a7b51c57b6404709028e8fc9d3c')
    sys.path.insert(0,str(P/'src'))
    from foldbindrl.terminal.production_terminal_evaluator import ProductionTerminalMetricConfig, _geometric, evaluate_passing_complex
    cfg=ProductionTerminalMetricConfig(); cfg.validate()
    # Synthetic differential test ONLY: anchor fixtures never enter real evidence or outputs.
    for a in (0.,.2,1.):
        for b in (0.,.7,1.):
            test={'runtime_request_key':'x'*64,'validity':{'validity_status':'PASS'},
                  'geometry':{'target_patch_coverage':a,'patch_specificity':b},
                  'chemistry':{'chemical_support_fraction':b,'target_patch_chemical_coverage':a}}
            value=score(test,cfg,_geometric)['terminal_reward']
            for anchor in (0.,1.):
                original=evaluate_passing_complex(runtime_request_key='x'*64,
                    validity={'runtime_request_key':'x'*64,'validity_status':'PASS'},
                    interface={'runtime_request_key':'x'*64,'geometry':test['geometry']},
                    chemistry={'runtime_request_key':'x'*64,'chemistry':test['chemistry']},
                    anchor_realization={'runtime_request_key':'x'*64,'weighted_anchor_realization':anchor},config=cfg)
                if abs(original['terminal_reward']-value)>1e-12: raise ValueError('V4 numeric parity failed')
    pins=load(Path(os.environ['EXPANSION_ROOT'])/'interface_pins.json')
    for n,h in pins.items(): check(SOURCE/n,h)
    check(GATE,load(Path(os.environ['EXPANSION_ROOT'])/'gate_pins.json')['attempt_gate_results.json'])
    gates=load(GATE); evaluated=load(SOURCE/'attempt_results.json')
    gm={identity(r):r for r in gates}; em={identity(r):r for r in evaluated}
    if len(gm)!=len(gates) or len(em)!=len(evaluated): raise ValueError('Duplicate or missing attempt mapping')
    records=[]
    inventory_path=GATE.parent/'all_attempts.json'
    check(inventory_path,load(Path(os.environ['EXPANSION_ROOT'])/'gate_pins.json')['all_attempts.json'])
    inventory=load(inventory_path)
    if len(inventory)!=6216 or len({identity(x) for x in inventory})!=6216:raise ValueError('Inventory mismatch')
    for item in inventory:
        key=identity(item);rid,model,i=key
        path=Path(item['source_trajectory']);check(path,item['source_sha256']);t=load(path)
        if t['model']!=model or t['attempt_index']!=i or t['sequence']!=item['sequence']:raise ValueError('Trajectory identity differs')
        r={'root_id':rid,'model':model,'attempt_index':i,'sequence':t['sequence'],'trajectory_sha256':sha(path),
           'generation_status':t['status'],'terminal_reward':None,'reward_status':'NO_TERMINAL_CANDIDATE',
           'accepted_mutations':t['accepted_mutations']}
        if t['status']=='PACKING_REJECTED':
            if key in gm or key in em: raise ValueError('Rejected attempt salvaged')
        elif item['evaluation_eligible']:
            g=gm[key]
            if g['source_sha256']!=sha(path) or g['sequence']!=t['sequence']: raise ValueError('Trajectory/gate mismatch')
            if g['monomer_gate']['gate_status']!='PASS':
                if key in em: raise ValueError('Failed monomer evaluated')
                r.update(reward_status='FAIL_MONOMER_GATE',terminal_reward=0.)
            else:
                e=em[key]
                if e['source_sha256']!=sha(path) or e['sequence']!=t['sequence']: raise ValueError('Evaluation mapping mismatch')
                row=e['complex_evaluation']
                if row['validity']['validity_status']!='PASS': r.update(reward_status='FAIL_COMPLEX_VALIDITY',terminal_reward=0.)
                else:
                    metrics=score(row,cfg,_geometric)
                    r.update(reward_status='PASS_REWARD_READY',terminal_reward=metrics['terminal_reward'],metrics=metrics)
        elif t['status']=='NO_LEGAL_ACTION' and t['accepted_mutations']==0:
            if key in gm or key in em:raise ValueError('Empty attempt evaluated')
        else: raise ValueError('Unexpected trajectory status: '+t['status'])
        records.append(r)
    summary={}
    for model in ('initial','round05','round10'):
        subset=[r for r in records if r['model']==model]
        summary[model]={'attempts':len(subset),'packing_rejected':sum(r['generation_status']=='PACKING_REJECTED' for r in subset),
            'monomer_failed':sum(r['reward_status']=='FAIL_MONOMER_GATE' for r in subset),
            'validity_pass_attempts':sum(r['reward_status']=='PASS_REWARD_READY' for r in subset),
            'scored_terminal_rewards':[r['terminal_reward'] for r in subset if r['terminal_reward'] is not None]}
    write(out/'attempt_rewards.json',records)
    report={'status':'FORMAL37_FROZEN_V4_REWARD_COMPLETE','total_attempts':len(records),'by_model':summary,
        'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE',
        'metric_config_fingerprint':cfg.fingerprint,'source_evaluator_sha256':sha(evaluator),'input_pins':pins,
        'synthetic_parity_cases':18,'gpu_used':False,'training_started':False,'test_generation_started':False,
        'predictions_reexecuted':False,'remaining':['PAIRED_ROOT_AND_SCAFFOLD_GROUPED_STATISTICAL_ANALYSIS'],
        'limitations':['Descriptive results only; paired grouped inference remains pending',
            'Packing failures have no terminal reward; retained in all-attempt denominator, not imputed as physical measurements',
            'Anchor diagnostics not measured; V4 score excludes anchor',
            'Historical test use remains unknown; global joint packing not verified']}
    write(out/'report.json',report); return report

if __name__=='__main__':
    sys.dont_write_bytecode=True; os.environ['CUDA_VISIBLE_DEVICES']=''
    out=Path(os.environ['EXPANSION_ROOT'])/'reward';out.mkdir(parents=True,exist_ok=True); print('OUTPUT='+str(out),flush=True)
    try:
        report=execute(out); write(out/'PROGRESS.json',{'status':'PASS'})
    except Exception as exc:
        write(out/'PROGRESS.json',{'status':'FAILED','error':str(exc)}); raise
    archive=out/'GPU1_POLICY_VALUE_FORMAL37_REWARD_RESULT.tar.gz'
    with tarfile.open(archive,'w:gz') as tar:
        for p in sorted(out.glob('*.json')): tar.add(p,arcname=p.name)
    print(json.dumps(report,indent=2)); print('ARCHIVE='+str(archive))
