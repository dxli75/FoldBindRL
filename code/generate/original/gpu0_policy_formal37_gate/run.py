import os
"""Frozen scaffold-conditioned gate; no prediction, training or source writes."""
import os
os.environ.update(CUDA_VISIBLE_DEVICES='',PYTHONDONTWRITEBYTECODE='1',OMP_NUM_THREADS='1',OPENBLAS_NUM_THREADS='1')
import hashlib,json,sys,tarfile,tempfile,importlib.util
from pathlib import Path
from dataclasses import asdict
from collections import Counter
M=Path('/public/ldx/x_proj/FoldBindRL_next')
P=M/'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
SOURCE=Path(os.environ['EXPANSION_ROOT'])/'monomer'
def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def write(p,d):p.write_text(json.dumps(d,indent=2,allow_nan=False)+'\n')
def asset(rel):
    p=P/rel
    return p if p.is_file() else M/rel
def main():
    sys.dont_write_bytecode=True;sys.path.insert(0,str(P/'src'))
    from foldbindrl.input.structure_loader import StructureLoader
    from foldbindrl.terminal.monomer_metrics import align_candidate_to_reference,core_contact_retention,helix_continuity,eligible_helix_count,severe_heavy_atom_clash_count
    from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config,monomer_gate_failures
    from foldbindrl.terminal.structure_reward import MonomerGateMetrics
    from foldbindrl.topology import HHHAdapter
    from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore
    helper=P/'scripts/data/evaluate_mcts_portfolio_monomer_gate.py'
    if sha(helper)!='82ccfcc41a3225cab3e48261f3903766085465956ad80892d8466e1b2cf63605':raise ValueError('Gate helper drift')
    spec=importlib.util.spec_from_file_location('gate_helper',helper);h=importlib.util.module_from_spec(spec);spec.loader.exec_module(h)
    pins=load(Path(os.environ['EXPANSION_ROOT'])/'monomer_pins.json')
    for name,digest in pins.items():
        if sha(SOURCE/name)!=digest:raise ValueError('Source drift: '+name)
    report=load(SOURCE/'report.json');rows=load(SOURCE/'successful_handoff.json');attempts=load(SOURCE/'attempts.json')
    if report['status']!='FORMAL37_POLICY_TO_ESMFOLD_PASS' or len(rows)!=report['eligible_attempts'] or len(attempts)!=6216:raise ValueError('Inventory differs')
    config_path=asset('configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json')
    if sha(config_path)!='f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15':raise ValueError('Config drift')
    config=load(config_path);metric_path=asset(config['artifacts']['metric_source_workplan'])
    if sha(metric_path)!=metric_path.stem:raise ValueError('Metric source drift')
    metric_source=load(metric_path)
    if metric_source['target_id']!='pdl1_generic_v1':raise ValueError('Wrong target')
    gate_config=frozen_monomer_config(metric_source)
    ctxs=load(asset(config['artifacts']['context']))
    store=ESMFoldRecordStore(SOURCE/'project');loader=StructureLoader();adapter=HHHAdapter()
    run=load(Path(report['esmfold']['cache_path']));wp=load(SOURCE/(run['terminal_workplan_sha256']+'.json'))
    if {r['monomer_request_key'] for r in rows}!=set(run['request_cache_keys']):raise ValueError('Prediction coverage differs')
    results={};refs={}
    for row in rows:
        rid=row['root_id'];key=row['monomer_request_key'];seq=row['sequence'];identity=(rid,key)
        if identity in results:continue
        trajectory_path=Path(row['source_trajectory'])
        if sha(trajectory_path)!=row['source_sha256']:raise ValueError('Trajectory drift')
        trajectory=load(trajectory_path);req=trajectory['trajectory'][0]['request']
        ctx=next(c for c in ctxs['contexts'] if c['context_id']==req['context_id'])
        static=next(s for s in ctxs['scaffolds'] if s['scaffold_static_id']==ctx['scaffold_static_id'])
        if ctx['scaffold_id']!=req['scaffold_id'] or ctx['pose_id']!=req['pose_id']:raise ValueError('Context identity differs')
        ref=asset(str(Path(config['artifacts']['scaffold_root'])/static['relative_path']))
        if sha(ref)!=static['structure_sha256']:raise ValueError('Reference drift')
        _,reference_ca=h._residues_and_ca(loader.load(ref),static['chain_id'])
        topology=adapter.parse(static['sequence'],static['secondary_structure'])
        record=store.load(key)
        if record is None or record['sequence']!=seq or store.request_key(seq,wp['esmfold_config_fingerprint'])!=key:raise ValueError('Prediction identity differs')
        pred=store.pdb_root/(key+'.pdb');residues,ca=h._residues_and_ca(loader.load(pred),'A')
        if len(ca)!=len(seq) or len(reference_ca)!=len(seq):raise ValueError('CA length mismatch')
        aligned,positions=align_candidate_to_reference(reference_ca,ca)
        core,nref,nret=core_contact_retention(reference_ca,positions,static['residue_roles'])
        secondary=record['predicted_secondary_structure']
        if len(secondary)!=len(seq):raise ValueError('Secondary length mismatch')
        retention=adapter.evaluate_retention(topology,seq,secondary)
        metrics=MonomerGateMetrics(mean_plddt=float(record['mean_ca_plddt']),topology_retention=float(retention.mean_helix_iou),helix_continuity=helix_continuity(topology.helix_segments,secondary),core_contact_retention=core,backbone_similarity=aligned.aligned_tm_like,predicted_helix_count=eligible_helix_count(secondary,minimum_length=adapter.config.min_helix_length),severe_clash_count=severe_heavy_atom_clash_count(residues))
        failures=list(monomer_gate_failures(metrics,gate_config))
        results[identity]={'root_id':rid,'sequence':seq,'monomer_request_key':key,'source_context_id':ctx['context_id'],'scaffold_static_id':static['scaffold_static_id'],'gate_status':'FAIL' if failures else 'PASS','failure_reasons':failures,'metrics':asdict(metrics),'ca_rmsd':aligned.ca_rmsd,'prediction_path':str(pred),'prediction_sha256':sha(pred),'reference_path':str(ref),'reference_sha256':sha(ref),'boltz_submission_eligible':not failures,'global_joint_packing_verified':False}
        if len(results)%20==0:print('GATED='+str(len(results)),flush=True)
    mapped=[{**r,'monomer_gate':results[(r['root_id'],r['monomer_request_key'])]} for r in rows]
    out=Path(os.environ['EXPANSION_ROOT'])/'gate';out.mkdir(parents=True,exist_ok=True)
    write(out/'unique_gate_results.json',list(results.values()));write(out/'attempt_gate_results.json',mapped)
    write(out/'all_attempts.json',attempts)
    by_model={m:{'attempts':sum(r['model']==m for r in attempts),'gate_evaluated':sum(r['model']==m for r in mapped),'gate_pass':sum(r['model']==m and r['monomer_gate']['gate_status']=='PASS' for r in mapped)} for m in ('initial','round05','round10')}
    final={'status':'FORMAL37_MONOMER_GATE_COMPLETE','source':str(SOURCE),'output':str(out),'total_attempts':6216,'packing_rejected_attempts':6216-len(rows),'gate_evaluated_attempts':len(rows),'unique_root_prediction_pairs':len(results),'by_model':by_model,'metric_source_sha256':sha(metric_path),'gpu_used':False,'prediction_reexecuted':False,'training_started':False,'boltz_started':False,'global_joint_packing_verified':False,'remaining':['BOLTZ_COMPLEX_PREDICTION_AND_EVALUATION'],'limitations':['Frozen gate metrics; optional exposed-hydrophobic diagnostic not recomputed','Historical test use remains unknown']}
    write(out/'metric_config.json',asdict(gate_config));write(out/'report.json',final)
    archive=out/'GPU1_POLICY_VALUE_FORMAL37_GATE_RESULT.tar.gz'
    with tarfile.open(archive,'w:gz') as t:
        for p in sorted(out.glob('*.json')):t.add(p,arcname=p.name)
    print(json.dumps(final,indent=2));print('ARCHIVE='+str(archive))
if __name__=='__main__':main()

