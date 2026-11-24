#!/usr/bin/env python3
import argparse,json
from pathlib import Path
V='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(Path(p).read_text())
def main():
 q=argparse.ArgumentParser();q.add_argument('--completion',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();c=load(a.completion)
 if c.get('status')!='PASS':raise RuntimeError('reward completion differs')
 tp=Path(c['terminal_evaluation']);fp=Path(c['reward_fanout'])
 if not tp.is_file() or not fp.is_file():raise RuntimeError('reward artifact path missing')
 t=load(tp);f=load(fp);rows=[]
 for d in t.get('decisions',[]):
  metrics=d.get('terminal_metrics');version=metrics.get('reward_version') if isinstance(metrics,dict) else V
  if version!=V:raise RuntimeError('non-V4 terminal metric entered validation summary')
  rows.append({'candidate_id':str(d['candidate_id']),'root_id':str(d['root_id']),'sequence':str(d['sequence']),'scaffold_id':str(d['scaffold_id']),'terminal_status':str(d['terminal_status']),'reward_ready':d['terminal_status']=='PASS_REWARD_READY','reward':float(d.get('terminal_reward',0.0)),'backup_value':float(d.get('backup_value',2*float(d.get('terminal_reward',0.0))-1)),'terminal_decision_fingerprint':str(d['decision_fingerprint']),'anchor_contributes_to_reward':False,'boltz_score_used':False})
 if not rows:raise RuntimeError('terminal decision inventory empty')
 out={'contract':'generation4-reward-v4-no-anchor-validation-reward-summary-v1','status':'PASS','reward_version':V,'matched_evaluation_only':True,'terminal_evaluation':str(tp),'reward_fanout':str(fp),'candidate_count':len(rows),'reward_ready_count':sum(x['reward_ready'] for x in rows),'candidates':rows,'legacy_replay_written':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps({k:v for k,v in out.items() if k!='candidates'},sort_keys=True))
if __name__=='__main__':main()
