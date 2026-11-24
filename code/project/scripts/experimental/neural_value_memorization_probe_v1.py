#!/usr/bin/env python3
import argparse,copy,hashlib,importlib.util,json,random
from pathlib import Path
import numpy as np, torch
import torch.nn.functional as F
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider

def mod(p,n): s=importlib.util.spec_from_file_location(n,p); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
def digest(model,pred):
 h=hashlib.sha256()
 for n,p in sorted(model.named_parameters()):
  if pred(n): h.update(n.encode()); h.update(p.detach().cpu().numpy().tobytes())
 return h.hexdigest()
def select(rows,n=64):
 groups={}
 for r in rows:
  y=float(r['value_target']); key=(str(r['scaffold_id']),'F' if y<=-1+1e-8 else 'V',-1 if y<=-1+1e-8 else min(4,max(0,int((y+1)*2.5))))
  groups.setdefault(key,[]).append(r)
 for k in groups: groups[k]=sorted(groups[k],key=lambda x:str(x['training_sample_id']))
 out=[]; keys=sorted(groups); i=0
 while len(out)<min(n,len(rows)):
  changed=False
  for k in keys:
   if i<len(groups[k]): out.append(groups[k][i]); changed=True
   if len(out)>=n: break
  if not changed: break
  i+=1
 return out
def probe_loss(out,rows,rank_weight,moment_weight):
 y=torch.tensor([float(r['value_target']) for r in rows],device=out['value'].device); p=out['value']; mse=F.mse_loss(p,y); d=y[:,None]-y[None,:]; pd=p[:,None]-p[None,:]; valid=d.abs()>=.03; rank=F.softplus(-torch.sign(d[valid])*pd[valid]*8).mean(); moment=(p.mean()-y.mean()).square()+(p.std(unbiased=False)-y.std(unbiased=False)).square(); return mse+rank_weight*rank+moment_weight*moment
def main():
 ap=argparse.ArgumentParser(); ap.add_argument('--project',type=Path,required=True); ap.add_argument('--manifest',type=Path,required=True); ap.add_argument('--support',type=Path,required=True); ap.add_argument('--reference',type=Path,required=True); ap.add_argument('--parent',type=Path,required=True); ap.add_argument('--gpu',default='0'); ap.add_argument('--result',type=Path,required=True); ap.add_argument('--progress',type=Path,required=True); a=ap.parse_args(); support=mod(a.support,'sup'); ref=mod(a.reference,'ref')
 dataset,authority,samples,digests,conflicts=support.prepare(a.manifest,a.manifest); rows,samples=support.collapse_model_input_equivalence(dataset['records'],samples,digests); rows=select(rows)
 configs=[{'name':'VALUE_HEAD_ONLY_RAW_MSE','shared':False,'rank_weight':0.0,'moment_weight':0.0},{'name':'SHARED_PLUS_VALUE_RANK_SCALE','shared':True,'rank_weight':1.0,'moment_weight':4.0}]; device=torch.device('cuda:'+a.gpu); results=[]
 for ci,cfg in enumerate(configs):
  torch.manual_seed(20260901); np.random.seed(20260901); random.seed(20260901); model=load_production_policy_value_provider(a.parent,device=device).model; teacher=copy.deepcopy(model).eval()
  params=[]
  for name,p in model.named_parameters(): p.requires_grad=ref.value_head(name) or (cfg['shared'] and not ref.explicit_policy(name));
  params=[p for p in model.parameters() if p.requires_grad]; before_hash=digest(model,lambda n:ref.value_head(n) or (cfg['shared'] and not ref.explicit_policy(n))); before=ref.evaluate(support,model,teacher,rows,samples,device,64); opt=torch.optim.AdamW(params,lr=1e-3 if not cfg['shared'] else 2e-4,weight_decay=0); history=[]
  for epoch in range(1,13):
   packed=ref.batch(support,rows,samples,device); model.train(); opt.zero_grad(set_to_none=True); out=model(packed); l=probe_loss(out,rows,cfg['rank_weight'],cfg['moment_weight']); l.backward(); gn=float(torch.nn.utils.clip_grad_norm_(params,5)); opt.step(); met=ref.evaluate(support,model,teacher,rows,samples,device,64); met['scale_ratio']=met['prediction_std']/max(met['target_std'],1e-12); history.append({'epoch':epoch,'loss':float(l.detach()),'gradient_norm':gn,**met}); a.progress.write_text(json.dumps({'contract':'r68-neural-memorization-progress-v1','status':'RUNNING','configuration':cfg,'epoch':epoch,'latest':history[-1]},indent=2,sort_keys=True)+'\n')
  after=history[-1]; results.append({'configuration':cfg,'parameter_changed':before_hash!=digest(model,lambda n:ref.value_head(n) or (cfg['shared'] and not ref.explicit_policy(n))),'before':before,'after':after,'history':history})
 gates={'value_head_can_memorize':results[0]['after']['scale_ratio']>=.20 and (results[0]['after']['spearman'] or -1)>=.30,'shared_value_can_memorize':results[1]['after']['scale_ratio']>=.20 and (results[1]['after']['spearman'] or -1)>=.30,'all_gradients_nonzero':all(all(x['gradient_norm']>0 for x in r['history']) for r in results)}
 report={'contract':'r73-r89-r68-neural-value-gradient-and-memorization-probe-v1','status':'PASS','record_count':len(rows),'configurations':results,'gates':gates,'training_executed':True,'diagnostic_training_only':True,'checkpoint_written':False,'pointer_mutated':False,'search_executed':False,'next_stage':'R69_REPAIR_ARCHITECTURE_IF_MEMORIZATION_FAILS_ELSE_REPAIR_DATA_COLLECTION'}; a.result.write_text(json.dumps(report,indent=2,sort_keys=True)+'\n'); a.progress.write_text(json.dumps({'contract':'r68-neural-memorization-progress-v1','status':'PASS','result':str(a.result)},indent=2,sort_keys=True)+'\n'); print(json.dumps(report,sort_keys=True))
if __name__=='__main__':main()
