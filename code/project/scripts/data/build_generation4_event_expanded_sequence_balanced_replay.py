#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path
from foldbindrl.training.generation4_event_expanded_replay import build
AA=set('ACDEFGHIKLMNPQRSTVWY')
def load(p):return json.loads(Path(p).read_text())
def isseq(v):return isinstance(v,str) and len(v)>=8 and set(v.upper())<=AA
def find(o,cid):
 out=[]
 if isinstance(o,dict):
  ids={str(v) for k,v in o.items() if k in {'candidate_id','physical_candidate_id','request_id','terminal_request_id'} and v is not None}
  if cid in ids:
   for k,v in o.items():
    if 'sequence' in k.lower() and isseq(v):out.append(v)
  for v in o.values():
   if isinstance(v,(dict,list)):out+=find(v,cid)
 elif isinstance(o,list):
  for v in o:out+=find(v,cid)
 return out
def enc(x):return json.dumps(x,sort_keys=True,separators=(',',':')).encode()
def main():
 p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);p.add_argument('--result',type=Path,required=True);a=p.parse_args();project=a.project.resolve();run=project/'runs/generation4_full_waves/wave0003'
 tail=load(run/'15_replay_pool_coverage.json');cov=load(tail['next_coverage_ledger']);atomic=load(run/'14_atomic_write.json');ledger=load(atomic['exactly_once_ledger']);events={str(x['backup_event_id']):x for x in ledger['events']}
 records=[]
 for wk,rv in sorted(cov['replay_by_wave'].items(),key=lambda x:int(x[0])):
  rp=project/'cache/generation4_multi_wave_policy_value_replays'/(str(rv)+'.json');records+=load(rp)['records']
 seq={};cache={}
 for eid,e in events.items():
  fp=str(e['terminal_evaluation_fingerprint']);d=cache.setdefault(fp,load(project/'cache/mcts_portfolio_terminal_evaluations'/(fp+'.json')));hits=set(find(d,str(e['candidate_id'])))
  if len(hits)!=1:raise RuntimeError('terminal event sequence is not unique: '+eid)
  seq[eid]=next(iter(hits))
 view=build(replay_records=records,events=events,sequences=seq);payload=enc(view);digest=hashlib.sha256(payload).hexdigest();dest=project/'cache/generation4_event_expanded_sequence_balanced_replays'/(digest+'.json');dest.parent.mkdir(parents=True,exist_ok=True)
 if dest.exists() and dest.read_bytes()!=payload:raise RuntimeError('content-addressed collision')
 if not dest.exists():
  fd,tmp=tempfile.mkstemp(dir=dest.parent,prefix='.'+dest.name)
  with os.fdopen(fd,'wb') as f:f.write(payload);f.flush();os.fsync(f.fileno())
  os.replace(tmp,dest)
 out={'contract':'stage-r65-r3-event-expanded-sequence-balanced-view-v1','status':'PASS','artifact':str(dest),'artifact_sha256':digest,'record_count':view['record_count'],'unique_sequence_count':view['unique_sequence_count'],'sample_weight_sum':view['sample_weight_sum'],'historical_replay_mutated':False,'historical_rewards_preserved':True,'training_executed':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
