#!/usr/bin/env python3
import argparse,hashlib,json,os,statistics,tempfile
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def enc(x):return json.dumps(x,sort_keys=True,separators=(',',':')).encode()
def main():
 p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);p.add_argument('--evidence',type=Path,required=True);p.add_argument('--source-view',type=Path,required=True);p.add_argument('--result',type=Path,required=True);a=p.parse_args();project=a.project.resolve();e=load(a.evidence);s=load(a.source_view)
 if e.get('status')!='PASS' or not e.get('reward_v2_relabel_eligible') or len(e.get('event_audit',[]))!=173:raise RuntimeError('R66_R1 evidence authority differs')
 if s.get('contract')!='generation4-terminal-event-expanded-sequence-balanced-replay-v1' or len(s.get('records',[]))!=173:raise RuntimeError('R65_R3 source view differs')
 byid={str(x['backup_event_id']):x for x in e['event_audit']};rows=[];changed=0
 for source in s['records']:
  eid=str(source['terminal_event_id']);ev=byid.get(eid)
  if ev is None or not str(ev['status']).startswith('RELABEL_READY'):raise RuntimeError('event relabel evidence absent: '+eid)
  old=float(source['value_target']);expected=float(ev['old_backup_value'])
  if abs(old-expected)>1e-12:raise RuntimeError('historical backup target differs: '+eid)
  new=float(ev['reward_v2_backup_value']);changed+=abs(new-old)>1e-12
  row=dict(source);row.update({'value_target':new,'reward_v1_backup_value':old,'reward_v2_backup_value':new,'reward_version':'GENERATION4_TERMINAL_REWARD_V2','anchor_realization_tier':ev['anchor_tier'],'expected_binder_position_engagement_fraction':float(ev['engagement_fraction']),'local_anchor_shaping_lambda':0.02,'historical_terminal_event_id':eid});rows.append(row)
 if changed!=13:raise RuntimeError(f'changed event count differs: {changed}')
 seqs={x['terminal_sequence'] for x in rows};weights=sum(float(x['sample_weight']) for x in rows)
 if len(seqs)!=51 or abs(weights-1)>1e-10:raise RuntimeError('sequence-balanced inventory differs')
 base={'contract':'generation4-terminal-event-expanded-sequence-balanced-reward-v2-training-view-v1','status':'PASS','reward_version':'GENERATION4_TERMINAL_REWARD_V2','source_view_sha256':hashlib.sha256(a.source_view.read_bytes()).hexdigest(),'relabel_evidence_sha256':hashlib.sha256(a.evidence.read_bytes()).hexdigest(),'records':rows,'record_count':len(rows),'unique_sequence_count':len(seqs),'sample_weight_sum':weights,'changed_value_target_count':changed,'unchanged_value_target_count':len(rows)-changed,'anchor_tier_counts':e['anchor_tier_counts'],'sequence_balanced':True,'historical_source_replay_mutated':False,'production_rl_training_eligible':True,'training_executed':False};payload=enc(base);digest=hashlib.sha256(payload).hexdigest();dest=project/'cache/generation4_reward_v2_sequence_balanced_training_views'/(digest+'.json');dest.parent.mkdir(parents=True,exist_ok=True)
 if dest.exists() and dest.read_bytes()!=payload:raise RuntimeError('content-addressed collision')
 if not dest.exists():
  fd,tmp=tempfile.mkstemp(dir=dest.parent,prefix='.'+dest.name)
  with os.fdopen(fd,'wb') as f:f.write(payload);f.flush();os.fsync(f.fileno())
  os.replace(tmp,dest)
 old=[float(x['reward_v1_backup_value']) for x in rows];new=[float(x['reward_v2_backup_value']) for x in rows]
 out={'contract':'stage-r66-r2-immutable-reward-v2-sequence-balanced-training-view-v1','status':'PASS','artifact':str(dest),'artifact_sha256':digest,'record_count':len(rows),'unique_sequence_count':len(seqs),'changed_value_target_count':changed,'unchanged_value_target_count':len(rows)-changed,'old_backup_minimum':min(old),'old_backup_median':statistics.median(old),'old_backup_maximum':max(old),'reward_v2_backup_minimum':min(new),'reward_v2_backup_median':statistics.median(new),'reward_v2_backup_maximum':max(new),'sample_weight_sum':weights,'historical_source_replay_mutated':False,'production_rl_training_eligible':True,'wave4_started':False,'training_executed':False,'next_stage':'R67_WAVE4_FULL_TRANSACTION_PREFLIGHT_WITH_REWARD_V2_AND_VERSIONED_TRAINING_AUTHORITY'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
