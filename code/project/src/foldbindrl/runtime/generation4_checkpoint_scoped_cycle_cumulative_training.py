from __future__ import annotations
import hashlib,json
from collections import Counter
from pathlib import Path
def canon(x):return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def put(root,doc):
 b=canon(doc);h=hashlib.sha256(b).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=b:raise RuntimeError('content collision')
 p.write_bytes(b);return p,h
def merge(project:Path,*,cycle_id:str,cycle_wave_index:int,historical_view:Path,lineage_authority:Path,new_records:list[dict]):
 hist=json.loads(historical_view.read_text());lineage=json.loads(lineage_authority.read_text());rows=[dict(x) for x in hist['records']]
 valid={(e['terminal_event_id'],e['terminal_sequence']) for s in lineage['sequence_records'] for e in s['lineage_edges']}
 for row in rows:
  if (str(row.get('terminal_event_id')),str(row.get('terminal_sequence'))) not in valid:raise RuntimeError('historical replay lineage unresolved')
 for row in new_records:
  for k in ('cycle_id','cycle_wave_index','root_id','tree_id','node_id','terminal_event_id','terminal_sequence','value_target'):
   if row.get(k) is None:raise RuntimeError('cycle replay provenance incomplete: '+k)
  if str(row['cycle_id'])!=cycle_id or int(row['cycle_wave_index'])!=cycle_wave_index:raise RuntimeError('cycle replay identity differs')
  rows.append(dict(row))
 counts=Counter(str(x['terminal_sequence']) for x in rows);groups=len(counts)
 for row in rows:row['sample_weight']=1.0/(groups*counts[str(row['terminal_sequence'])])
 out={'contract':'generation4-checkpoint-scoped-cycle-cumulative-sequence-balanced-training-authority-v1','status':'PASS','cycle_id':cycle_id,'completed_cycle_wave_index':cycle_wave_index,'historical_training_view':str(historical_view),'historical_lineage_authority':str(lineage_authority),'historical_record_count':len(hist['records']),'current_cycle_appended_record_count':len(new_records),'record_count':len(rows),'unique_sequence_count':groups,'sample_weight_sum':sum(x['sample_weight'] for x in rows),'historical_replay_mutated':False,'records':rows}
 return put(project/'cache/generation4_checkpoint_scoped_cycle_training_authorities',out)
