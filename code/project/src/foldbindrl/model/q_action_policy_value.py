"""State-, residue-, and action-aware isolated Q extension for V2."""
from __future__ import annotations
import torch
from torch import nn
from foldbindrl.model.three_class_conditional_policy_value import ThreeClassConditionalPolicyValueNetwork

class QActionPolicyValueNetwork(nn.Module):
    architecture = "packing-aware-three-class-conditional-q-action-v2"
    failure_stage_classes = ThreeClassConditionalPolicyValueNetwork.failure_stage_classes
    def __init__(self, base_network: ThreeClassConditionalPolicyValueNetwork | None = None) -> None:
        super().__init__(); self.base_network=base_network or ThreeClassConditionalPolicyValueNetwork()
        # Stable public-tensor summary: residue mean(50)+packing(7)+pose(4)
        # + state(2)+base value(1)+packing value delta(1).
        self.q_state_projection=nn.Sequential(nn.LayerNorm(65),nn.Linear(65,32),nn.GELU())
        self.q_residue_projection=nn.Sequential(nn.LayerNorm(50),nn.Linear(50,16),nn.GELU())
        self.q_amino_acid_embedding=nn.Embedding(20,8)
        self.q_action_head=nn.Sequential(nn.LayerNorm(60),nn.Linear(60,32),nn.GELU(),nn.Linear(32,1))
        nn.init.zeros_(self.q_action_head[-1].weight);nn.init.zeros_(self.q_action_head[-1].bias)
    def forward(self,batch):
        base=self.base_network(batch);logits=base['policy_logits'];probability=base['policy_probability'];mask=base.get('effective_action_mask')
        if mask is None:mask=getattr(batch,'effective_action_mask',None)
        if mask is None:mask=getattr(batch,'packing_action_mask',None)
        if mask is None:mask=batch.base.state_action_mask
        mask=mask.bool();b,l,a=logits.shape
        features=batch.base.binder_features;valid=batch.base.binder_valid_mask.bool()
        while valid.ndim>2:valid=valid.any(-1)
        weight=valid.unsqueeze(-1).to(features.dtype);residue_mean=(features*weight).sum(1)/weight.sum(1).clamp_min(1.0)
        summary=torch.cat((residue_mean,batch.packing_state_features,batch.base.pose_features[:,12:16],batch.base.state_features,base['value'].unsqueeze(-1),base['packing_value_delta'].unsqueeze(-1)),dim=-1)
        if summary.shape[-1]!=65:raise RuntimeError('stable Q state summary dimension differs: '+str(tuple(summary.shape)))
        state=self.q_state_projection(summary)[:,None,None,:].expand(b,l,a,32)
        residue=self.q_residue_projection(batch.base.binder_features)[:,:,None,:].expand(b,l,a,16)
        amino=self.q_amino_acid_embedding.weight[None,None,:,:].expand(b,l,a,8)
        value=base['value'][:,None,None].expand_as(logits);passed=base['pass_probability'][:,None,None].expand_as(logits);legal_logits=logits.masked_fill(~mask,0.0);scale=legal_logits.detach().abs().amax(dim=(-2,-1),keepdim=True).clamp_min(1.0)
        scalar=torch.stack((value,passed,probability,legal_logits/scale),dim=-1);features=torch.cat((state,residue,amino,scalar),dim=-1);delta=torch.tanh(self.q_action_head(features).squeeze(-1));q=(value+delta).clamp(-1.0,1.0).masked_fill(~mask,0.0)
        return {**base,'q_action':q,'q_action_mask':mask,'q_action_advantage':delta.masked_fill(~mask,0.0)}
    def load_v2_state_dict_strict(self,state_dict):self.base_network.load_state_dict(state_dict,strict=True)
