"""Policy terminal handoff to existing ESMFold worker; isolated non-test outputs."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
from local_evidence import audit_local

M=Path('/public/ldx/x_proj/FoldBindRL_next')
P=M/'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
B=M/'scripts/experimental/pdl1_policy_only_evaluation/79a45dcda53647eb0e48ab7e89155b77709c04ba73e4dadb5219b76603db9fe4/budget8/8d35d957bc94dd0b24d31d5ec95340d0a76d18306e849996e527ec7610b23650'
SOURCE=Path(os.environ['EXPANSION_ROOT'])/'generation'
ROOT='3642e6404b415ee023d113278ddaeee0460225ef2f84ab69a8e07e51d2dcac0c'
REPORT_SHA='a2f0e36a9a88a98c5ce61a10af9c39cbdcf1d76432d034684c54906992955858'
RUNNER_SHA='2046b59a836b351abe12dc7503e4b59913af98a12d177e011bb1765ccf5d988a'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def load(p):return json.loads(Path(p).read_text())
def write(p,d):p.write_text(json.dumps(d,indent=2)+'\n')

def main():
    sys.dont_write_bytecode=True;sys.path.insert(0,str(P/'src'))
    from foldbindrl.context.generalized_multi_scaffold import canonical
    from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore,esmfold_config_fingerprint
    from foldbindrl.workers.terminal_esmfold import prepare_terminal_esmfold_requests
    helper=Path(__file__).resolve().parent.parent/'gpu0_policy_preflight/review.py'
    spec=importlib.util.spec_from_file_location('handoff_audit',helper);mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
    source=load(SOURCE/'RESULT.json')
    if source['total_attempts']!=6216:raise ValueError('Unexpected expansion inventory')
    eligible_count=source['eligible_attempts']
    protocol_path=B/'sampling_protocol.json'
    if sha(protocol_path)!=B.name:raise ValueError('Protocol drift')
    protocol=load(protocol_path)
    if len(protocol['generation_root_ids'])!=37:raise ValueError('Cohort differs')
    source['attempts']=load(SOURCE/'attempts.json')
    if len(source['attempts'])!=6216:raise ValueError('Attempt count differs')
    report_sha=sha(SOURCE/'attempts.json')
    rows=[];success=[];seen=set()
    for entry in source['attempts']:
        label=entry['model'];index=entry['attempt_index'];rid=entry['root_id'];key=(rid,label,index)
        if rid not in protocol['generation_root_ids']:raise ValueError('Foreign root')
        if key in seen or label not in protocol['models'] or not 8<=index<64:raise ValueError('Invalid attempt inventory')
        seen.add(key);path=SOURCE/rid/f'seed{index:02d}'/(label+'.json')
        if str(path)!=entry['trajectory'] or sha(path)!=entry['trajectory_sha256']:raise ValueError('Trajectory drift')
        r=load(path)
        result=mod.audit_attempt(r)
        if r['checkpoint_sha256']!=protocol['models'][label]['sha256'] or r['model']!=label or r['attempt_index']!=index:
            raise ValueError('Attempt/checkpoint identity differs')
        if r['sequence']!=entry['sequence'] or result['evaluation_eligible']!=entry['evaluation_eligible']:
            raise ValueError('Summary and trajectory differ')
        row={'root_id':rid,**result,'attempt_index':index,'sequence':r['sequence'],'source_trajectory':str(path),'source_sha256':sha(path)}
        rows.append(row)
        if not result['evaluation_eligible']:continue
        row.update(audit_local(r,lambda name:(path.parent/name).read_bytes()))
        for step in row['local_evidence_steps']:
            for evidence in step['evidence']:
                evidence['path']=str(path.parent/evidence['relative_path'])
        row['final_packing_evidence']=row['local_evidence_steps'][-1]['evidence']
        success.append(row)
    if len(success)!=eligible_count or len(seen)!=6216:raise ValueError('Attempt eligibility mismatch')
    unique_count=len({r['sequence'] for r in success})
    runner=P/'scripts/run/run_terminal_workplan_esmfold.py'
    if sha(runner)!=RUNNER_SHA:raise ValueError('ESMFold runner drift')
    config_path=P/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json'
    if sha(config_path)!='f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15':raise ValueError('Evaluation config drift')
    config=load(config_path)
    work=Path(os.environ['EXPANSION_ROOT'])/'monomer';work.mkdir(parents=True,exist_ok=True);print('OUTPUT='+str(work),flush=True)
    private=work/'project';private.mkdir(exist_ok=True);store=ESMFoldRecordStore(private)
    ec={'esmfold_num_recycles':config['esmfold']['num_recycles'],'esmfold_chunk_size':config['esmfold']['chunk_size'],'esmfold_max_tokens_per_batch':config['esmfold']['max_tokens_per_batch']}
    fp=esmfold_config_fingerprint(model_version='esmfold_v1',num_recycles=ec['esmfold_num_recycles'],chunk_size=ec['esmfold_chunk_size'],max_tokens=ec['esmfold_max_tokens_per_batch'])
    requests=[]
    for sequence in sorted({r['sequence'] for r in success}):
        requests.append({'request_cache_key':store.request_key(sequence,fp),'sequence':sequence,'root_ids':sorted({r['root_id'] for r in success if r['sequence']==sequence}),
                         'provider_id':store.provider_id,'model_version':store.model_version,'config_fingerprint':fp})
    for row in success:row['monomer_request_key']=store.request_key(row['sequence'],fp)
    wp={'contract':'packing-bound-structure-terminal-workplan-v1','adapter_contract':'POLICY_VALUE4_FORMAL37_TERMINAL_ESMFOLD_V1',
        'target_id':'pdl1_generic_v1','config':ec,'esmfold_config_fingerprint':fp,'production_terminal_workplan_status':'READY',
        'monomer_prediction_request_count':unique_count,'monomer_requests':requests,'mcts_backup_count':0,'boltz_submission_count':0,
        'source_attempt_report_sha256':report_sha,'generation_method':'POLICY_VALUE4_NO_MCTS','rl_replay_record_count':0}
    payload=canonical(wp);wp_path=work/(hashlib.sha256(payload).hexdigest()+'.json');wp_path.write_bytes(payload)
    prepare_terminal_esmfold_requests(wp,project_root=private)
    write(work/'attempts.json',rows);write(work/'successful_handoff.json',success)
    write(work/'PROGRESS.json',{'status':'RUNNING','stage':'FORMAL37_ESMFOLD','unique_sequences':unique_count,'test_generation_started':False})
    env=dict(os.environ);env.update(CUDA_VISIBLE_DEVICES='1',PYTHONPATH=str(P/'src'),PYTHONDONTWRITEBYTECODE='1',OMP_NUM_THREADS='1',MKL_NUM_THREADS='1')
    argv=[sys.executable,'-B',str(runner),'--project-root',str(private),'--terminal-workplan',str(wp_path),
          '--esm-fold',config['esm_fold'],'--mkdssp',config['mkdssp'],'--work-root',str(work/'esmfold_work'),
          '--physical-gpu-id','1','--request-limit','0','--timeout',str(config['esmfold']['timeout_seconds']),'--write']
    try:
        with (work/'esmfold.stdout').open('w') as stdout,(work/'esmfold.stderr').open('w') as stderr:
            subprocess.run(argv,env=env,stdout=stdout,stderr=stderr,check=True)
        receipt=json.loads((work/'esmfold.stdout').read_text().strip().splitlines()[-1])
        if receipt.get('status')!='PASS' or receipt['verified_record_count']!=unique_count:raise ValueError('ESMFold receipt differs')
        for row in success:
            record=store.load(row['monomer_request_key'])
            if record is None or record['sequence']!=row['sequence']:raise ValueError('Prediction mapping mismatch')
            row['monomer_record']=str(store.record_root/(row['monomer_request_key']+'.json'))
        write(work/'successful_handoff.json',success)
        report={'status':'FORMAL37_POLICY_TO_ESMFOLD_PASS','work':str(work),'esmfold':receipt,
                'packing_evidence_scope':'PER_STEP_LOCAL_SIMULTANEOUS_PACKING','global_joint_packing_verified':False,
                'total_attempts':6216,'packing_rejected_attempts':6216-eligible_count,'eligible_attempts':eligible_count,'unique_predicted_sequences':unique_count,
                'gpu':1,'training_started':False,'test_generation_started':False,'boltz_started':False,
                'remaining':['SCAFFOLD_CONDITIONED_MONOMER_GATE_AND_COMPLEX_EVALUATION','FORMAL_COMPLEX_EVALUATION']}
        write(work/'report.json',report);write(work/'PROGRESS.json',{'status':'PASS','stage':'FORMAL37_MONOMER_COMPLETE'})
    except Exception as e:
        write(work/'PROGRESS.json',{'status':'FAILED','error':str(e)});raise
    archive=work/'GPU1_POLICY_VALUE_FORMAL37_MONOMER_RESULT.tar.gz'
    with tarfile.open(archive,'w:gz') as t:
        for path in sorted(work.rglob('*')):
            if path.is_file() and path!=archive:t.add(path,arcname=str(path.relative_to(work)))
    print(json.dumps(report,indent=2));print('ARCHIVE='+str(archive))

if __name__=='__main__':main()

