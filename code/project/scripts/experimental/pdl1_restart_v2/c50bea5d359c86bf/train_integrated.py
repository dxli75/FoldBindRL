#!/usr/bin/env python3
import argparse, copy, hashlib, importlib.util, json, math, random, os, tempfile, time
from pathlib import Path
from types import SimpleNamespace
from supervision import value_indices, masked_value_loss
from runtime_scope import validate_scope
import numpy as np
import torch

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.training.best_eligible_step_control import BestEligibleStepSelector, STAGE_A, STAGE_B, STAGE_C
from foldbindrl.training.joint_policy_value_v3_checkpoint import model_from_parent, save_candidate as save_candidate_base
from foldbindrl.training.joint_policy_value_v2_objective import parameter_groups, value_loss, FAILURE_STAGE_INDEX
from foldbindrl.training.formal_counterfactual_policy_v3_binding import formal_counterfactual_policy_terms

def module(path,name):
 spec=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m);return m
def sha256_file(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def supervised_value_loss(output, rows, device):
 terms=masked_value_loss(output,rows,device,value_loss)
 if terms is not None:return terms
 # A graph-connected zero creates zero Value gradients and lets AdamW decay
 # unlabelled heads. Use a constant: Policy supplies the graph in this batch.
 return SimpleNamespace(total=output['value'].new_zeros(()))

def state(model):return {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
def corr(a,b,rank=False):
 a=np.asarray(a);b=np.asarray(b)
 if rank:a=np.argsort(np.argsort(a));b=np.argsort(np.argsort(b))
 return None if len(a)<2 or np.std(a)==0 or np.std(b)==0 else float(np.corrcoef(a,b)[0,1])
def evaluate(old,support,model,teacher,rows,samples,device,batch_size):
 model.eval();teacher.eval();pred=[];target=[];stage_pred=[];stage_target=[];ces=[];behavior_ces=[];kls=[];supervised=0
 with torch.no_grad():
  for start in range(0,len(rows),batch_size):
   part=rows[start:start+batch_size];packed=old.batch(support,part,samples,device);out=model(packed);teacher_out=teacher(packed);pt,mask=old.policy_targets(part,out,device);behavior_ce,_,_,_=old.policy_stats(out,teacher_out,pt,mask);n=int(mask.sum())
   if n:
    indices=mask.nonzero(as_tuple=False).flatten();supervised_rows=[part[int(i)] for i in indices.cpu()];supervised_out={'policy_logits':out['policy_logits'][indices], 'effective_action_mask':out['effective_action_mask'][indices]};supervised_teacher={'policy_probability':teacher_out['policy_probability'][indices]};policy_terms=formal_counterfactual_policy_terms(output=supervised_out,teacher_output=supervised_teacher,visit_target=pt[indices],visit_mask=torch.ones(n,dtype=torch.bool,device=device),rows=supervised_rows,device=device);ces.append((float(policy_terms.policy_cross_entropy),n));behavior_ces.append((float(behavior_ce),n));kls.append((float(policy_terms.parent_policy_kl),n));supervised+=n
   vi=value_indices(part);pred.extend(float(out['value'][i].detach().cpu()) for i in vi);target.extend(float(part[i]['value_target']) for i in vi);stage_pred.extend(int(out['failure_stage_logits'][i].argmax().detach().cpu()) for i in vi);stage_target.extend(FAILURE_STAGE_INDEX[part[i]['failure_stage']] for i in vi)
 p=np.asarray(pred);y=np.asarray(target);sp=np.asarray(stage_pred);st=np.asarray(stage_target);viable=st==FAILURE_STAGE_INDEX['PASS'];weighted=lambda xs:sum(v*n for v,n in xs)/sum(n for _,n in xs) if xs else None
 return {'pair_count':len(pred),'total_record_count':len(rows),'policy_supervised_count':supervised,'rmse':float(np.sqrt(np.mean((p-y)**2))),'mae':float(np.mean(np.abs(p-y))),'pearson':corr(p,y),'spearman':corr(p,y,True),'viable_spearman':corr(p[viable],y[viable],True),'prediction_mean':float(p.mean()),'prediction_std':float(p.std()),'target_mean':float(y.mean()),'target_std':float(y.std()),'failure_stage_accuracy':float(np.mean(sp==st)),'policy_cross_entropy':weighted(ces),'behavior_visit_cross_entropy':weighted(behavior_ces),'policy_kl_from_parent':weighted(kls)}
def objective(m):return m['rmse']+0.75*m['mae']+0.35*abs(m['prediction_std']-m['target_std'])-0.05*(m['spearman'] or 0)-0.05*(m['viable_spearman'] or 0)+0.10*(1-m['failure_stage_accuracy'])
def hard_nonregression(candidate,baseline):
 rank=lambda m: -1 if m['spearman'] is None else m['spearman']
 return candidate['rmse']<=baseline['rmse']*1.005 and candidate['failure_stage_accuracy']>=baseline['failure_stage_accuracy']-0.02 and candidate['prediction_std']>=0.15*candidate['target_std'] and rank(candidate)>=rank(baseline)-0.05
def policy_meaningfully_improved(candidate,baseline):
 threshold=max(1e-5,abs(baseline['policy_cross_entropy'])*1e-5);return candidate['policy_cross_entropy']<=baseline['policy_cross_entropy']-threshold
def batches(rows,batch_size,seed):
 order=list(range(len(rows)));random.Random(seed).shuffle(order)
 while True:
  for start in range(0,len(order),batch_size):yield [rows[i] for i in order[start:start+batch_size]]
  random.Random(seed+len(order)).shuffle(order)

def diagnostic_step(optimizer, model, stage, step, destination):
 # Record post-clipping gradients used for this step, and actual parameter deltas.
 tracked=[(n,p) for n,p in model.named_parameters() if p.requires_grad]
 before={n:p.detach().clone() for n,p in tracked}
 grads={n:None if p.grad is None else float(p.grad.detach().norm().cpu()) for n,p in tracked}
 optimizer.step()
 changes={n:float((p.detach()-before[n]).abs().max().cpu()) for n,p in tracked}
 with destination.open('a') as f:
  f.write(json.dumps({'stage':stage,'step':step,'gradient_norms_after_clipping':grads,'parameter_max_abs_changes':changes})+'\n')

def diagnostic_history(selector, baseline, stage):
 h=copy.deepcopy(selector.history[-1]);m=h['metrics']
 threshold=max(1e-5,abs(baseline['policy_cross_entropy'])*1e-5)
 h['stage']=stage
 h['gate_diagnostics']={'policy_ce_required_improvement':threshold,
 'policy_ce_observed_improvement':baseline['policy_cross_entropy']-m['policy_cross_entropy'],
 'policy_improvement_pass':policy_meaningfully_improved(m,baseline),
 'hard_nonregression_pass':hard_nonregression(m,baseline),
 'value_objective_improvement_pass':objective(m)<objective(baseline),
 'parent_kl_pass':m['policy_kl_from_parent']<=0.10,
 'rmse_pass':m['rmse']<=baseline['rmse']*1.005,
 'failure_accuracy_pass':m['failure_stage_accuracy']>=baseline['failure_stage_accuracy']-0.02,
 'prediction_spread_pass':m['prediction_std']>=0.15*m['target_std'],
 'spearman_pass':(-1 if m['spearman'] is None else m['spearman'])>=(-1 if baseline['spearman'] is None else baseline['spearman'])-0.05}
 return h

def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--run-root',type=Path,required=True);ap.add_argument('--compiled-snapshot',type=Path,required=True);ap.add_argument('--progress',type=Path,required=True);ap.add_argument('--parent-checkpoint',type=Path,required=True);ap.add_argument('--parent-generation',type=int,required=True);ap.add_argument('--gpu',default='0');ap.add_argument('--batch-size',type=int,default=32);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();device=torch.device('cuda:'+a.gpu)
 private_root=validate_scope(p,a.run_root,[a.progress,a.result,a.compiled_snapshot]);a.progress.parent.mkdir(parents=True,exist_ok=True);a.result.parent.mkdir(parents=True,exist_ok=True)
 def save_candidate(**kwargs):
  return save_candidate_base(**{**kwargs,'project':private_root})
 if not torch.cuda.is_available():raise RuntimeError('CUDA unavailable')
 old=module(p/'scripts/run/train_generation4_reward_v4_no_anchor_full_network.py','v2_legacy_helpers');support=module(p/'scripts/experimental/v3_cumulative_delayed_credit_tensor_support.py','v3_only_cumulative_support');compiled=torch.load(a.compiled_snapshot,map_location='cpu',weights_only=False);rows=compiled['rows'];samples=compiled['samples'];train=compiled['train'];validation=compiled['validation'];split=compiled['split'];policy_train=compiled['policy_train'];policy_validation=compiled['policy_validation'];dataset={'records':rows}
 if compiled.get('contract')!='PDL1_RESTART_V2_COMPILED':raise RuntimeError('Restart V2 snapshot required')
 value_train=[train[i] for i in value_indices(train)];value_validation=[validation[i] for i in value_indices(validation)]
 if not value_train or not value_validation:raise RuntimeError('Value partitions empty')
 if any(x.get('failure_stage') not in FAILURE_STAGE_INDEX for x in value_train+value_validation):raise RuntimeError('compiled supervision incomplete')
 seed=20260901;torch.manual_seed(seed);np.random.seed(seed);random.seed(seed)
 if not policy_train or not policy_validation:raise RuntimeError('Stage B requires nonempty scaffold-isolated Policy supervision in both train and validation')
 provider=load_production_policy_value_provider(a.parent_checkpoint,device=device);model,migration=model_from_parent(provider.model);model.to(device);teacher=copy.deepcopy(model).eval();
 if next(model.parameters()).device.type!='cuda':raise RuntimeError('MODEL_DEVICE is not CUDA')
 if torch.cuda.memory_allocated(device)<=0:raise RuntimeError('CUDA_MEMORY_ALLOCATED is zero after model load')
 a.progress.write_text(json.dumps({'status':'RUNNING','event':'MODEL_DEVICE','model_device':str(next(model.parameters()).device),'cuda_memory_allocated':torch.cuda.memory_allocated(device),'unix_time':time.time()},sort_keys=True)+'\n');[x.requires_grad_(False) for x in teacher.parameters()];groups=parameter_groups(model);seed=20260901
 before=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);steps=0;history=[];forward_seconds=0.0;backward_seconds=0.0
 # A: shared + Value, explicit Policy frozen.
 [x.requires_grad_(False) for x in groups['policy']];[x.requires_grad_(True) for x in groups['shared']+groups['value']];opt=torch.optim.AdamW([{'params':groups['shared'],'lr':1e-5},{'params':groups['value'],'lr':2e-4}],weight_decay=1e-4);selector=BestEligibleStepSelector(STAGE_A);selector.observe(step=0,eligible=True,objective=objective(before),state=state(model),metrics=before);stream=batches(value_train,a.batch_size,seed);a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_A_START','step':0,'unix_time':time.time()},sort_keys=True)+'\n')
 for local in range(1,min(STAGE_A.maximum_steps,50)+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);tick=time.perf_counter();stage_out=model(packed);torch.cuda.synchronize(device);forward_seconds+=time.perf_counter()-tick;terms=value_loss(stage_out,part,device);tick=time.perf_counter();terms.total.backward();torch.cuda.synchronize(device);backward_seconds+=time.perf_counter()-tick;torch.nn.utils.clip_grad_norm_(groups['shared']+groups['value'],5);diagnostic_step(opt,model,'A',local,a.result.parent/'optimizer_diagnostics.jsonl');steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=math.isfinite(objective(metrics)) and hard_nonregression(metrics,before) and objective(metrics)<objective(before);selector.observe(step=local,eligible=eligible,objective=objective(metrics),state=state(model),metrics=metrics);history.append(diagnostic_history(selector,before,'A'))
   if selector.should_stop:break
 selected_a=selector.finalize();model.load_state_dict(selected_a['state']);a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_A_END','step':selected_a['best_step'],'unix_time':time.time()},sort_keys=True)+'\n');a_metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size)
 # B: attempt Policy update, with exact Stage-A step-0 as the always-valid fallback.
 stage_a_state=state(model);selector=BestEligibleStepSelector(STAGE_B);selector.observe(step=0,eligible=True,objective=a_metrics['policy_cross_entropy'],state=stage_a_state,metrics=a_metrics);a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_B_START','step':0,'unix_time':time.time()},sort_keys=True)+'\n')
 [x.requires_grad_(False) for x in groups['shared']+groups['value']];[x.requires_grad_(True) for x in groups['policy']];opt=torch.optim.AdamW(groups['policy'],lr=1e-6,weight_decay=1e-4);stream=batches(policy_train,a.batch_size,seed+1000)
 for local in range(1,min(STAGE_B.maximum_steps,50)+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);tick=time.perf_counter();out=model(packed);torch.cuda.synchronize(device);forward_seconds+=time.perf_counter()-tick;pt,mask=old.policy_targets(part,out,device)
  with torch.no_grad():tout=teacher(packed)
  indices=mask.nonzero(as_tuple=False).flatten();supervised_rows=[part[int(i)] for i in indices.cpu()];policy_terms=formal_counterfactual_policy_terms(output={'policy_logits':out['policy_logits'][indices], 'effective_action_mask':out['effective_action_mask'][indices]},teacher_output={'policy_probability':tout['policy_probability'][indices]},visit_target=pt[indices],visit_mask=torch.ones(len(indices),dtype=torch.bool,device=device),rows=supervised_rows,device=device);tick=time.perf_counter();policy_terms.total.backward();torch.cuda.synchronize(device);backward_seconds+=time.perf_counter()-tick;torch.nn.utils.clip_grad_norm_(groups['policy'],5);diagnostic_step(opt,model,'B',local,a.result.parent/'optimizer_diagnostics.jsonl');steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=policy_meaningfully_improved(metrics,a_metrics) and metrics['policy_kl_from_parent']<=0.10 and hard_nonregression(metrics,a_metrics);selector.observe(step=local,eligible=eligible,objective=metrics['policy_cross_entropy'],state=state(model),metrics=metrics);history.append(diagnostic_history(selector,a_metrics,'B'));a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_B_EVAL','step':local,'eligible':eligible,'unix_time':time.time()},sort_keys=True)+'\n')
   if selector.should_stop:break
 selected_b=selector.finalize(fallback_state=stage_a_state);model.load_state_dict(selected_b['state']);b_state=state(model);b_metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);b_event='STAGE_B_UPDATED' if selected_b['best_step'] else 'STAGE_B_ZERO_STEP_FALLBACK';a.progress.write_text(json.dumps({'status':'RUNNING','event':b_event,'step':selected_b['best_step'],'unix_time':time.time()},sort_keys=True)+'\n')
 # C: controlled shared joint update; fail-safe selection falls back to B.
 [x.requires_grad_(True) for x in groups['shared']+groups['value']+groups['policy']];opt=torch.optim.AdamW([{'params':groups['shared'],'lr':1e-6},{'params':groups['value'],'lr':1e-5},{'params':groups['policy'],'lr':3e-6}],weight_decay=1e-4);selector=BestEligibleStepSelector(STAGE_C);selector.observe(step=0,eligible=True,objective=objective(b_metrics)+0.05*b_metrics['policy_cross_entropy'],state=b_state,metrics=b_metrics);stream=batches(train,a.batch_size,seed+2000);a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_C_START','step':0,'unix_time':time.time()},sort_keys=True)+'\n')
 for local in range(1,min(STAGE_C.maximum_steps,50)+1):
  part=next(stream);packed=old.batch(support,part,samples,device);model.train();opt.zero_grad(set_to_none=True);tick=time.perf_counter();out=model(packed);torch.cuda.synchronize(device);forward_seconds+=time.perf_counter()-tick;terms=supervised_value_loss(out,part,device);pt,mask=old.policy_targets(part,out,device)
  with torch.no_grad():tout=teacher(packed)
  ce,kl,_,_=old.policy_stats(out,tout,pt,mask)
  if bool(mask.any()):
   indices=mask.nonzero(as_tuple=False).flatten();supervised_rows=[part[int(i)] for i in indices.cpu()];supervised_out={'policy_logits':out['policy_logits'][indices], 'effective_action_mask':out['effective_action_mask'][indices]};supervised_teacher={'policy_probability':tout['policy_probability'][indices]};policy_terms=formal_counterfactual_policy_terms(output=supervised_out,teacher_output=supervised_teacher,visit_target=pt[indices],visit_mask=torch.ones(len(indices),dtype=torch.bool,device=device),rows=supervised_rows,device=device);loss=terms.total+0.10*policy_terms.total
  else:loss=terms.total
  tick=time.perf_counter();loss.backward();torch.cuda.synchronize(device);backward_seconds+=time.perf_counter()-tick;torch.nn.utils.clip_grad_norm_(groups['shared']+groups['value']+groups['policy'],5);diagnostic_step(opt,model,'C',local,a.result.parent/'optimizer_diagnostics.jsonl');steps+=1
  if selector.evaluation_due(local):
   metrics=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);eligible=math.isfinite(objective(metrics)) and metrics['policy_kl_from_parent']<=0.10 and hard_nonregression(metrics,b_metrics) and (objective(metrics)<objective(b_metrics) or policy_meaningfully_improved(metrics,b_metrics));selector.observe(step=local,eligible=eligible,objective=objective(metrics)+0.05*metrics['policy_cross_entropy'],state=state(model),metrics=metrics);history.append(diagnostic_history(selector,b_metrics,'C'))
   if selector.should_stop:break
 selected_c=selector.finalize(fallback_state=b_state);model.load_state_dict(selected_c['state']);a.progress.write_text(json.dumps({'status':'RUNNING','event':'STAGE_C_END','step':selected_c['best_step'],'selection':selected_c['selection'],'unix_time':time.time()},sort_keys=True)+'\n');a.progress.write_text(json.dumps({'status':'RUNNING','event':'VALIDATION_START','unix_time':time.time()},sort_keys=True)+'\n');after_train=evaluate(old,support,model,teacher,train,samples,device,a.batch_size);after=evaluate(old,support,model,teacher,validation,samples,device,a.batch_size);a.progress.write_text(json.dumps({'status':'RUNNING','event':'VALIDATION_END','unix_time':time.time()},sort_keys=True)+'\n');parent_meta=json.loads(a.parent_checkpoint.with_suffix('.json').read_text());checkpoint,metadata=save_candidate(project=p,model=model,parent_checkpoint=a.parent_checkpoint,parent_generation=a.parent_generation,dataset_sha256=sha256_file(a.compiled_snapshot),tensor_authority_sha256=sha256_file(a.compiled_snapshot),replay_record_count=len(rows),optimizer_step_count=steps,stage_a_best_step=selected_a['best_step'],stage_b_best_step=selected_b['best_step'],stage_c_best_step=selected_c['best_step'],stage_c_accepted=selected_c['selection']=='BEST_ELIGIBLE',training_metrics=after)
 result={'policy_normalization_domain':'FULL_EFFECTIVE_LEGAL_ACTIONS','contract':'generation4-v3-counterfactual-training-v1','status':'PASS','training_executed':True,'migration_mode':migration,'compiled_snapshot':str(a.compiled_snapshot),'compiled_snapshot_sha256':sha256_file(a.compiled_snapshot),'model_device':str(next(model.parameters()).device),'cuda_memory_allocated':torch.cuda.memory_allocated(device),'forward_seconds':forward_seconds,'backward_seconds':backward_seconds,'dataset_record_count':len(dataset['records']),'unique_model_input_count':len(rows),'train_count':len(train),'validation_count':len(validation),'policy_training_record_count':len(policy_train),'policy_validation_record_count':len(policy_validation),'stage_b_policy_aware_batching':True,'stage_b_empty_policy_batch_count':0,'split':split,'before_validation':before,'stage_a_validation':a_metrics,'stage_b_validation':b_metrics,'after_train':after_train,'after_validation':after,'stage_a_best_step':selected_a['best_step'],'stage_b_best_step':selected_b['best_step'],'stage_c_best_step':selected_c['best_step'],'stage_c_accepted':selected_c['selection']=='BEST_ELIGIBLE','stage_c_selection':selected_c['selection'],'optimizer_step_count':steps,'history':history,'candidate_checkpoint':str(checkpoint),'candidate_checkpoint_sha256':checkpoint.stem,'candidate_quarantined':True,'promotion_executed':False,'gate_contract':'UNIFIED_STAGE_AND_FINAL_NONINFERIORITY_V1','rmse_relative_margin':0.005,'failure_accuracy_absolute_margin':0.02,'spearman_absolute_margin':0.05,'policy_ce_minimum_absolute_improvement':1e-5,'next_stage':'CALLER_CONTROLLED_V2_HEALTH_GATE_AND_PROMOTION'};a.result.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
