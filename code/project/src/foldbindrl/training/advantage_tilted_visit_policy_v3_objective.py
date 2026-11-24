"""Single-target V3 Policy objective with flattened position x amino-acid actions."""
from __future__ import annotations
import torch

def _flat(tensor):return tensor.reshape(tensor.shape[0],-1)
def advantage_tilted_visit_target(behavior_visit_probability,normalized_advantage,action_mask,beta,clip=2.0):
 shape=behavior_visit_probability.shape;visit=_flat(behavior_visit_probability.float());advantage=_flat(normalized_advantage.float()).clamp(-float(clip),float(clip));mask=_flat(action_mask.bool())&torch.isfinite(visit)&torch.isfinite(advantage)&(visit>0);visit=torch.where(mask,visit.clamp_min(0),torch.zeros_like(visit));total=visit.sum(-1,keepdim=True)
 if bool((total<=0).any()):raise RuntimeError('advantage tilted target contains a sample with no positive global Visit mass')
 visit=visit/total;logits=torch.where(mask,visit.clamp_min(torch.finfo(visit.dtype).tiny).log()+float(beta)*advantage,torch.full_like(visit,-torch.inf));target=torch.softmax(logits,-1);target=torch.where(mask,target,torch.zeros_like(target));return (target/target.sum(-1,keepdim=True)).reshape(shape)
def masked_policy_cross_entropy(policy_logits,target,action_mask,sample_weight=None):
 logits=_flat(policy_logits.float());target=_flat(target.float());mask=_flat(action_mask.bool());logp=torch.log_softmax(logits.masked_fill(~mask,-torch.inf),-1);per=-(target*torch.where(mask,logp,torch.zeros_like(logp))).sum(-1)
 if sample_weight is None:return per.mean()
 weight=sample_weight.float().reshape(-1);denominator=weight.sum()
 if float(denominator.detach())<=0:raise RuntimeError('Policy sample weight is empty')
 return (per*weight).sum()/denominator
def parent_policy_kl(policy_logits,parent_policy_probability,action_mask):
 logits=_flat(policy_logits.float());mask=_flat(action_mask.bool());child_log=torch.log_softmax(logits.masked_fill(~mask,-torch.inf),-1);parent=torch.where(mask,_flat(parent_policy_probability.float()).clamp_min(0),torch.zeros_like(logits));parent=parent/parent.sum(-1,keepdim=True).clamp_min(torch.finfo(parent.dtype).tiny);parent_log=torch.where(mask&(parent>0),parent.clamp_min(torch.finfo(parent.dtype).tiny).log(),torch.zeros_like(parent));return torch.where(mask&(parent>0),parent*(parent_log-child_log),torch.zeros_like(parent)).sum(-1).mean()
def delayed_reward_policy_terms(policy_logits,parent_policy_probability,behavior_visit_probability,normalized_advantage,action_mask,beta,sample_weight=None,parent_kl_weight=0.05):
 target=advantage_tilted_visit_target(behavior_visit_probability,normalized_advantage,action_mask,beta);ce=masked_policy_cross_entropy(policy_logits,target,action_mask,sample_weight);kl=parent_policy_kl(policy_logits,parent_policy_probability,action_mask);return {'total':ce+float(parent_kl_weight)*kl,'policy_cross_entropy':ce,'parent_policy_kl':kl,'target':target}
