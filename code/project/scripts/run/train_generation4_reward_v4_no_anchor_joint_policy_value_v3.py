#!/usr/bin/env python3
import argparse, copy, importlib.util, json, math, random
from pathlib import Path
import numpy as np
import torch

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.training.best_eligible_step_control import BestEligibleStepSelector, STAGE_A, STAGE_B, STAGE_C
from foldbindrl.training.joint_policy_value_v3_checkpoint import model_from_parent, save_candidate
from foldbindrl.training.joint_policy_value_v2_objective import parameter_groups, value_loss, FAILURE_STAGE_INDEX
from foldbindrl.training.reward_aware_policy_v3_objective import reward_aware_policy_terms

def module(path,name):
 spec=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
def state(model):return {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
def corr(a,b,rank=False):
 a=np.asarray(a);b=np.asarray(b)
 if rank:a=np.argsort(np.argsort(a));b=np.argsort(np.argsort(b))
 return None if len(a)<2 or np.std(a)==0 or np.std(b)==0 else float(np.corrcoef(a,b)[0,1])
def evaluate(old,support,model,teacher,rows,samples,device,batch_size):
 model.eval();teacher.eval();pred=[];target=[];stage_pred=[];stage_target=[];ces=[];kls=[];supervised=0
 with torch.no_grad():
  for start in range(0,len(rows),batch_size):
   part=rows[start:start+batch_size];packed=old.batch(support,part,samples,device);out=model(packed);teacher_out=teacher(packed);pt,mask=old.policy_targets(part,out,device);ce,kl,_,_=old.policy_stats(out,teacher_out,pt,mask);n=int(mask.sum())
   if n:ces.append((float(ce),n));kls.append((float(kl),n));supervised+=n
   pred.extend(float(x) for x in out['value'].cpu());target.extend(float(x['value_target']) for x in part);stage_pred.extend(int(x) for x in out['failure_stage_logits'].argmax(-1).cpu());stage_target.extend(FAILURE_STAGE_INDEX[x['failure_stage']] for x in part)
 p=np.asarray(pred);y=np.asarray(target);sp=np.asarray(stage_pred);st=np.asarray(stage_target);viable=st==FAILURE_STAGE_INDEX['PASS'];weighted=lambda xs:sum(v*n for v,n in xs)/sum(n for _,n in xs) if xs else None
 return {'pair_count':len(rows),'policy_supervised_count':supervised,'rmse':float(np.sqrt(np.mean((p-y)**2))),'mae':float(np.mean(np.abs(p-y))),'pearson':corr(p,y),'spearman':corr(p,y,True),'viable_spearman':corr(p[viable],y[viable],True),'prediction_mean':float(p.mean()),'prediction_std':float(p.std()),'target_mean':float(y.mean()),'target_std':float(y.std()),'failure_stage_accuracy':float(np.mean(sp==st)),'policy_cross_entropy':weighted(ces),'policy_kl_from_parent':weighted(kls)}
def objective(m):return m['rmse']+0.75*m['mae']+0.35*abs(m['prediction_std']-m['target_std'])-0.05*(m['spearman'] or 0)-0.05*(m['viable_spearman'] or 0)+0.10*(1-m['failure_stage_accuracy'])
def batches(rows,batch_size,seed):
 order=list(range(len(rows)));random.Random(seed).shuffle(order)
 while True:
  for start in range(0,len(order),batch_size):yield [rows[i] for i in order[start:start+batch_size]]
  random.Random(seed+len(order)).shuffle(order)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--dataset',type=Path,required=True);ap.add_argument('--tensor-authority',type=Path,required=True);ap.add_argument('--parent-checkpoint',type=Path,required=True);ap.add_argument('--gpu',default='0');ap.add_argument('--batch-size',type=int,default=32);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();device=torch.device('cuda:'+a.gpu)
 if not torch.cuda.is_available():raise RuntimeError('CUDA unavailable')
 old=module(p/'scripts/run/train_generation4_reward_v4_no_anchor_full_network.py','v2_legacy_helpers');support=module(p/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py','v2_tensor_support');dataset,authority,samples,digests,conflicts=support.prepare(a.dataset,a.tensor_authority);rows,samples=support.collapse_model_input_equivalence(dataset['records'],samples,digests)
 if conflicts or any(x.get('failure_stage') not in FAILURE_STAGE_INDEX for x in rows):raise RuntimeError('V2 dataset supervision incomplete')
 train,validation,split=old.balanced_scaffold_split(rows);policy_train=[row for row in train if row.get('policy_target')];policy_validation=[row for row in validation if row.get('policy_target')]
 if not policy_train or not policy_validation:raise RuntimeError('Stage B requires nonempty scaffold-isolated Policy supervision in both train and validation')
 provider=load_production_policy_value_provider(a.parent_checkpoint,device=device);model,migration=model_from_parent(provider.model);model.to(device);teacher=copy.deepcopy(model).eval();[x.requires_grad_(False) for x in teacher.parameters()];groups=parameter_groups(model);seed=20260901;torch.manual_seed(seed);np.random.seed(seed);random.seed(seed)
 before=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);steps=0;history=[]
 # A: shared + Value, explicit Policy frozen.
 [x.requires_grad_(False) for x in groups['policy']];[x.requires_grad_(True) for x in groups['shared']+groups['value']];opt=torch.optim.AdamW([{'params':groups['shared'],'lr':1e-5},{'params':groups['value'],'lr':2e-4}],weight_decay=1e-4);selector=BestEligibleStepSelector(STAGE_A);stream=batches(train,a.batch_size,seed)
 for local in range(1,STAGE_A.maximum_steps+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);terms=value_loss(model(packed),part,device);terms.total.backward();torch.nn.utils.clip_grad_norm_(groups['shared']+groups['value'],5);opt.step();steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=metrics['prediction_std']>=0.15*metrics['target_std'] and metrics['failure_stage_accuracy']>=0.33 and math.isfinite(objective(metrics));selector.observe(step=local,eligible=eligible,objective=objective(metrics),state=state(model),metrics=metrics);history.extend(selector.history[-1:])
   if selector.should_stop:break
 selected_a=selector.finalize();model.load_state_dict(selected_a['state']);a_metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size)
 # B: explicit Policy only.
 [x.requires_grad_(False) for x in groups['shared']+groups['value']];[x.requires_grad_(True) for x in groups['policy']];opt=torch.optim.AdamW(groups['policy'],lr=1e-5,weight_decay=1e-4);selector=BestEligibleStepSelector(STAGE_B);stream=batches(policy_train,a.batch_size,seed+1000)
 for local in range(1,STAGE_B.maximum_steps+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);out=model(packed);pt,mask=old.policy_targets(part,out,device)
  with torch.no_grad():tout=teacher(packed)
  if not bool(mask.all()):raise RuntimeError('Policy-supervised Stage B pool emitted an unsupervised record')
  ce,kl,_,_=old.policy_stats(out,tout,pt,mask);policy_terms=reward_aware_policy_terms(output=out,teacher_output=tout,visit_target=pt,visit_mask=mask,rows=part,device=device);loss=policy_terms.total;loss.backward();torch.nn.utils.clip_grad_norm_(groups['policy'],5);opt.step();steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=metrics['policy_cross_entropy'] is not None and a_metrics['policy_cross_entropy'] is not None and metrics['policy_cross_entropy']<a_metrics['policy_cross_entropy'] and metrics['policy_kl_from_parent']<=0.10 and abs(metrics['rmse']-a_metrics['rmse'])<=1e-6;score=metrics['policy_cross_entropy']+0.25*metrics['policy_kl_from_parent'];selector.observe(step=local,eligible=eligible,objective=score,state=state(model),metrics=metrics);history.extend(selector.history[-1:])
   if selector.should_stop:break
 selected_b=selector.finalize();model.load_state_dict(selected_b['state']);b_state=state(model);b_metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size)
 # C: controlled shared joint update; fail-safe selection falls back to B.
 [x.requires_grad_(True) for x in groups['shared']+groups['value']+groups['policy']];opt=torch.optim.AdamW([{'params':groups['shared'],'lr':1e-6},{'params':groups['value'],'lr':1e-5},{'params':groups['policy'],'lr':3e-6}],weight_decay=1e-4);selector=BestEligibleStepSelector(STAGE_C);stream=batches(train,a.batch_size,seed+2000)
 for local in range(1,STAGE_C.maximum_steps+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);out=model(packed);terms=value_loss(out,part,device);pt,mask=old.policy_targets(part,out,device)
  with torch.no_grad():tout=teacher(packed)
  ce,kl,_,_=old.policy_stats(out,tout,pt,mask);policy_terms=reward_aware_policy_terms(output=out,teacher_output=tout,visit_target=pt,visit_mask=mask,rows=part,device=device);loss=terms.total+0.10*policy_terms.total;loss.backward();torch.nn.utils.clip_grad_norm_(groups['shared']+groups['value']+groups['policy'],5);opt.step();steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=metrics['rmse']<=b_metrics['rmse']*0.99 and metrics['mae']<=b_metrics['mae']*1.02 and (metrics['spearman'] or -1)>=(b_metrics['spearman'] or -1)-0.01 and metrics['policy_cross_entropy']<=b_metrics['policy_cross_entropy'] and metrics['policy_kl_from_parent']<=0.10;selector.observe(step=local,eligible=eligible,objective=objective(metrics)+0.05*metrics['policy_cross_entropy'],state=state(model),metrics=metrics);history.extend(selector.history[-1:])
   if selector.should_stop:break
 selected_c=selector.finalize(fallback_state=b_state);model.load_state_dict(selected_c['state']);after_train=evaluate(old,support,model,teacher,train,samples,device,a.batch_size);after=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);parent_meta=json.loads(a.parent_checkpoint.with_suffix('.json').read_text());checkpoint,metadata=save_candidate(project=p,model=model,parent_checkpoint=a.parent_checkpoint,parent_generation=int(parent_meta.get('generation',-1)),dataset_sha256=a.dataset.stem,tensor_authority_sha256=a.tensor_authority.stem,replay_record_count=len(rows),optimizer_step_count=steps,stage_a_best_step=selected_a['best_step'],stage_b_best_step=selected_b['best_step'],stage_c_best_step=selected_c['best_step'],stage_c_accepted=selected_c['selection']=='BEST_ELIGIBLE',training_metrics=after)
 result={'contract':'generation4-reward-v4-no-anchor-joint-policy-value-v3-training-v1','status':'PASS','training_executed':True,'migration_mode':migration,'dataset_record_count':len(dataset['records']),'unique_model_input_count':len(rows),'train_count':len(train),'validation_count':len(validation),'policy_training_record_count':len(policy_train),'policy_validation_record_count':len(policy_validation),'stage_b_policy_aware_batching':True,'stage_b_empty_policy_batch_count':0,'split':split,'before_validation':before,'stage_a_validation':a_metrics,'stage_b_validation':b_metrics,'after_train':after_train,'after_validation':after,'stage_a_best_step':selected_a['best_step'],'stage_b_best_step':selected_b['best_step'],'stage_c_best_step':selected_c['best_step'],'stage_c_accepted':selected_c['selection']=='BEST_ELIGIBLE','stage_c_selection':selected_c['selection'],'optimizer_step_count':steps,'history':history,'candidate_checkpoint':str(checkpoint),'candidate_checkpoint_sha256':checkpoint.stem,'candidate_quarantined':True,'promotion_executed':False,'next_stage':'CALLER_CONTROLLED_V2_HEALTH_GATE_AND_PROMOTION'};a.result.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
