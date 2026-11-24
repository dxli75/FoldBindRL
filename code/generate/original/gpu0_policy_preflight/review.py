"""Read-only cohort geometry review and non-test trajectory handoff audit."""
import os
os.environ['CUDA_VISIBLE_DEVICES']=''
os.environ['OMP_NUM_THREADS']='1'
os.environ['OPENBLAS_NUM_THREADS']='1'
os.environ['MKL_NUM_THREADS']='1'
import hashlib
import json
from pathlib import Path
import tarfile
import tempfile
import traceback

M=Path('/public/ldx/x_proj/FoldBindRL_next')
P=M/'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
R=P/'runs/pdl1_restart_v2/fresh10-5c4ynyqi'
C=M/'scripts/experimental/pdl1_policy_only_evaluation/49349c8157ef9c690f8f34dd09b869965a685ad597603f0825d51b9ad92030b9/cohort.json'
SMOKE=Path('/tmp/a_x/GPU1_POLICY_VALUE_REAL_SMOKE_w_r4w3wc')

def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def write(p,d):p.write_text(json.dumps(d,indent=2)+'\n')

def audit_attempt(result):
    records=result['trajectory'];accepted=0;previous=None;positions=set();rejected=False;history=[]
    for step,row in enumerate(records):
        req=row['request'];decision=row['decision']
        if row['step']!=step or rejected:raise ValueError('Noncontiguous trajectory or retry after rejection')
        sequence=req['current_sequence'];position=req['position'];aa=req['target_amino_acid']
        if row['sequence_before']!=sequence or (previous is not None and previous!=sequence):
            raise ValueError('Sequence transition mismatch')
        if req['remaining_budget']!=result['budget']-accepted or req['mutation_history']!=history:
            raise ValueError('Budget/history mismatch')
        if position in positions or sequence[position]==aa:raise ValueError('Repeated/no-op action')
        if decision['request_fingerprint']!=req['request_fingerprint']:raise ValueError('Wrong decision source')
        if type(decision['feasible']) is not bool:raise ValueError('Missing feasibility')
        if decision['feasible']:
            if not decision['packing_fingerprints']:raise ValueError('Accepted action lacks physical evidence')
            previous=sequence[:position]+aa+sequence[position+1:];positions.add(position);accepted+=1
            history.append([position,sequence[position],aa])
        else:
            rejected=True;previous=sequence
    if not records and result['status']=='NO_LEGAL_ACTION':
        previous=result['initial_sequence']
    if previous is None or previous!=result['sequence'] or accepted!=result['accepted_mutations']:
        raise ValueError('Final state mismatch')
    status=result['status']
    if rejected and status!='PACKING_REJECTED':raise ValueError('Rejection status mismatch')
    if not rejected and status not in ('BUDGET_REACHED','NO_LEGAL_ACTION'):raise ValueError('Unknown terminal status')
    if status=='BUDGET_REACHED' and accepted!=result['budget']:raise ValueError('Budget not reached')
    eligible=not rejected and accepted>0
    return {'model':result['model'],'status':status,'accepted_mutations':accepted,
            'evaluation_eligible':eligible,'partial_sequence_salvaged':False,
            'physical_evidence_verified_by_this_function':False}

def fitted_rmsd(ca,cb):
    import numpy as np
    x=ca-ca.mean(0);y=cb-cb.mean(0)
    u,_,vt=np.linalg.svd(x.T@y);d=np.eye(3);d[-1,-1]=np.linalg.det(u@vt)
    return float(np.sqrt(np.mean(np.sum((x@u@d@vt-y)**2,axis=1))))

