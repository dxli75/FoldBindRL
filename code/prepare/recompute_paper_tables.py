import csv,json,collections,statistics,re,hashlib,math
from pathlib import Path
import argparse
q=argparse.ArgumentParser(description="Recompute manuscript tables from the deposited historical records; no model inference.")
q.add_argument('--paper-data',type=Path,default=Path(__file__).resolve().parents[2]/'paper_data')
q.add_argument('--output',type=Path,required=True)
args=q.parse_args()
P=args.paper_data.resolve();R=P/'results/sources';O=args.output.resolve();S=P/'results/supplementary'
if O==P or P in O.parents: raise SystemExit('Choose an output outside paper_data to preserve source files')
O.mkdir(parents=True,exist_ok=True)
def load(p):return json.loads(Path(p).read_bytes())
def rows(p):
 with Path(p).open(encoding='utf-8-sig',newline='') as f:return list(csv.DictReader(f))
def save(n,d):(O/n).write_text(json.dumps(d,ensure_ascii=False,indent=2),encoding='utf-8')
def write(n,rr):
 with (O/n).open('w',encoding='utf-8-sig',newline='') as f:
  w=csv.DictWriter(f,fieldnames=list(rr[0]));w.writeheader();w.writerows(rr)
published=load(P/'results/published_tables.json');main=published['main'];supp=published['supplementary']
checks=[]
def check(item,field,published,value,decimals=None,source=''):
 if isinstance(published,str):published=published.replace('−','-').strip()
 try:pv=float(published);ok=math.isclose(pv,value,abs_tol=(.5*10**(-decimals)+1e-10) if decimals is not None else 1e-10,rel_tol=0)
 except (ValueError,TypeError):ok=published==value
 checks.append(dict(item=item,field=field,published=published,recomputed=value,status='MATCH' if ok else 'MISMATCH',source=str(source)))
def stats(rr):
 v=[r for r in rr if r['status']=='PASS_REWARD_READY'];vals=[float(r['measured_terminal_reward']) for r in v]
 return dict(attempts=len(rr),ready=len(v),conditional_mean=statistics.mean(vals),yield_weighted=sum(vals)/len(rr),high=sum(x>.5 for x in vals))
seed=load(R/'results_extension_20260921/training_seeds_master.json');master=load(R/'master_results_20260921/master_attempts.json')
seedstat=[]
for row,key in zip(main[1][1:],['initial','original_seed_round10','seed20260915_round10','seed20260916_round10']):
 rr=[r for r in seed if r['arm']==key];st=stats(rr);seedstat.append(dict(model=row[0],**st))
 check('Table 2 / Figure 2',row[0]+' attempts',530,st['attempts']);check('Table 2',row[0]+' ready',int(row[1].split('/')[0]),st['ready'])
 check('Table 2',row[0]+' conditional R',row[2],st['conditional_mean'],3);check('Table 2 / Figure 2',row[0]+' yield R',row[3],st['yield_weighted'],3);check('Table 2 / Figure 2',row[0]+' high',int(row[4].split('/')[0]),st['high'])
 pairs={(r['root_id'],r['attempt_index']) for r in rr};assert len(pairs)==530
 if key=='initial':basepairs=pairs
 else:assert pairs==basepairs
write('Table2_recomputed.csv',seedstat)
four=['round10_policy_value4','proteinmpnn_adapted','esm_if1','random_legal'];stats3=[]
for row,m in zip(main[2][1:],four):
 st=stats([r for r in master if r['method']==m]);stats3.append(dict(method=row[0],**st))
 check('Table 3 / Figure 3',row[0]+' ready',int(row[1].split('/')[0]),st['ready']);check('Table 3',row[0]+' conditional R',row[2],st['conditional_mean'],3);check('Table 3',row[0]+' yield R',row[3],st['yield_weighted'],3);check('Table 3',row[0]+' high',int(row[4].split('/')[0]),st['high'])
write('Table3_recomputed.csv',stats3)
strict=rows(R/'strict_threshold_benchmark_20261004/per_attempt_results.csv')
methods=sorted({r['method'] for r in strict});save('strict_methods.json',methods)
packing_onoff='packing_on_off'
packing_offon='packing_off_on'
stats4=[]
for row,m in zip(main[3][1:],['round10_policy_value4','round10_no_counterfactual_value4',packing_onoff,packing_offon,'packing_train_off_infer_off_round10_pv4']):
 rr=[r for r in strict if r['method']==m];st=stats(rr);stats4.append(dict(configuration=row[0],method=m,**st))
 check('Table 4 / Figure 4',row[0]+' yield R',row[4],st['yield_weighted'],3);check('Table 4 / Figure 4',row[0]+' high',int(row[5].split('/')[0]),st['high'])
