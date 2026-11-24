#!/usr/bin/env python3
import argparse,copy,hashlib,importlib.util,json,random
from pathlib import Path
import numpy as np, torch
import torch.nn.functional as F
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider

def mod(path,name):
 s=importlib.util.spec_from_file_location(name,path); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def subset(rows,n):
 groups={}
 for row in rows:
  y=float(row['value_target']); status='FAIL' if y<=-1+1e-8 else 'VIABLE'; reward_bin=-1 if status=='FAIL' else min(4,max(0,int((y+1)*2.5)))
  groups.setdefault((str(row['scaffold_id']),status,reward_bin),[]).append(row)
 for key in groups: groups[key]=sorted(groups[key],key=lambda x:str(x['training_sample_id']))
 keys=sorted(groups); out=[]; cursor={k:0 for k in keys}
 while len(out)<min(n,len(rows)):
  changed=False
  for k in keys:
   i=cursor[k]
   if i<len(groups[k]): out.append(groups[k][i]); cursor[k]+=1; changed=True
   if len(out)>=n: break
  if not changed: break
 return out

def fast_scaffold_split(rows):
 by={}
 for row in rows: by.setdefault(str(row['scaffold_id']),[]).append(row)
 names=sorted(by,key=lambda x:hashlib.sha256(x.encode()).hexdigest())
 validation_names={name for i,name in enumerate(names) if i%5==0}
 if len(validation_names)<2: validation_names=set(names[:2])
 train=[r for r in rows if str(r['scaffold_id']) not in validation_names]; validation=[r for r in rows if str(r['scaffold_id']) in validation_names]
 return train,validation,{'method':'LINEAR_TIME_DETERMINISTIC_HASH_ORDERED_SCAFFOLD_SPLIT_V1','scaffold_count':len(names),'validation_scaffolds':sorted(validation_names),'train_count':len(train),'validation_count':len(validation)}

def loss(output,rows,moment_weight):
 y=torch.tensor([float(x['value_target']) for x in rows],device=output['value'].device); p=output['value']; mse=F.mse_loss(p,y)
 moment=(p.mean()-y.mean()).square()+(p.std(unbiased=False)-y.std(unbiased=False)).square()
 d=y[:,None]-y[None,:]; pd=p[:,None]-p[None,:]; fail=y<=-1+1e-8; viable=~fail
 fp=(fail[:,None]&viable[None,:])|(viable[:,None]&fail[None,:]); vp=viable[:,None]&viable[None,:]&(d.abs()>=.03)
 fr=F.softplus(-torch.sign(d[fp])*pd[fp]*4).mean() if fp.any() else mse*0
 vr=F.softplus(-torch.sign(d[vp])*pd[vp]*8).mean() if vp.any() else mse*0
 return mse+.25*fr+.75*vr+moment_weight*moment

def main():
 ap=argparse.ArgumentParser(); ap.add_argument('--project',type=Path,required=True); ap.add_argument('--manifest',type=Path,required=True); ap.add_argument('--support',type=Path,required=True); ap.add_argument('--reference-trainer',type=Path,required=True); ap.add_argument('--parent',type=Path,required=True); ap.add_argument('--gpu',default='0'); ap.add_argument('--result',type=Path,required=True); ap.add_argument('--progress',type=Path,required=True); a=ap.parse_args()
 support=mod(a.support,'cumulative_support'); ref=mod(a.reference_trainer,'reference_trainer')
 dataset,authority,samples,digests,conflicts=support.prepare(a.manifest,a.manifest); rows,samples=support.collapse_model_input_equivalence(dataset['records'],samples,digests)
 rows=subset(rows,256); train,validation,split=fast_scaffold_split(rows); device=torch.device('cuda:'+a.gpu); seed=20260901
 configs=[{'shared_lr':2e-5,'value_lr':3e-4,'moment_weight':2.0},{'shared_lr':3e-5,'value_lr':5e-4,'moment_weight':4.0},{'shared_lr':5e-5,'value_lr':5e-4,'moment_weight':8.0},{'shared_lr':3e-5,'value_lr':8e-4,'moment_weight':8.0}]
 results=[]
 for ci,cfg in enumerate(configs):
  torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
  model=load_production_policy_value_provider(a.parent,device=device).model; teacher=copy.deepcopy(model).eval()
  for p in teacher.parameters(): p.requires_grad=False
  shared=[]; value=[]
  for name,p in model.named_parameters():
   p.requires_grad=not ref.explicit_policy(name)
   if ref.value_head(name): value.append(p)
   elif not ref.explicit_policy(name): shared.append(p)
  before=ref.evaluate(support,model,teacher,validation,samples,device,32)
  opt=torch.optim.AdamW([{'params':shared,'lr':cfg['shared_lr']},{'params':value,'lr':cfg['value_lr']}],weight_decay=1e-4); history=[]
  for epoch in range(1,5):
   order=list(range(len(train))); random.Random(seed+ci*100+epoch).shuffle(order)
   for start in range(0,len(order),32):
    part=[train[i] for i in order[start:start+32]]; packed=ref.batch(support,part,samples,device); model.train(); opt.zero_grad(set_to_none=True); out=model(packed); l=loss(out,part,cfg['moment_weight']); l.backward(); torch.nn.utils.clip_grad_norm_(shared+value,5); opt.step()
   metrics=ref.evaluate(support,model,teacher,validation,samples,device,32); metrics['scale_ratio']=metrics['prediction_std']/max(metrics['target_std'],1e-12); history.append({'epoch':epoch,**metrics})
   a.progress.write_text(json.dumps({'contract':'r66-fast-value-sweep-progress-v1','status':'RUNNING','configuration_index':ci,'configuration':cfg,'epoch':epoch,'latest':metrics,'completed_configurations':results},indent=2,sort_keys=True)+'\n')
  after=history[-1]; score=after['rmse']+.75*after['mae']+abs(1-after['scale_ratio'])-.15*(after['spearman'] or 0)-.30*(after['viable_spearman'] or 0)
  results.append({'configuration':cfg,'before':before,'after':after,'history':history,'selection_score':score})
 eligible=[x for x in results if x['after']['scale_ratio']>=.20 and (x['after']['viable_spearman'] or -1)>=0]
 chosen=min(eligible or results,key=lambda x:x['selection_score'])
 report={'contract':'r73-r89-r66-fast-stratified-value-trainer-sweep-v1','status':'PASS','training_executed':True,'candidate_checkpoint_written':False,'production_pointer_mutated':False,'search_executed':False,'source_record_count':len(dataset['records']),'development_record_count':len(rows),'train_count':len(train),'validation_count':len(validation),'configuration_count':len(configs),'epochs_per_configuration':4,'results':results,'eligible_configuration_count':len(eligible),'chosen':chosen,'next_stage':'R67_RUN_FULL_CUMULATIVE_ABC_WITH_EARLY_STOPPING_USING_CHOSEN_CONFIGURATION'}
 a.result.write_text(json.dumps(report,indent=2,sort_keys=True)+'\n'); a.progress.write_text(json.dumps({'contract':'r66-fast-value-sweep-progress-v1','status':'PASS','result':str(a.result)},indent=2,sort_keys=True)+'\n'); print(json.dumps(report,sort_keys=True))
if __name__=='__main__': main()
