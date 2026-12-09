"""Recompute contact, pLDDT and patch PAE statistics from deposited AF3 coordinates."""
import argparse, csv, gzip, json, math, shlex
from pathlib import Path
import numpy as np

AA=dict(zip('ALA ARG ASN ASP CYS GLN GLU GLY HIS ILE LEU LYS MET PHE PRO SER THR TRP TYR VAL'.split(),'ARNDCQEGHILKMFPSTWYV'))
def atoms(path):
    with gzip.open(path,'rt',encoding='utf-8') as f: lines=f.read().splitlines()
    i=next(i for i,x in enumerate(lines) if x.startswith('_atom_site.'));tags=[]
    while lines[i].startswith('_atom_site.'):
        tags.append(lines[i].split('.',1)[1]);i+=1
    out=[]
    while i<len(lines) and lines[i].strip() and not lines[i].startswith(('#','loop_','_')):
        row=shlex.split(lines[i])
        if len(row)!=len(tags): raise ValueError('Invalid atom-site row')
        out.append(dict(zip(tags,row)));i+=1
    return out

def geometry(path,patch):
    aa=atoms(path);ab={c:[x for x in aa if x['auth_asym_id']==c and x['type_symbol'] not in ('H','D')] for c in 'AB'}
    xyz={c:np.array([[float(x[k]) for k in ('Cartn_x','Cartn_y','Cartn_z')] for x in ab[c]]) for c in 'AB'}
    ids={c:np.array([int(x['auth_seq_id']) for x in ab[c]]) for c in 'AB'}
    pairs=set();clash=0
    for i in range(0,len(xyz['A']),128):
        dist=((xyz['A'][i:i+128,None,:]-xyz['B'][None,:,:])**2).sum(-1)
        ii,jj=np.where(dist<=25);pairs.update(zip(ids['A'][i+ii].tolist(),ids['B'][jj].tolist()));clash+=int((dist<1.8**2).sum())
    contacts={i for i,j in pairs};covered=len(contacts&set(patch))
    ca=[x for x in aa if x['auth_asym_id']=='B' and x['label_atom_id']=='CA']
    return dict(patch_contact_count=covered,coverage=covered/len(patch),specificity=covered/len(contacts) if contacts else 0,
                clash_pairs=clash,geometry_pass=covered>0 and clash==0,sequence=''.join(AA[x['label_comp_id']] for x in ca),
                mean_plddt=float(np.mean([float(x['B_iso_or_equiv']) for x in ca])),pairs=sorted(pairs))

def main():
    q=argparse.ArgumentParser(description=__doc__)
    q.add_argument('--paper-data',type=Path,default=Path(__file__).resolve().parents[2]/'paper_data')
    q.add_argument('--output',type=Path,required=True)
    a=q.parse_args();p=a.paper_data.resolve();checks=[];cache={}
    if a.output.resolve()==p or p in a.output.resolve().parents: raise SystemExit('Choose output outside paper_data')
    env=json.loads((p/'results/sources/target_environment_S1_20260928/environment_evidence.json').read_bytes())
    patches={r['target']:r['patch_local'] for r in env}
    def get(rel,target):
        key=(rel,target)
        if key not in cache:cache[key]=geometry(p/rel,patches[target])
        return cache[key]
    def equal(label,expected,actual):
        ok=math.isclose(float(expected),float(actual),rel_tol=0,abs_tol=1e-8) if isinstance(actual,(float,int)) else expected==actual
        checks.append(dict(item=label,status='PASS' if ok else 'FAIL',expected=expected,actual=actual))
    f6=json.loads((p/'results/Figure6_structure_records.json').read_bytes())
    for row in f6:
        g=get(row['structure_file'],row['target']);label='Figure6 '+row['category']+' '+row['root_id']+' '+str(row['attempt'])
        for key in ['patch_contact_count','coverage','clash_pairs','geometry_pass']:
            if key in row: equal(label+' '+key,row[key],g[key])
    confidence={(r['method_id'],r['sequence']):r['confidence_file'] for r in json.loads((p/'results/joint_cohort_confidence_links.json').read_bytes())}
    with (p/'results/supplementary/Table_S3_joint_pass_candidates.csv').open(encoding='utf-8-sig',newline='') as f: joint=list(csv.DictReader(f))
    for row in joint:
        h=row['AF3_structure_SHA256'];g=get('structures/af3/'+h+'.cif.gz','PDL1');label=row['method_id']+' '+h
        equal(label+' sequence',row['full_binder_sequence'],g['sequence'])
        for field,key in [('AF3_binder_mean_Calpha_pLDDT','mean_plddt'),('AF3_patch_contact_count','patch_contact_count'),('AF3_patch_coverage','coverage'),('AF3_patch_specificity','specificity')]:
            equal(label+' '+field,float(row[field]),g[key])
        with gzip.open(p/confidence[row['method_id'],row['full_binder_sequence']],'rt',encoding='utf-8') as f:d=json.load(f)
        ix={(c,int(n)):i for i,(c,n) in enumerate(zip(d['token_chain_ids'],d['token_res_ids']))};pae=np.array(d['pae'])
        vals=[.5*(pae[ix['A',i],ix['B',j]]+pae[ix['B',j],ix['A',i]]) for i,j in g['pairs'] if i in patches['PDL1']]
        equal(label+' patch symmetric iPAE P95',float(row['AF3_patch_symmetric_iPAE_P95']),float(np.percentile(vals,95)))
    summary={'status':'PASS' if all(r['status']=='PASS' for r in checks) else 'FAIL','checks':len(checks),'figure6_rows':len(f6),'joint_cohort_rows':len(joint),'unique_coordinate_target_pairs':len(cache),'mismatches':[r for r in checks if r['status']!='PASS'],'model_inference_executed':False}
    a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text(json.dumps(summary,indent=2)+'\n',encoding='utf-8');print(json.dumps(summary,indent=2))
    if summary['status']!='PASS':raise SystemExit(1)
if __name__=='__main__':main()