write('Table4_recomputed.csv',stats4)
# Recompute S1 directly from attempt records and S2 from candidate components.
s1=rows(S/'Table_S1_root_high_reward_yields.csv');s2=rows(S/'Table_S2_root_interface_components.csv');comp=load(R/'four_method_components_20260929/attempt_components.json')
for row in s1:
 rr=[r for r in master if r['method']==row['method_id'] and r['root_id']==row['root_id']];st=stats(rr)
 for field,k in [('allocated_attempts','attempts'),('reward_ready_n','ready'),('high_reward_n','high')]:check('Table S1',row['method']+' '+row['root_label']+' '+field,int(row[field]),st[k])
 for pub in supp[0][1:]:
  if pub[0]!=row['root_label']:continue
  col={'FoldBindRL':3,'ProteinMPNN':4,'ESM-IF1':5,'Random mutation':6}[row['method']]
  check('Table S1 manuscript',row['method']+' '+row['root_label'],int(pub[col].split('/')[0]),st['high'])
for row in s2:
 rr=[r for r in comp if r['method']==row['method_id'] and r['root_id']==row['root_id']]
 check('Table S2',row['method']+' '+row['root_label']+' cohort',int(row['reward_ready_n']),len(rr))
 pub=next(p for p in supp[1][1:] if p[0]==row['root_label']);col={'FoldBindRL':1,'ProteinMPNN':2,'ESM-IF1':3,'Random mutation':4}[row['method']]
 vals=[float(x) for x in re.findall(r'\d+\.\d+',pub[col])]
 for f,pv in zip('CSQH',vals):
  val=statistics.median(r[f] for r in rr);check('Table S2 manuscript',row['method']+' '+row['root_label']+' '+f,pv,val,3)
  check('Table S2 raw',row['method']+' '+row['root_label']+' '+f,float(row[f]),val)
# Exact-sequence cohort is reconstructed from attempts before applying thresholds.
allseq=rows(S/'Table_S3_all_unique_sequence_index.csv');groups=collections.defaultdict(list)
for r in master:
 if r['terminal']:groups[r['method'],r['sequence']].append(r)
check('Table 5 cohort','distinct method-sequence identities',len(allseq),len(groups))
strictindex={(r['method'],r['root_id'],int(r['attempt_index'])):r for r in strict}
joint=[];high=[];rawcomparisons=0
for r in allseq:
 rr=groups[r['method_id'],r['full_binder_sequence']]
 for raw in rr:
  s=strictindex[raw['method'],raw['root_id'],raw['attempt_index']]
  assert raw['structure_sha256']==r['AF3_structure_SHA256']==s['structure_sha256']
  for a,b in [('AF3_ipTM','iptm'),('AF3_binder_mean_Calpha_pLDDT','binder_mean_plddt'),('Rosetta_global_deltaG_sep_REU','interface_dG_separated'),('deltaSASA_A2','interface_delta_sasa')]:
   assert math.isclose(float(r[a]),float(s[b]),abs_tol=1e-9)
  rawcomparisons+=1
 ok=float(r['AF3_ipTM'])>.8 and float(r['AF3_binder_mean_Calpha_pLDDT'])>90 and float(r['Rosetta_global_deltaG_sep_REU'])<-8
 assert ok==(r['joint_pass']=='True')
 if ok:
  joint.append(r)
  if int(r['AF3_patch_contact_count'])>=14:high.append(r)
t5=[];t6=[]
for pub in main[4][1:]:
 m=pub[0];rr=[r for r in allseq if r['method']==m];jj=[r for r in joint if r['method']==m];hh=[r for r in high if r['method']==m]
 vals=[len(rr),sum(float(r['AF3_ipTM'])>.8 for r in rr),sum(float(r['AF3_binder_mean_Calpha_pLDDT'])>90 for r in rr),sum(float(r['Rosetta_global_deltaG_sep_REU'])<-8 for r in rr),len(jj),len(hh)]
 for f,pv,v in zip(['distinct','ipTM','pLDDT','dG','joint','patch'],pub[1:],vals):check('Table 5',m+' '+f,int(pv),v)
 t5.append(dict(method=m,**dict(zip(['distinct','ipTM_pass','pLDDT_pass','dG_pass','joint','patch'],vals))))
 pub6=next(p for p in main[5][1:] if p[0]==m)
 fs=['AF3_patch_specificity','AF3_patch_symmetric_iPAE_P95','deltaSASA_A2','normalized_Rosetta_interface_energy']
 summary=dict(method=m,n=len(hh));check('Table 6',m+' n',int(pub6[1]),len(hh))
 for f,pv in zip(fs,pub6[2:]):
  v=statistics.median(float(r[f]) for r in hh);summary[f]=v;check('Table 6',m+' '+f,pv,v,3)
 t6.append(summary)
write('Table5_recomputed.csv',t5);write('Table6_recomputed.csv',t6)
trained=[r for r in joint if r['method']=='FoldBindRL (Trained)'];seqmap={r['full_binder_sequence']:r for r in trained}
check('Table S3','sequence identities',set(seqmap)=={r[0] for r in supp[2][1:]},True)
for pub in supp[2][1:]:
 r=seqmap[pub[0]]
 for f,pv in zip(['AF3_ipTM','AF3_binder_mean_Calpha_pLDDT','AF3_patch_contact_count','AF3_patch_specificity','AF3_patch_symmetric_iPAE_P95','Rosetta_global_deltaG_sep_REU','deltaSASA_A2','normalized_Rosetta_interface_energy'],pub[1:]):check('Table S3',pub[0]+' '+f,pv,float(r[f]),3)
