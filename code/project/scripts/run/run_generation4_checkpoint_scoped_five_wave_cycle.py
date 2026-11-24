#!/usr/bin/env python3
from __future__ import annotations
import argparse,hashlib,json,os,subprocess,sys,tempfile
from pathlib import Path
from foldbindrl.runtime.generation4_checkpoint_scoped_cycle_wave_authority import advance

def load(path):return json.loads(Path(path).read_text())
def atomic(path,doc):
    path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def file_sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def gpu_preflight(gpu):
    minimum=int(os.environ.get('MIN_FREE_MIB','11000'))
    q=subprocess.run(['nvidia-smi','-i',str(gpu),'--query-gpu=memory.free','--format=csv,noheader,nounits'],capture_output=True,text=True,check=True)
    free=int(q.stdout.strip())
    apps=subprocess.run(['nvidia-smi','-i',str(gpu),'--query-compute-apps=pid,process_name,used_memory','--format=csv,noheader,nounits'],capture_output=True,text=True,check=True)
    if free<minimum:raise RuntimeError(f'PRECOMPUTE_GUARD: GPU{gpu} free memory {free} MiB below {minimum} MiB')
    return {'physical_gpu_id':gpu,'free_mib':free,'minimum_free_mib':minimum,'concurrent_compute_processes_allowed':True,'compute_processes':[x for x in apps.stdout.splitlines() if x.strip()]}
def wave_preflight(authority_path,ledger_path,wave,checkpoint_sha):
    authority_path=Path(authority_path);ledger_path=Path(ledger_path)
    if not authority_path.is_file() or file_sha(authority_path)!=authority_path.stem:raise RuntimeError('PRECOMPUTE_GUARD: Wave authority content identity mismatch')
    if not ledger_path.is_file() or file_sha(ledger_path)!=ledger_path.stem:raise RuntimeError('PRECOMPUTE_GUARD: search ledger content identity mismatch')
    authority=load(authority_path);ledger=load(ledger_path);tasks=authority.get('tasks',[])
    if authority.get('status')!='PASS' or int(authority.get('cycle_wave_index',-1))!=wave or str(authority.get('active_checkpoint_sha256'))!=checkpoint_sha:raise RuntimeError('PRECOMPUTE_GUARD: Wave authority identity differs')
    if len(tasks)!=32 or len({str(x.get('tree_id')) for x in tasks})!=32 or len({str(x.get('root_id')) for x in tasks})!=32:raise RuntimeError('PRECOMPUTE_GUARD: Wave authority task cardinality differs')
    restored={str(x.get('tree_id')) for x in tasks if x.get('previous_rewarded_snapshot_required') is True};fresh={str(x.get('tree_id')) for x in tasks if x.get('activation_mode')=='INITIALIZE_TREE_FROM_FRESH_ROOT'}
    if restored|fresh!={str(x.get('tree_id')) for x in tasks} or restored&fresh:raise RuntimeError('PRECOMPUTE_GUARD: restored/fresh task partition differs')
    if str(ledger.get('cycle_id'))!=str(authority.get('cycle_id')) or str(ledger.get('checkpoint_sha256'))!=checkpoint_sha or int(ledger.get('next_cycle_wave_index',-1))!=wave or int(ledger.get('completed_cycle_wave_index',-2))+1!=wave:raise RuntimeError('PRECOMPUTE_GUARD: search ledger transition differs')
    if set(map(str,ledger.get('restored_tree_ids',[])))!=restored or set(map(str,ledger.get('fresh_tree_ids',[])))!=fresh:raise RuntimeError('PRECOMPUTE_GUARD: search ledger tree partition differs')
    return {'status':'PASS','wave_index':wave,'authority':str(authority_path),'authority_sha256':authority_path.stem,'search_ledger':str(ledger_path),'search_ledger_sha256':ledger_path.stem,'restored_tree_count':len(restored),'fresh_tree_count':len(fresh),'dynamic_reclassification_verified':True}
def snapshots(doc):
    raw=doc.get('output_snapshots_by_tree',{})
    return {str(k):str(v.get('artifact_sha256')) if isinstance(v,dict) else str(v) for k,v in raw.items()}
def metric(project,fingerprint):
    d=load(project/'cache/generation4_resumable_puct_tree_snapshots'/(fingerprint+'.json'));nodes=d.get('nodes',[]);root=next((x for x in nodes if str(x.get('node_id'))==str(d.get('root_node_id'))),{})
    visit=root.get('visit_count',root.get('visits',d.get('root_visit_count')))
    return len(nodes),float(visit) if isinstance(visit,(int,float)) and not isinstance(visit,bool) else None
def terminal_sequences(search):
    out=set()
    for row in search.get('terminal_requests',[]):
        if not isinstance(row,dict):continue
        value=row.get('terminal_sequence',row.get('sequence',row.get('binder_sequence')))
        if isinstance(value,str):out.add(value)
    return out
