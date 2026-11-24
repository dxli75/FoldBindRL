#!/usr/bin/env python3
import argparse,copy,hashlib,json,os,random
from pathlib import Path
import numpy as np
import torch
from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import collate_packing_policy_value_inputs
from foldbindrl.training.mcts_joint_training import model_state_fingerprint
from foldbindrl.training.normalized_weighted_policy_value import normalized_weighted_loss
from run_reward_v2_training_canary import setup,targets,eval_model
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--result',type=Path,required=True);q.add_argument('--gpu',default='0');q.add_argument('--max-epochs',type=int,default=20);q.add_argument('--patience',type=int,default=4);a=q.parse_args();p=a.project.resolve();device=torch.device('cuda:'+a.gpu)
 gate=load('/tmp/a_x/121R3G_B_B_R70_R8_INDEPENDENT_VALIDATION.json')
 if gate.get('status')!='PASS' or not gate.get('canary_validation_eligible'):raise RuntimeError('R70 R8 gate is not PASS')
 pre=load('/tmp/a_x/121R3G_B_B_R70_R6_WEIGHTED_TRAINING_PREFLIGHT.json');parent=Path(pre['parent_checkpoint']);data,samples,bind,tensor_result,manifest=setup(p)
 train=[x for x in data['records'] if x['split']=='TRAIN'];val=[x for x in data['records'] if x['split']=='VALIDATION'];torch.manual_seed(20260827);np.random.seed(20260827);random.seed(20260827)
 model=load_production_policy_value_provider(parent,device=device).model
 for parameter in model.parameters():parameter.requires_grad=True
 trainable=tuple(name for name,parameter in model.named_parameters() if parameter.requires_grad);frozen=();parent_fp=model_state_fingerprint(model);before=eval_model(model,val,samples,bind,device)
 opt=torch.optim.AdamW([x for x in model.parameters() if x.requires_grad],lr=2e-5,weight_decay=1e-4);batch_size=16;total_weight=sum(float(x['sample_weight']) for x in train);best_loss=float('inf');best_state=None;best_epoch=0;stale=0;history=[]
 for epoch in range(1,a.max_epochs+1):
  rng=random.Random(20260827+epoch);order=list(range(len(train)));rng.shuffle(order);model.train();opt.zero_grad(set_to_none=True);epoch_loss=0.;grad_finite=True
  for start in range(0,len(order),batch_size):
   rr=[train[i] for i in order[start:start+batch_size]];b=collate_packing_policy_value_inputs([samples[bind[x['training_sample_id']]] for x in rr]).to(device);out=model(b);pt,vt,w=targets(rr,out,device);loss=normalized_weighted_loss(out,pt,vt,w);fraction=w.sum()/total_weight;(loss['loss']*fraction).backward();epoch_loss+=float(loss['loss'].detach())*float(fraction)
  grad=float(torch.nn.utils.clip_grad_norm_([x for x in model.parameters() if x.requires_grad],1.0));grad_finite=np.isfinite(grad)
  if not grad_finite:raise RuntimeError('nonfinite formal gradient')
  opt.step();metrics=eval_model(model,val,samples,bind,device);history.append({'epoch':epoch,'training_loss':epoch_loss,'gradient_norm':grad,'validation':metrics})
  if metrics['loss']<best_loss-1e-5:best_loss=metrics['loss'];best_epoch=epoch;best_state={k:v.detach().cpu().clone() for k,v in model.state_dict().items()};stale=0
  else:stale+=1
  if stale>=a.patience:break
 if best_state is None:raise RuntimeError('formal training produced no candidate')
 model.load_state_dict(best_state,strict=True);after=eval_model(model,val,samples,bind,device);candidate_fp=model_state_fingerprint(model)
 if candidate_fp==parent_fp:raise RuntimeError('formal candidate unchanged')
 meta={'contract':'generation4-reward-v2-weighted-formal-training-checkpoint-v1','reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','full_network_training':True,'parent_checkpoint_sha256':parent.stem,'parent_model_state_fingerprint':parent_fp,'model_state_fingerprint':candidate_fp,'training_dataset_sha256':manifest['dataset_sha256'],'tensor_authority_sha256':tensor_result['tensor_authority_sha256'],'training_record_count':len(train),'validation_record_count':len(val),'maximum_epochs':a.max_epochs,'completed_epochs':len(history),'best_epoch':best_epoch,'early_stopping_patience':a.patience,'learning_rate':2e-5,'trainable_parameter_names':list(trainable),'geometry_trunk_frozen':False,'validation_before':before,'validation_best':after,'promotion_eligible':False,'production_binding_changed':False}
 root=p/'cache/generation4_reward_v2_formal_training_candidates';root.mkdir(parents=True,exist_ok=True);tmp=root/('tmp.'+str(os.getpid())+'.pt');torch.save({'metadata':meta,'model_state_dict':best_state},tmp);ch=sha(tmp);ck=root/(ch+'.pt');os.replace(tmp,ck);ck.with_suffix('.json').write_text(json.dumps({**meta,'checkpoint_sha256':ch},sort_keys=True)+'\n')
 run={'contract':'generation4-reward-v2-weighted-formal-training-run-v1','status':'PASS','candidate_checkpoint_sha256':ch,'history':history,'best_epoch':best_epoch,'validation_before':before,'validation_best':after};rb=canonical(run);rh=hashlib.sha256(rb).hexdigest();rp=root/(rh+'.json');rp.write_bytes(rb)
 out={'contract':'stage-r70-r9-formal-reward-v2-weighted-training-v1','status':'PASS','training_executed':True,'training_record_count':len(train),'validation_record_count':len(val),'completed_epochs':len(history),'best_epoch':best_epoch,'early_stopped':len(history)<a.max_epochs,'validation_before':before,'validation_best':after,'validation_total_loss_delta':after['loss']-before['loss'],'parent_checkpoint_sha256':parent.stem,'candidate_checkpoint':str(ck),'candidate_checkpoint_sha256':ch,'formal_training_run':str(rp),'formal_training_run_sha256':rh,'candidate_quarantined':True,'promotion_executed':False,'production_binding_changed':False,'wave5_started':False,'next_stage':'R71_INDEPENDENT_FORMAL_CHECKPOINT_VALIDATION_AND_ATOMIC_PROMOTION_PREFLIGHT'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