def review(work):
    import numpy as np
    import Bio
    from Bio.Align import PairwiseAligner
    from Bio.PDB import PDBParser
    from Bio.SeqUtils import seq1
    if sha(C)!=C.parent.name:raise ValueError('Cohort changed')
    cohort=load(C);ids=set(cohort['generation_root_ids'])
    if len(ids)!=64 or cohort['supplementary_root_ids']:raise ValueError('Expected primary64 only')
    split_path=Path(cohort['source_split'])
    if sha(split_path)!=cohort['source_split_file_sha256']:raise ValueError('Split changed')
    split=load(split_path)['roots']
    test=[r for r in split if r['root_id'] in ids]
    other=[r for r in split if r['split']!='LOCKED_TEST']
    if len(test)!=64 or any(r['split']!='LOCKED_TEST' for r in test):raise ValueError('Test membership differs')
    test_scaffolds={r['scaffold_static_id'] for r in test};other_scaffolds={r['scaffold_static_id'] for r in other}
    if len(test_scaffolds)!=25 or test_scaffolds & other_scaffolds:raise ValueError('Scaffold identity overlap')
    context=P/'cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json'
    if not context.is_file():context=M/context.relative_to(P)
    sources={s['scaffold_static_id']:s for s in load(context)['scaffolds']}
    coordinates={};input_hashes={str(C):sha(C),str(split_path):sha(split_path),str(context):sha(context)}
    for sid in sorted(test_scaffolds | other_scaffolds):
        s=sources[sid];rel=Path('resources/scaffold_library/raw/cao_2021/scaffolds')/s['relative_path']
        path=P/rel
        if not path.is_file():path=M/rel
        if sha(path)!=s['structure_sha256']:raise ValueError('Scaffold hash mismatch: '+sid)
        model=PDBParser(QUIET=True).get_structure(sid,str(path))[0]
        residues=[r for r in model[s['chain_id']] if r.id[0]==' ' and 'CA' in r]
        seq=''.join(seq1(r.resname) for r in residues)
        if seq!=s['sequence']:raise ValueError('Scaffold sequence mismatch: '+sid)
        coordinates[sid]=(seq,np.asarray([r['CA'].coord for r in residues],dtype=float))
        input_hashes[str(path)]=sha(path)
    align=PairwiseAligner();align.mode='global';align.match_score=2;align.mismatch_score=-1;align.open_gap_score=-3;align.extend_gap_score=-0.5
    pairs=[];flagged=[];nearest=[];total=len(test_scaffolds)*len(other_scaffolds)
    for a in sorted(test_scaffolds):
        best=None;sa,ca=coordinates[a]
        for b in sorted(other_scaffolds):
            sb,cb=coordinates[b];aln=align.align(sa,sb)[0];ia=[];ib=[]
            for ra,rb in zip(*aln.aligned):ia.extend(range(*ra));ib.extend(range(*rb))
            if len(ia)<3:raise ValueError('Insufficient aligned coordinates')
            rmsd=fitted_rmsd(ca[ia],cb[ib])
            row={'test_scaffold':a,'non_test_scaffold':b,'identity':sum(sa[i]==sb[j] for i,j in zip(ia,ib))/len(ia),'coverage_test':len(ia)/len(sa),'coverage_other':len(ia)/len(sb),'aligned_ca_rmsd':rmsd}
            pairs.append(row)
            if min(row['coverage_test'],row['coverage_other'])>=.9:
                if best is None or rmsd<best['aligned_ca_rmsd']:best=row
                if rmsd<=1.:flagged.append(row)
        nearest.append({'test_scaffold':a,'nearest_high_coverage_pair':best})
        print('STRUCTURE_PAIRS='+str(len(pairs))+'/'+str(total),flush=True)
    used={rid for window in load(R/'RUN.json')['collection_windows'] for rid in window}
    overlap=sorted(ids & used)
    if overlap:raise ValueError('Current training collection contains primary test root')
    attempts=[];raw_files=set()
    smoke_report=load(SMOKE/'report.json')
    if smoke_report['root_id'] in ids:raise ValueError('Smoke touched test root')
    for label in ('initial','round05','round10'):
        result=load(SMOKE/(label+'.json'))
        if result['checkpoint_sha256']!=cohort['models'][label]['sha256']:raise ValueError('Smoke checkpoint differs')
        item=audit_attempt(result)
        for row in result['trajectory']:
            for h in row['decision']['packing_fingerprints']:
                path=SMOKE/'raw_packing_evidence'/(h+'.json');doc=load(path)
                if doc['packing_fingerprint']!=h or doc['raw_evidence']['packing_fingerprint']!=h:
                    raise ValueError('Packing evidence identity differs')
                raw=doc['raw_evidence']
                digest=hashlib.sha256(json.dumps(raw,sort_keys=True,separators=(',',':'),ensure_ascii=True).encode()).hexdigest()
                if digest!=doc['raw_evidence_sha256']:raise ValueError('Raw packing evidence content changed')
                raw_files.add(path)
        item['physical_evidence_verified_by_this_function']=True;attempts.append(item)
    report={'status':'PREFLIGHT_MEASURED_NOT_FORMAL_LAUNCH','primary_roots':64,'primary_scaffolds':25,
            'non_test_scaffolds':len(other_scaffolds),'structural_pairs':len(pairs),'structural_review_flag_pairs':len(flagged),
            'flagged_test_scaffolds':len({r['test_scaffold'] for r in flagged}),
            'diagnostic_thresholds':{'minimum_coverage_both':.9,'maximum_aligned_ca_rmsd_angstrom':1.0},
            'cohort_automatically_changed':False,'attempt_handoff':attempts,'current_run_test_root_overlap':overlap,
            'historical_test_use':'NOT_ESTABLISHED_BY_CURRENT_RUN_MANIFEST','bio_version':Bio.__version__,
            'numpy_version':np.__version__,'gpu_used':False,'generation_started':False,'training_started':False,
            'project_files_changed':False,'limitations':['Sequence-aligned Kabsch RMSD, not TM-align; first optimal alignment only',
            'Shared fold similarity alone does not prove leakage; flagged pairs require review',
            'Current run membership does not establish absence of historical model selection or pretraining exposure',
            'Rejected trajectories remain failures; no partial candidate is sent for evaluation',
            'Successful terminal-to-structure-evaluator adapter has not yet been tested']}
    write(work/'report.json',report);write(work/'structure_pairs.json',pairs);write(work/'flagged_pairs.json',flagged);write(work/'nearest.json',nearest);write(work/'input_hashes.json',input_hashes)
    archive=work/'GPU1_POLICY_VALUE_PREFLIGHT_RESULT.tar.gz'
    with tarfile.open(archive,'w:gz') as t:
        for path in work.glob('*.json'):t.add(path,arcname=path.name)
        for path in sorted(raw_files):t.add(path,arcname='smoke/raw_packing_evidence/'+path.name)
        for name in ('report.json','inputs.json','initial.json','round05.json','round10.json'):
            t.add(SMOKE/name,arcname='smoke/'+name)
    print(json.dumps(report,indent=2));print('ARCHIVE='+str(archive))

if __name__=='__main__':
    work=Path(tempfile.mkdtemp(prefix='GPU1_POLICY_VALUE_PREFLIGHT_',dir='/tmp/a_x'));print('OUTPUT='+str(work),flush=True)
    try:review(work)
    except Exception as e:
        write(work/'FAILED.json',{'status':'FAILED','error':str(e)});raise
