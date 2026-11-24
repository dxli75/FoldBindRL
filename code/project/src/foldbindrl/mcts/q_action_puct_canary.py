"""Pure isolated Q-guided PUCT scoring; production executor is not modified."""
from __future__ import annotations
import math
def q_guided_puct_score(*,child_mean_value,action_q,prior,parent_visits,child_visits,c_puct,q_weight=0.5):
 values=(child_mean_value,prior,parent_visits,child_visits,c_puct,q_weight)
 if not all(math.isfinite(float(x)) for x in values):raise ValueError('non-finite Q-PUCT input')
 if action_q is None:return float(child_mean_value)+float(c_puct)*float(prior)*math.sqrt(max(1.0,float(parent_visits)))/(1.0+float(child_visits))
 if not math.isfinite(float(action_q)):raise ValueError('non-finite action Q')
 if not 0.0<=q_weight<=1.0:raise ValueError('q_weight outside [0,1]')
 exploitation=(1.0-q_weight)*float(child_mean_value)+q_weight*float(action_q)
 exploration=float(c_puct)*float(prior)*math.sqrt(max(1.0,float(parent_visits)))/(1.0+float(child_visits))
 return exploitation+exploration
def action_index(action):
 if isinstance(action,dict):position=action.get('position_index',action.get('position'));amino=action.get('amino_acid_index')
 else:position=getattr(action,'position_index',getattr(action,'position',None));amino=getattr(action,'amino_acid_index',None)
 position,amino=int(position),int(amino)
 if position<0 or not 0<=amino<20:raise ValueError('action index outside Q tensor')
 return position,amino

