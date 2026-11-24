"""Formal37 complexes, isolated outputs, original frozen Boltz configuration."""
import os
import hashlib
import json
from pathlib import Path
import sys
import subprocess
import tempfile
import tarfile

M=Path('/public/ldx/x_proj/FoldBindRL_next')
P=M/'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
G=Path(os.environ['EXPANSION_ROOT'])/'gate'
def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def write(p,d):p.write_text(json.dumps(d,indent=2)+'\n')
def asset(rel):return P/rel if (P/rel).is_file() else M/rel
def main():
    sys.dont_write_bytecode=True;sys.path.insert(0,str(P/'src'))
    from foldbindrl.context.generalized_multi_scaffold import canonical
    from foldbindrl.terminal.structure_reward import complex_cache_key
    from foldbindrl.input.structure_loader import StructureLoader
    from Bio.Data.PDBData import protein_letters_3to1
    path=G/'attempt_gate_results.json'
    if sha(path)!=load(Path(os.environ['EXPANSION_ROOT'])/'gate_pins.json')['attempt_gate_results.json']:raise ValueError('Gate data changed')
    rows=[r for r in load(path) if r['monomer_gate']['gate_status']=='PASS']
    unique_count=len({r['sequence'] for r in rows})
    if unique_count==0:raise ValueError('No passing monomers; no Boltz tasks')
    config_path=asset('configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json')
    if sha(config_path)!='f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15':raise ValueError('Config drift')
    cfg=load(config_path);metric_path=asset(cfg['artifacts']['metric_source_workplan'])
    if sha(metric_path)!=metric_path.stem:raise ValueError('Metric hash mismatch')
    metric=load(metric_path);c=metric['config']
    fp=hashlib.sha256(canonical({'contract':'boltz2-complex-cli-config-v1','model_version':c['boltz_model_version'],
         'recycling_steps':int(c['boltz_recycling_steps']),'sampling_steps':int(c['boltz_sampling_steps']),
         'diffusion_samples':int(c['boltz_diffusion_samples']),'msa_policy':'LOCAL_OR_PRECOMPUTED_ONLY_NO_REMOTE_SERVER'})).hexdigest()
    if fp!=metric['boltz_config_fingerprint'] or metric['target_id']!='pdl1_generic_v1':raise ValueError('Frozen Boltz config differs')
    manifest=load(asset(cfg['artifacts']['target_manifest']));normal=manifest['normalized_receptor']
    receptor=asset(str(Path('resources')/normal['path']))
    if sha(receptor)!=normal['sha256']:raise ValueError('Receptor drift')
    chain=StructureLoader().load(receptor).first_model[normal['chain_id']]
    receptor_seq=''.join(protein_letters_3to1[r.resname.strip().upper()] for r in chain if not str(r.id[0]).strip())
    if not receptor_seq:raise ValueError('Empty receptor')
    tasks=[]
    for seq in sorted({r['sequence'] for r in rows}):
        selected=[r for r in rows if r['sequence']==seq]
        key=complex_cache_key(receptor_sha256=normal['sha256'],binder_sequence=seq,provider_id=c['boltz_provider_id'],model_version=c['boltz_model_version'],config_fingerprint=fp)
        tasks.append({'task_id':key,'request_cache_key':key,'root_ids':sorted({r['monomer_gate']['root_id'] for r in selected}),
          'attempt_ids':[r['root_id']+':'+r['model']+':'+str(r['attempt_index']) for r in selected],
          'receptor_resource':{'path':str(receptor),'sha256':normal['sha256'],'source_chain_id':normal['chain_id'],'boltz_chain_id':'A','sequence':receptor_seq,'sequence_length':len(receptor_seq)},
          'binder_resource':{'boltz_chain_id':'B','sequence':seq,'sequence_length':len(seq)},
          'provider_id':c['boltz_provider_id'],'model_version':c['boltz_model_version'],'config_fingerprint':fp,
          'recycling_steps':int(c['boltz_recycling_steps']),'sampling_steps':int(c['boltz_sampling_steps']),'diffusion_samples':int(c['boltz_diffusion_samples'])})
    runner=P/'scripts/run/run_boltz2_complex_workplan.py'
    if sha(runner)!='0ed43b5bf00ce0a57b5fde6b5d2e323a6fd3e77700ae13041ac78074d52b2136':raise ValueError('Boltz runner drift')
    shared=P/'scripts/shared-assets-yjg5ky93';exe=shared/'boltz'
    for p,h in [(exe,'f20621539e70696d0ed89e93adb1f83c02f08da84652bc33738b419ca415c0b4'),(shared/'boltz_readonly.py','d687b4748b9304157748805b3b75d868a1de2bf85035d5686e8fc6146e1d1c1a')]:
        if sha(p)!=h:raise ValueError('Read-only asset wrapper differs')
    binding=load(shared/'binding.json')
    if binding['cache']!=cfg['boltz_cache'] or binding['entry']!=cfg['boltz_executable']:raise ValueError('Wrapper binding differs')
    work=Path(os.environ['EXPANSION_ROOT'])/'complex';work.mkdir(parents=True,exist_ok=True);print('OUTPUT='+str(work),flush=True)
    wp={'contract':'boltz2-complex-execution-workplan-v1','adapter_contract':'POLICY_FORMAL37_COMPLEX_V1','target_id':'pdl1_generic_v1',
        'task_count':unique_count,'tasks':tasks,'mcts_backup_count':0,'rl_replay_record_count':0,'source_policy_gate_sha256':sha(path),'metric_source_workplan_sha256':sha(metric_path)}
    payload=canonical(wp);wp_path=work/(hashlib.sha256(payload).hexdigest()+'.json');wp_path.write_bytes(payload)
    write(work/'attempt_mapping.json',rows);write(work/'PROGRESS.json',{'status':'RUNNING','stage':'BOLTZ_FORMAL37_309'})
    env=dict(os.environ);env.update(CUDA_VISIBLE_DEVICES='1',PYTHONPATH=str(P/'src'),PYTHONDONTWRITEBYTECODE='1')
    try:
        with (work/'boltz.stdout').open('w') as stdout,(work/'boltz.stderr').open('w') as stderr:
            subprocess.run([sys.executable,'-B',str(runner),'--project-root',str(work/'project'),'--workplan',str(wp_path),
                '--boltz-python',cfg['boltz_python'],'--boltz-executable',str(exe),'--boltz-cache',cfg['boltz_cache'],
                '--work-root',str(work/'boltz_work'),'--physical-gpu-id','1','--task-limit','0','--timeout',str(cfg['boltz2']['timeout_seconds']),'--write'],env=env,stdout=stdout,stderr=stderr,check=True)
        receipt=json.loads((work/'boltz.stdout').read_text().strip().splitlines()[-1])
        if receipt.get('status')!='PASS' or receipt.get('verified_record_count')!=unique_count:raise ValueError('Boltz receipt failed')
        report={'status':'FORMAL37_COMPLEX_PREDICTION_COMPLETE','work':str(work),'boltz':receipt,'unique_sequences':unique_count,'mapped_attempts':len(rows),'total_attempts':6216,'global_joint_packing_verified':False,
                'gpu':1,'training_started':False,'test_generation_started':False,'remaining':['INTERFACE_VALIDITY_AND_REWARD_EVALUATION']}
        write(work/'report.json',report);write(work/'PROGRESS.json',{'status':'PASS'})
    except Exception as e:write(work/'PROGRESS.json',{'status':'FAILED','error':str(e)});raise
    archive=work/'GPU1_POLICY_VALUE_FORMAL37_COMPLEX_RESULT.tar.gz'
    with tarfile.open(archive,'w:gz') as t:
        for p in sorted(work.rglob('*')):
            if p.is_file() and p!=archive:t.add(p,arcname=str(p.relative_to(work)))
    print(json.dumps(report,indent=2));print('ARCHIVE='+str(archive))
if __name__=='__main__':main()

