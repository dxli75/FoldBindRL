from __future__ import annotations
import torch

def normalized_weighted_loss(output, target_policy, target_value, sample_weight, policy_weight=1.0, value_weight=1.0):
    if sample_weight.ndim != 1 or not torch.isfinite(sample_weight).all() or (sample_weight < 0).any():
        raise ValueError('sample weights are invalid')
    denominator=sample_weight.sum().clamp_min(torch.finfo(sample_weight.dtype).eps)
    logp=torch.log_softmax(output['policy_logits'].flatten(1),dim=-1)
    policy_per=-(target_policy.flatten(1)*logp).sum(dim=-1)
    value_per=(output['value']-target_value).square()
    policy_loss=(policy_per*sample_weight).sum()/denominator
    value_loss=(value_per*sample_weight).sum()/denominator
    return {'loss':policy_weight*policy_loss+value_weight*value_loss,'policy_loss':policy_loss,'value_loss':value_loss,'weight_denominator':denominator}
