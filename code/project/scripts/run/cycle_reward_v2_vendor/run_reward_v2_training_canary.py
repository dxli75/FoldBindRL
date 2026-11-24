#!/usr/bin/env python3
import argparse, hashlib, json, os, random
from pathlib import Path
import numpy as np
import torch
from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample,collate_packing_policy_value_inputs
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInput
from foldbindrl.training.mcts_joint_training import freeze_geometry_trunk_and_enable_heads,model_state_fingerprint
from foldbindrl.training.normalized_weighted_policy_value import normalized_weighted_loss
BASE=('binder_features','binder_coordinates','target_anchor_features','target_anchor_coordinates','interaction_opportunity','legal_action_mask','state_action_mask','pose_features','state_features','binder_valid_mask','target_anchor_valid_mask')
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def setup(project):
 r=load('/tmp/a_x/121R3G_B_B_R70_R5_R1_DYNAMIC_TENSORS.json');m=load(r['tensor_authority']);z=np.load(r['tensor_archive'],allow_pickle=False)
 candidates=[project/'cache/generation4_single_iteration_reward_v3_datasets'/(m['dataset_sha256']+'.json'),project/'cache/generation4_reward_v2_dynamic_state_training_datasets'/(m['dataset_sha256']+'.json')]
 resolved=[x for x in candidates if x.is_file()]
 if len(resolved)!=1:raise RuntimeError('training dataset namespace unresolved: '+str([str(x) for x in resolved]))
 d=load(resolved[0]);samples={}
 for row in m['records']:
  tid=str(row.get('tensor_root_id') or row['root_id']);vals={k:z[tid+'__'+k] for k in BASE};base=PolicyValueInput(**vals,input_fingerprint=row['input_fingerprint']);samples[tid]=PackingAwarePolicyValueSample(PolicyValueSample(tid,row['source_context_id'],tid,tid,base),z[tid+'__packing_action_mask'],z[tid+'__packing_action_features'],z[tid+'__packing_state_features'],row['packing_feature_fingerprint'],z[tid+'__proposal_action_mask'],bool(z[tid+'__packing_features_current'][0]),'MATERIALIZED')
 bind={x['training_sample_id']:x['tensor_root_id'] for x in m['state_bindings']};return d,samples,bind,r,m
def targets(rows,out,device):
 pol=torch.zeros_like(out['policy_probability'])
 for i,row in enumerate(rows):
  for x in row['policy_target']:pol[i,int(x['position']),int(x['amino_acid_index'])]=float(x['visit_probability'])
 if torch.count_nonzero(pol.masked_select(~out['effective_action_mask'])):raise RuntimeError('masked policy target')
 return pol,torch.tensor([float(x['value_target']) for x in rows],device=device),torch.tensor([float(x['sample_weight']) for x in rows],device=device)
def eval_model(model,rows,samples,bind,device,batch=32):
 model.eval();num={'loss':0.,'policy_loss':0.,'value_loss':0.};den=0.
 with torch.no_grad():
  for i in range(0,len(rows),batch):
   rr=rows[i:i+batch];b=collate_packing_policy_value_inputs([samples[bind[x['training_sample_id']]] for x in rr]).to(device);o=model(b);pt,vt,w=targets(rr,o,device);ls=normalized_weighted_loss(o,pt,vt,w);wd=float(w.sum());den+=wd
   for k in num:num[k]+=float(ls[k])*wd
 return {k:v/den for k,v in num.items()}
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--gpu',default='0');q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();device=torch.device('cuda:'+a.gpu)
 if not torch.cuda.is_available():raise RuntimeError('CUDA unavailable')
 pre=load('/tmp/a_x/121R3G_B_B_R70_R6_WEIGHTED_TRAINING_PREFLIGHT.json');parent=Path(pre['parent_checkpoint']);data,samples,bind,tensor_result,manifest=setup(p)
 torch.manual_seed(20260827);np.random.seed(20260827);random.seed(20260827);provider=load_production_policy_value_provider(parent,device=device);model=provider.model;trainable,frozen=freeze_geometry_trunk_and_enable_heads(model);before_fp=model_state_fingerprint(model)
 train=[x for x in data['records'] if x['split']=='TRAIN'];val=[x for x in data['records'] if x['split']=='VALIDATION'];before=eval_model(model,val,samples,bind,device)
 opt=torch.optim.AdamW([x for x in model.parameters() if x.requires_grad],lr=1e-5,weight_decay=1e-4);model.train();order=list(range(len(train)));steps=8;batch_size=16;losses=[];gradmax=0.
 for step in range(steps):
  start=(step*batch_size)%len(order);ids=(order+order)[start:start+batch_size];rr=[train[i] for i in ids];b=collate_packing_policy_value_inputs([samples[bind[x['training_sample_id']]] for x in rr]).to(device);o=model(b);pt,vt,w=targets(rr,o,device);ls=normalized_weighted_loss(o,pt,vt,w);opt.zero_grad(set_to_none=True);ls['loss'].backward();gn=float(torch.nn.utils.clip_grad_norm_([x for x in model.parameters() if x.requires_grad],1.0));gradmax=max(gradmax,gn)
  if not np.isfinite(gn):raise RuntimeError('nonfinite gradient')
  opt.step();losses.append(float(ls['loss'].detach()))
 after=eval_model(model,val,samples,bind,device);after_fp=model_state_fingerprint(model)
 if before_fp==after_fp:raise RuntimeError('canary parameters unchanged')
 meta={'contract':'generation4-reward-v2-weighted-training-canary-checkpoint-v1','parent_checkpoint_sha256':parent.stem,'training_dataset_sha256':manifest['dataset_sha256'],'tensor_authority_sha256':tensor_result['tensor_authority_sha256'],'steps':steps,'learning_rate':1e-5,'trainable_parameter_names':list(trainable),'geometry_trunk_frozen':True,'model_state_fingerprint':after_fp,'validation_before':before,'validation_after':after,'promotion_eligible':False,'production_binding_changed':False}
 payload={'metadata':meta,'model_state_dict':{k:v.detach().cpu() for k,v in model.state_dict().items()}};root=p/'cache/generation4_reward_v2_training_canaries';root.mkdir(parents=True,exist_ok=True);tmp=root/('tmp.'+str(os.getpid())+'.pt');torch.save(payload,tmp);ch=sha(tmp);ck=root/(ch+'.pt');os.replace(tmp,ck);side=ck.with_suffix('.json');side.write_text(json.dumps({**meta,'checkpoint_sha256':ch},sort_keys=True)+'\n')
 out={'contract':'stage-r70-r7-gpu3-reward-v2-weighted-training-canary-v1','status':'PASS','physical_gpu_id':3,'training_steps':steps,'training_record_count':len(train),'validation_record_count':len(val),'trainable_parameter_count':len(trainable),'frozen_parameter_count':len(frozen),'maximum_gradient_norm':gradmax,'first_training_loss':losses[0],'last_training_loss':losses[-1],'validation_before':before,'validation_after':after,'parent_model_state_fingerprint':before_fp,'candidate_model_state_fingerprint':after_fp,'candidate_checkpoint':str(ck),'candidate_checkpoint_sha256':ch,'candidate_quarantined':True,'promotion_eligible':False,'production_binding_changed':False,'production_checkpoint_written':False,'wave5_started':False,'next_stage':'R70_R8_INDEPENDENT_CANDIDATE_CHECKPOINT_VALIDATION_AND_PROMOTION_PREFLIGHT'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
