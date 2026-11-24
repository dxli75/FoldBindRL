"""Loss terms for sparse action-value supervision."""
from __future__ import annotations
from collections import defaultdict
import torch
import torch.nn.functional as F

def q_action_losses(q_action,targets,*,ranking_margin=0.02):
    if not targets:raise RuntimeError('Q action supervision is empty')
    device=q_action.device;index=torch.tensor([[x.sample_index,x.position,x.amino_acid_index] for x in targets],device=device);prediction=q_action[index[:,0],index[:,1],index[:,2]];truth=torch.tensor([x.target for x in targets],dtype=prediction.dtype,device=device);weight=torch.tensor([x.weight for x in targets],dtype=prediction.dtype,device=device)
    regression=(F.smooth_l1_loss(prediction,truth,reduction='none')*weight).sum()/weight.sum();pairs=[]
    groups=defaultdict(list)
    for i,x in enumerate(targets):groups[x.sample_index].append(i)
    for members in groups.values():
     for left in range(len(members)):
      for right in range(left+1,len(members)):
       i,j=members[left],members[right];difference=truth[i]-truth[j]
       if abs(float(difference))>=ranking_margin:pairs.append(F.softplus(-(prediction[i]-prediction[j])*torch.sign(difference)))
    ranking=torch.stack(pairs).mean() if pairs else prediction.sum()*0.0
    pred_std=prediction.std(unbiased=False);target_std=truth.std(unbiased=False);scale=(pred_std-target_std).square();center=(prediction.mean()-truth.mean()).square()
    total=regression+0.35*ranking+0.20*scale+0.10*center
    return {'total':total,'regression':regression,'within_state_ranking':ranking,'scale_calibration':scale,'center_calibration':center,'pair_count':len(pairs)}

