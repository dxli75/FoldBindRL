#!/usr/bin/env python3
import argparse,hashlib,json
from pathlib import Path
V='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(Path(p).read_text())
def digest(x):return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def main():
 q=argparse.ArgumentParser();q.add_argument('--search',type=Path,required=True);q.add_argument('--fanout',type=Path,required=True);q.add_argument('--terminal',type=Path,required=True);q.add_argument('--split',choices=['TRAIN','VALIDATION'],required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();s=load(a.search);f=load(a.fanout);t=load(a.terminal)
 if t.get('metric_config',{}).get('anchor_weight',0)!=0:raise RuntimeError('anchor-bearing terminal result forbidden')
 decisions={str(x['candidate_id']):x for x in t['decisions']};snaps={str(x['root_id']):x for x in s['tree_snapshots']};events=[]
 for r in f['records']:
  if not r.get('backup_ready'):continue
  d=decisions[str(r['candidate_id'])];snap=snaps[str(r['root_id'])];nodes={str(x['node_id']):x for x in snap['nodes']};node=nodes[str(r['node_id'])]
  policy=[]
  for key in node.get('child_action_keys',[]):
   pos,aa=key.split(':');policy.append({'position':int(pos),'amino_acid':aa,'amino_acid_index':'ACDEFGHIKLMNPQRSTVWY'.index(aa),'visit_probability':1.0/max(1,len(node.get('child_action_keys',[])))})
  if not policy and node.get('action_from_parent'):
   x=node['action_from_parent'];policy=[{'position':int(x['position']),'amino_acid':x['amino_acid'],'amino_acid_index':'ACDEFGHIKLMNPQRSTVWY'.index(x['amino_acid']),'visit_probability':1.0}]
  core={'request_id':r['request_id'],'node_id':r['node_id'],'decision':r['terminal_decision_fingerprint']}
  events.append({'terminal_event_id':digest(core),'reward_version':V,'anchor_contributes_to_reward':False,'boltz_score_used':False,'split':a.split,'root_id':r['root_id'],'state_snapshot_fingerprint':node['node_record_fingerprint'],'current_sequence':node['sequence'],'terminal_sequence':node['sequence'],'remaining_budget':int(node['remaining_budget']),'context_id':node['context_id'],'scaffold_id':d['scaffold_id'],'value_target':float(d.get('backup_value',2*float(d['terminal_reward'])-1)),'policy_target':policy,'terminal_reward':float(d['terminal_reward']),'terminal_decision_fingerprint':r['terminal_decision_fingerprint'],'request_id':r['request_id'],'node_id':r['node_id']})
 if not events:raise RuntimeError('no V4 reward-ready event')
 out={'contract':'generation4-reward-v4-no-anchor-native-event-adapter-v1','status':'PASS','reward_version':V,'events':events,'event_count':len(events)};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps({'status':'PASS','event_count':len(events)},sort_keys=True))
if __name__=='__main__':main()
