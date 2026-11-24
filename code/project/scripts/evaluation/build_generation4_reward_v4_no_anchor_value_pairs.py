#!/usr/bin/env python3
import argparse,hashlib,json,statistics
from pathlib import Path
V="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
def load(p):return json.loads(Path(p).read_text())
def main():
 q=argparse.ArgumentParser();q.add_argument('--search',type=Path,required=True);q.add_argument('--fanout',type=Path,required=True);q.add_argument('--terminal',type=Path,required=True);q.add_argument('--checkpoint-sha256',required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();s=load(a.search);f=load(a.fanout);t=load(a.terminal)
 if t.get('metric_config',{}).get('anchor_weight',0)!=0:raise RuntimeError('anchor-bearing terminal objective forbidden')
 snaps={str(x['root_id']):x for x in s.get('tree_snapshots',[])};decisions={str(x['candidate_id']):x for x in t.get('decisions',[])};pairs=[];seen=set()
 for row in f.get('records',[]):
  if not row.get('backup_ready'):continue
  rid=str(row['root_id']);nid=str(row['node_id']);cid=str(row['candidate_id']);fp=str(row['terminal_decision_fingerprint']);key=(rid,nid,fp)
  if key in seen:continue
  seen.add(key);snap=snaps.get(rid)
  if snap is None:raise RuntimeError('fanout root missing from search snapshot')
  nodes={str(x['node_id']):x for x in snap.get('nodes',[])};node=nodes.get(nid);decision=decisions.get(cid)
  if node is None or decision is None:raise RuntimeError('fanout state/decision mapping missing')
  prediction=node.get('cached_value');target=decision.get('backup_value',2*float(decision['terminal_reward'])-1)
  if prediction is None:raise RuntimeError('terminal state has no pre-backup cached value')
  pairs.append({'root_id':rid,'node_id':nid,'terminal_decision_fingerprint':fp,'state_snapshot_fingerprint':node['node_record_fingerprint'],'current_sequence':node['sequence'],'remaining_budget':int(node['remaining_budget']),'context_id':node['context_id'],'prediction':float(prediction),'target':float(target),'absolute_error':abs(float(prediction)-float(target))})
 if not pairs:raise RuntimeError('no held-out value pairs')
 out={'contract':'generation4-reward-v4-no-anchor-held-out-value-pairs-v1','status':'PASS','reward_version':V,'checkpoint_sha256':a.checkpoint_sha256,'split':'VALIDATION','pair_identity':'ROOT_NODE_TERMINAL_DECISION','pair_count':len(pairs),'prediction_mean':statistics.fmean(x['prediction'] for x in pairs),'target_mean':statistics.fmean(x['target'] for x in pairs),'mae':statistics.fmean(x['absolute_error'] for x in pairs),'pairs':pairs,'locked_test_opened':False}
 a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps({k:v for k,v in out.items() if k!='pairs'},sort_keys=True))
if __name__=='__main__':main()
