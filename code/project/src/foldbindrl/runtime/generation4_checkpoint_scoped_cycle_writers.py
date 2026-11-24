from __future__ import annotations
import hashlib,json
from pathlib import Path
def canon(x):return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def write_ca(root:Path,doc:dict):
 b=canon(doc);h=hashlib.sha256(b).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=b:raise RuntimeError('content address collision')
 p.write_bytes(b);return p,h
def event_id(cycle_id,wave_index,tree_id,node_id):return hashlib.sha256(f'{cycle_id}:{wave_index}:{tree_id}:{node_id}'.encode()).hexdigest()
def commit_atomic(project:Path,*,cycle_id:str,cycle_wave_index:int,checkpoint_sha256:str,records:list[dict]):
 seen=set();events=[]
 for r in records:
  for k in ('root_id','tree_id','node_id','initial_sequence','terminal_sequence','value_target'):
   if r.get(k) is None:raise RuntimeError('atomic lineage incomplete: '+k)
  eid=event_id(cycle_id,cycle_wave_index,str(r['tree_id']),str(r['node_id']))
  if eid in seen:raise RuntimeError('duplicate event inside transaction')
  seen.add(eid);events.append({**r,'cycle_id':cycle_id,'cycle_wave_index':cycle_wave_index,'checkpoint_sha256':checkpoint_sha256,'backup_event_id':eid})
 doc={'contract':'generation4-checkpoint-scoped-cycle-exactly-once-ledger-v1','status':'PASS','cycle_id':cycle_id,'cycle_wave_index':cycle_wave_index,'checkpoint_sha256':checkpoint_sha256,'event_count':len(events),'events':events}
 return write_ca(project/'cache/generation4_checkpoint_scoped_cycle_exactly_once_ledgers',doc)
def commit_replay_coverage(project:Path,*,cycle_id:str,cycle_wave_index:int,checkpoint_sha256:str,atomic_ledger:Path,records:list[dict],prior_coverage:dict|None):
 if prior_coverage and prior_coverage.get('cycle_id')!=cycle_id:raise RuntimeError('cross-cycle coverage merge forbidden')
 prior=dict((prior_coverage or {}).get('replay_by_cycle_wave',{}));key=str(cycle_wave_index)
 replay={'contract':'generation4-checkpoint-scoped-cycle-policy-value-replay-v1','status':'PASS','cycle_id':cycle_id,'cycle_wave_index':cycle_wave_index,'checkpoint_sha256':checkpoint_sha256,'atomic_ledger':str(atomic_ledger),'record_count':len(records),'records':records}
 rp,rh=write_ca(project/'cache/generation4_checkpoint_scoped_cycle_policy_value_replays',replay)
 if key in prior and prior[key]!=rh:raise RuntimeError('cycle wave replay already committed with different content')
 prior[key]=rh
 coverage={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':cycle_id,'completed_cycle_wave_index':cycle_wave_index,'next_cycle_wave_index':cycle_wave_index+1,'checkpoint_sha256':checkpoint_sha256,'replay_by_cycle_wave':prior,'historical_global_replay_mutated':False}
 cp,ch=write_ca(project/'cache/generation4_checkpoint_scoped_cycle_coverage_ledgers',coverage);return rp,rh,cp,ch