# Figure 6 chart data against attempt and parent records.
multi=load(R/'results_extension_20260921/multitarget_master.json');parent=load(R/'root_analysis.json');chart=rows(R/'outputs/figure6_multitarget/figure6_data_root.csv');gen=rows(R/'outputs/figure6_multitarget/figure6_data_generation.csv')
for target,n in [('PDL1',10),('IL7RA',53),('HER2',10)]:
 rr=[r for r in parent if r['target']==target];check('Figure 6A',target+' roots',n,len(rr))
 for r in rr:
  ch=next(c for c in chart if c['root_id']==r['root_id'] and c['target']==('PD-L1' if target=='PDL1' else target));check('Figure 6A',r['root_id']+' coverage',float(ch['coverage']),r['af3_parent']['target_patch_coverage'])
for pub in gen:
 target='PDL1' if pub['target']=='PD-L1' else pub['target'];arm={'PDL1':'original_seed_round10','IL7RA':'round10','HER2':'round02'}[target]
 rr=[r for r in (seed if target=='PDL1' else multi) if r['target']==target and r['arm']==arm];st=stats(rr)
 check('Figure 6B',target+' ready',int(pub['reward_ready']),st['ready']);check('Figure 6B',target+' R',float(pub['yield_weighted_reward']),st['yield_weighted'])
write('numeric_reconciliation.csv',checks)
save('numeric_reconciliation_summary.json',{'checks':len(checks),'matched':sum(c['status']=='MATCH' for c in checks),'mismatches':[c for c in checks if c['status']=='MISMATCH'],'attempt_record_metric_joins':rawcomparisons,'distinct_sequences':len(allseq),'joint_sequences':len(joint),'high_patch_sequences':len(high),'manuscript_S3':len(trained),'all_checks_are_posthoc_recomputation_no_new_inference':True})
print('checks',len(checks),'mismatches',sum(c['status']=='MISMATCH' for c in checks),'joins',rawcomparisons,'cohorts',len(allseq),len(joint),len(high),flush=True)
print(json.dumps([c for c in checks if c['status']=='MISMATCH'],ensure_ascii=True),flush=True)

# Equal-scaffold paired percentile intervals from the original attempt counts (S1).
import itertools
byroot={(r['method_id'],r['root_id']):r for r in s1}
trained_id='round10_policy_value4'
bootstrap=[]
for expected in rows(S/'S1_paired_scaffold_bootstrap.csv'):
    comparator=expected['comparator']; groups_by_scaffold=collections.defaultdict(list)
    for r in s1:
        if r['method']!=comparator: continue
        t=byroot[trained_id,r['root_id']]
        d=100*(int(t['high_reward_n'])/int(t['allocated_attempts'])-int(r['high_reward_n'])/int(r['allocated_attempts']))
        groups_by_scaffold[r['scaffold_id']].append(d)
    vals=[statistics.mean(v) for v in groups_by_scaffold.values()]
    samples=sorted(statistics.mean(x) for x in itertools.product(vals,repeat=len(vals)))
    def percentile(p):
        pos=(len(samples)-1)*p;lo=math.floor(pos);hi=math.ceil(pos)
        return samples[lo]+(samples[hi]-samples[lo])*(pos-lo)
    result=dict(comparator=comparator,scaffold_equal_difference_pp=statistics.mean(vals),CI95_low_pp=percentile(.025),CI95_high_pp=percentile(.975),ordered_bootstrap_samples=len(samples),scaffolds=len(vals),roots=sum(map(len,groups_by_scaffold.values())))
    for key in result:
        if key!='comparator': check('S1 paired bootstrap',comparator+' '+key,float(expected[key]),result[key])
    bootstrap.append(result)
write('S1_bootstrap_recomputed.csv',bootstrap)
for expected in rows(S/'S2_method_equal_root_means.csv'):
    label='FoldBindRL' if expected['method']=='FoldBindRL (Trained)' else expected['method']
    rr=[r for r in s2 if r['method']==label]
    for key in 'CSQH': check('S2 equal-root means',expected['method']+' '+key,float(expected[key]),statistics.mean(float(r[key]) for r in rr))
write('numeric_reconciliation.csv',checks)
summary={'checks':len(checks),'matched':sum(c['status']=='MATCH' for c in checks),'mismatches':[c for c in checks if c['status']=='MISMATCH'],'attempt_record_metric_joins':rawcomparisons,'distinct_sequences':len(allseq),'joint_sequences':len(joint),'high_patch_sequences':len(high),'manuscript_S3':len(trained),'model_inference_executed':False}
save('numeric_reconciliation_summary.json',summary)
print(json.dumps(summary,ensure_ascii=True,indent=2))
if summary['mismatches']: raise SystemExit(1)
