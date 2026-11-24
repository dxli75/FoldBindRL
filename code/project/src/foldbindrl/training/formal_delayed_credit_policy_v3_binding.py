"""Formal adapter from cumulative replay rows to the single delayed-credit Policy target."""
from __future__ import annotations
from dataclasses import dataclass
import torch
from foldbindrl.training.advantage_tilted_visit_policy_v3_objective import delayed_reward_policy_terms
BETA=1.0
PARENT_KL_WEIGHT=0.05
@dataclass(frozen=True,slots=True)
class FormalDelayedCreditPolicyTerms:
    total: torch.Tensor
    policy_cross_entropy: torch.Tensor
    parent_policy_kl: torch.Tensor
    target: torch.Tensor
def _action_index(action):return int(action['position']),int(action['amino_acid_index'])
def formal_delayed_credit_policy_terms(*,output,teacher_output,visit_target,visit_mask,rows,device):
 logits=output['policy_logits'];advantage=torch.zeros_like(logits,device=device);action_mask=torch.zeros_like(logits,dtype=torch.bool,device=device)
 if logits.shape!=visit_target.shape or visit_mask.shape!=(len(rows),):raise RuntimeError('formal V3 Policy supervision shape differs')
 for index,row in enumerate(rows):
  actions=row.get('policy_target') or []
  for action in actions:
   position,amino=_action_index(action)
   if position<0 or position>=logits.shape[1] or amino<0 or amino>=logits.shape[2]:raise RuntimeError('formal V3 Policy action index differs')
   action_mask[index,position,amino]=True;advantage[index,position,amino]=float(action.get('reward_advantage',0.0))
  if not actions:action_mask[index]=visit_target[index]>0
  values=advantage[index][action_mask[index]]
  if values.numel():
   scale=values.std(unbiased=False);advantage[index][action_mask[index]]=0 if float(scale)<1e-8 else ((values-values.mean())/scale).clamp(-2,2)
 active=action_mask&(visit_target>0)
 if bool((active.reshape(len(rows),-1).sum(-1)<=0).any()):raise RuntimeError('formal V3 row has no positive Visit-supervised action')
 terms=delayed_reward_policy_terms(policy_logits=logits,parent_policy_probability=teacher_output['policy_probability'].detach(),behavior_visit_probability=visit_target,normalized_advantage=advantage,action_mask=action_mask,beta=BETA,parent_kl_weight=PARENT_KL_WEIGHT)
 return FormalDelayedCreditPolicyTerms(terms['total'],terms['policy_cross_entropy'],terms['parent_policy_kl'],terms['target'])