def validate_continuity(project,run_root,wave,previous_manifest,seen,authority_path):
    search=load(run_root/'01_search.json');atomic_result=load(run_root/'14_atomic_write.json');current=snapshots(atomic_result)
    if len(current)!=32:raise RuntimeError(f'Wave{wave} complete snapshot cardinality differs: {len(current)}')
    requests=terminal_sequences(search);novel=requests-seen
    report={'wave_index':wave,'snapshot_count':len(current),'terminal_unique_sequence_count':len(requests),'novel_terminal_sequence_count':len(novel),'restored_tree_count':0,'replacement_tree_count':0,'replacement_lineage_verified_count':0,'positive_root_visit_delta_count':0,'positive_node_count_delta_count':0,'fresh_replacement_node_growth_count':0}
    if wave>0:
        previous=snapshots(load(Path(previous_manifest['atomic_write'])));authority=load(authority_path)
        tasks=authority.get('tasks',[]);replacements=authority.get('tree_replacements',[])
        restored={str(x['tree_id']) for x in tasks if x.get('previous_rewarded_snapshot_required') is True}
        replacement_by_new={str(x['new_tree_id']):x for x in replacements}
        expected=restored|set(replacement_by_new)
        if expected!=set(current) or len(expected)!=32:raise RuntimeError(f'Wave{wave} mixed tree identity continuity differs')
        if not restored.issubset(previous):raise RuntimeError(f'Wave{wave} restored tree missing from previous snapshots')
        task_by_tree={str(x['tree_id']):x for x in tasks}
        for tree_id in restored:
            old_nodes,old_visit=metric(project,previous[tree_id]);new_nodes,new_visit=metric(project,current[tree_id])
            if old_visit is not None and new_visit is not None and new_visit>old_visit:report['positive_root_visit_delta_count']+=1
            if new_nodes>old_nodes:report['positive_node_count_delta_count']+=1
        for new_tree_id,row in replacement_by_new.items():
            old_tree_id=str(row['old_tree_id']);task=task_by_tree.get(new_tree_id,{});lineage=task.get('replacement_lineage',{})
            if old_tree_id not in previous or str(row.get('new_tree_id'))!=new_tree_id or str(lineage.get('replaced_tree_id',lineage.get('old_tree_id','')))!=old_tree_id or str(task.get('tree_id',''))!=new_tree_id or str(lineage.get('replaced_root_id',''))!=str(row.get('old_root_id','')) or str(task.get('root_id',''))!=str(row.get('new_root_id','')) or str(lineage.get('replaced_snapshot_sha256',''))!=str(row.get('snapshot_sha256','')):raise RuntimeError(f'Wave{wave} replacement lineage differs: {new_tree_id}')
            nodes,_=metric(project,current[new_tree_id]);report['replacement_lineage_verified_count']+=1
            if nodes>1:report['fresh_replacement_node_growth_count']+=1
        report['restored_tree_count']=len(restored);report['replacement_tree_count']=len(replacement_by_new)
        if report['positive_root_visit_delta_count']!=len(restored):raise RuntimeError(f'Wave{wave} restored visit continuity failed: '+json.dumps(report,sort_keys=True))
        if report['replacement_lineage_verified_count']!=len(replacement_by_new):raise RuntimeError(f'Wave{wave} replacement lineage incomplete')
        if report['positive_node_count_delta_count']+report['fresh_replacement_node_growth_count']==0:raise RuntimeError(f'Wave{wave} expanded no new tree nodes: '+json.dumps(report,sort_keys=True))
        if not novel:raise RuntimeError(f'Wave{wave} produced no novel terminal sequence: '+json.dumps(report,sort_keys=True))
    return report,requests
