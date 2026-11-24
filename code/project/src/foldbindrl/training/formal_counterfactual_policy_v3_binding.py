"""Policy objective consuming already shrunk and clipped same-state advantages."""
from dataclasses import dataclass
import torch
from foldbindrl.training.advantage_tilted_visit_policy_v3_objective import delayed_reward_policy_terms
BETA=1.0;PARENT_KL_WEIGHT=0.05
@dataclass(frozen=True,slots=True)
class FormalCounterfactualPolicyTerms:
 total:torch.Tensor;policy_cross_entropy:torch.Tensor;parent_policy_kl:torch.Tensor;target:torch.Tensor
def formal_counterfactual_policy_terms(*,output,teacher_output,visit_target,visit_mask,rows,device):
 logits=output['policy_logits'];advantage=torch.zeros_like(logits,device=device);mask=torch.zeros_like(logits,dtype=torch.bool,device=device)
 if logits.shape!=visit_target.shape or visit_mask.shape!=(len(rows),):raise RuntimeError('counterfactual Policy supervision shape differs')
 for i,row in enumerate(rows):
  actions=row.get('policy_target') or []
  for action in actions:
   p=int(action['position']);aa=int(action['amino_acid_index']);mask[i,p,aa]=True;value=float(action.get('reward_advantage',0.0))
   if not -2.0<=value<=2.0:raise RuntimeError('counterfactual advantage outside clipped range')
   advantage[i,p,aa]=value
  if not actions:mask[i]=visit_target[i]>0
 effective=output.get('effective_action_mask')
 if effective is None or effective.shape!=logits.shape or effective.dtype!=torch.bool:raise RuntimeError('Explicit effective action mask required')
 if not bool(effective.reshape(len(rows),-1).any(-1).all()):raise RuntimeError('Empty legal domain')
 if not bool(torch.isfinite(visit_target).all()) or bool((visit_target<0).any()):raise RuntimeError('Invalid Visit target')
 if bool(((visit_target>0)&~effective).any()):raise RuntimeError('Visit mass outside legal domain')
 if bool((torch.abs(visit_target.reshape(len(rows),-1).sum(-1)-1)>1e-4).any()):raise RuntimeError('Unnormalized Visit target')
 mask=effective
 active=mask&(visit_target>0)
 if bool((active.reshape(len(rows),-1).sum(-1)<=0).any()):raise RuntimeError('counterfactual row has no Visit action')
 terms=delayed_reward_policy_terms(policy_logits=logits,parent_policy_probability=teacher_output['policy_probability'].detach(),behavior_visit_probability=visit_target,normalized_advantage=advantage,action_mask=mask,beta=BETA,parent_kl_weight=PARENT_KL_WEIGHT)
 return FormalCounterfactualPolicyTerms(terms['total'],terms['policy_cross_entropy'],terms['parent_policy_kl'],terms['target'])
