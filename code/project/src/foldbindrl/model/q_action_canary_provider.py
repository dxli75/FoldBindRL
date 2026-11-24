"""Strict inference provider for quarantined Q-action canaries."""
from __future__ import annotations
import hashlib,json
from dataclasses import dataclass
from pathlib import Path
import torch
from foldbindrl.model.q_action_policy_value import QActionPolicyValueNetwork
CONTRACT='r148-held-out-q-action-v2-canary-checkpoint-v1'
@dataclass
class QActionCanaryProvider:
 model: torch.nn.Module
 metadata: dict
 device: torch.device
 def predict(self,batch):
  with torch.inference_mode():return self.model(batch.to(self.device))
def load_q_action_canary(path,device='cpu'):
 path=Path(path).resolve();digest=hashlib.sha256(path.read_bytes()).hexdigest()
 if path.stem!=digest:raise RuntimeError('Q canary content address differs')
 side=json.loads(path.with_suffix('.json').read_text())
 if side.get('contract')!=CONTRACT or side.get('checkpoint_sha256')!=digest or side.get('architecture')!=QActionPolicyValueNetwork.architecture:raise RuntimeError('Q canary metadata differs')
 payload=torch.load(path,map_location='cpu',weights_only=False);model=QActionPolicyValueNetwork();model.load_state_dict(payload['model_state_dict'],strict=True);model.to(torch.device(device)).eval();return model,side
def load_q_action_canary_provider(path,device='cpu'):
 model,metadata=load_q_action_canary(path,device=device);return QActionCanaryProvider(model,metadata,torch.device(device))