def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--cycle-id',required=True);q.add_argument('--wave0-authority',type=Path,required=True);q.add_argument('--bootstrap-coverage',type=Path,required=True);q.add_argument('--checkpoint',type=Path,required=True);q.add_argument('--native-feature',type=Path,required=True);q.add_argument('--historical-training-view',type=Path,required=True);q.add_argument('--lineage-authority',type=Path,required=True);q.add_argument('--state',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,default=3);a=q.parse_args()
    p=a.project.resolve();py=sys.executable;checkpoint_sha=a.checkpoint.stem
    state={'contract':'generation4-five-wave-plus-rl-cycle-state-v1','status':'RUNNING','cycle_id':a.cycle_id,'checkpoint_sha256':checkpoint_sha,'completed_cycle_waves':[],'wave_results':{},'training_completed':False,'promotion_completed':False,'continuity_contract':'generation4-cycle-wave-continuity-novelty-gate-v2'}
    if a.state.is_file():state=load(a.state)
    if state.get('cycle_id')!=a.cycle_id or state.get('checkpoint_sha256')!=checkpoint_sha:raise RuntimeError('Cycle state identity or fixed checkpoint differs')
    if state.get('status')=='CONTINUITY_AUDIT_FAILED':raise RuntimeError('failed Cycle is quarantined; launch a versioned repair attempt')
    authority=a.wave0_authority;coverage=a.bootstrap_coverage;search_ledger=a.bootstrap_coverage;terminal_ledger=None;seen=set();previous_manifest=None
    for wave in range(5):
        key=str(wave);run_root=p/'runs/generation4_checkpoint_scoped_cycles'/a.cycle_id/(f'wave{wave:04d}')
        if wave in state['completed_cycle_waves']:
            prior=load(state['wave_results'][key]);recorded_authority=Path(prior['authority']);report,requests=validate_continuity(p,run_root,wave,previous_manifest,seen,recorded_authority);seen|=requests;previous_manifest=prior;authority=recorded_authority;coverage=Path(prior['next_coverage_ledger']);continue
        if wave>0:
            prior=load(state['wave_results'][str(wave-1)]);previous_authority=Path(prior['authority']);previous_atomic=Path(prior['atomic_write']);advanced=advance(p,previous_authority=previous_authority,previous_atomic_result=previous_atomic,next_cycle_wave_index=wave);authority=Path(advanced['authority']);search_ledger=Path(advanced['search_ledger']);coverage=Path(prior['next_coverage_ledger']);terminal_ledger=Path(prior['search'])
        guard={'contract':'generation4-cycle-wave-precompute-guard-v1','status':'PASS','cycle_id':a.cycle_id,'wave_index':wave,'gpu':gpu_preflight(a.physical_gpu_id),'concurrent_gpu_processes_allowed':True}
        if wave>0:guard['handoff']=wave_preflight(authority,search_ledger,wave,checkpoint_sha)
        atomic(run_root/'00_precompute_guard.json',guard)
        result_path=run_root/'full_transaction.complete.json';env={**os.environ,'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id),'PYTHONPATH':str(p/'src')};command=[py,str(p/'scripts/run/run_generation4_checkpoint_scoped_cycle_full_wave.py'),'--project',str(p),'--run-root',str(run_root),'--cycle-id',a.cycle_id,'--cycle-wave-index',str(wave),'--authority',str(authority),'--prior-coverage',str(coverage),'--search-ledger',str(search_ledger),*(['--prior-terminal-ledger',str(terminal_ledger)] if terminal_ledger else []),'--checkpoint',str(a.checkpoint),'--native-feature',str(a.native_feature),'--historical-training-view',str(a.historical_training_view),'--lineage-authority',str(a.lineage_authority),'--physical-gpu-id',str(a.physical_gpu_id)];subprocess.run(command,check=True,env=env);result=load(result_path)
        if result.get('status')!='PASS' or result.get('cycle_id')!=a.cycle_id or int(result.get('cycle_wave_index',-1))!=wave or result.get('checkpoint_sha256')!=checkpoint_sha:raise RuntimeError('full Cycle Wave result differs')
        report,requests=validate_continuity(p,run_root,wave,previous_manifest,seen,authority);manifest={**result,'authority':str(authority),'prior_coverage':str(coverage),'wave_result':str(result_path),'continuity_validation':report};manifest_path=run_root/'cycle_wave.complete.json';atomic(manifest_path,manifest);state['completed_cycle_waves'].append(wave);state['wave_results'][key]=str(manifest_path);atomic(a.state,state);seen|=requests;previous_manifest=manifest
    final=load(state['wave_results']['4']);training=load(final['training_authority'])
    if training.get('status')!='PASS' or training.get('cycle_id')!=a.cycle_id or int(training.get('completed_cycle_wave_index',-1))!=4:raise RuntimeError('five-Wave training authority differs')
    qualification={'contract':'generation4-checkpoint-scoped-cycle-training-qualification-v1','status':'PASS','cycle_id':a.cycle_id,'checkpoint_sha256':checkpoint_sha,'completed_cycle_waves':[0,1,2,3,4],'training_authority':final['training_authority'],'training_authority_sha256':final['training_authority_sha256'],'training_record_count':int(training['record_count']),'unique_sequence_count':int(training['unique_sequence_count']),'fixed_checkpoint_verified':True,'historical_lineage_preserved':True,'continuity_novelty_verified':True,'training_executed':False,'promotion_executed':False};qualification_path=a.state.with_name('cycle_training.qualification.json');atomic(qualification_path,qualification);state['status']='DATA_COLLECTION_PASS';state['training_qualification']=str(qualification_path);state['training_authority']=final['training_authority'];atomic(a.state,state);print(json.dumps(state,sort_keys=True))
if __name__=='__main__':main()
