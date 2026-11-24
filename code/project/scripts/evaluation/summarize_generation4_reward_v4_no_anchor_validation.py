#!/usr/bin/env python3
import argparse,json,math,statistics
from pathlib import Path
V="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
def load(p): return json.loads(Path(p).read_text())
def main():
 q=argparse.ArgumentParser();q.add_argument('--authority',type=Path,required=True);q.add_argument('--reward',type=Path,required=True);q.add_argument('--value-pairs',type=Path,required=True);q.add_argument('--checkpoint-sha256',required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args()
 au=load(a.authority);rw=load(a.reward);vp=load(a.value_pairs)
 if au.get('split')!='VALIDATION' or int(au.get('simulations_per_root',-1))!=12:raise RuntimeError('validation authority differs')
 if rw.get('reward_version')!=V or rw.get('matched_evaluation_only') is not True:raise RuntimeError('reward result is not V4 matched evaluation only')
 rows=rw.get('candidates') or rw.get('records') or []
 if not rows:raise RuntimeError('no reward candidates')
 rewards=[float(x['reward']) for x in rows if x.get('reward') is not None]
 ready=[x for x in rows if x.get('reward_ready',x.get('status')=='PASS')]
 seqs={str(x.get('sequence') or x.get('current_sequence')) for x in rows}
 pairs=vp.get('pairs') or []
 if not pairs:raise RuntimeError('no held-out value pairs')
 errors=[abs(float(x['prediction'])-float(x['target'])) for x in pairs]
 ids=list(au.get('source_root_ids') or au.get('root_ids') or [])
 seeds=au.get('root_seed_map');budgets=au.get('simulation_budget_by_root') or {str(x):12 for x in ids}
 out={'contract':'generation4-reward-v4-no-anchor-validation-metrics-v1','status':'PASS','reward_version':V,'split':'VALIDATION','checkpoint_sha256':a.checkpoint_sha256,'simulations_per_root':12,'source_root_ids':ids,'root_seed_map':seeds,'search_seed':au.get('search_seed'),'simulation_budget_by_root':budgets,'metrics':{'reward_ready_rate':len(ready)/len(rows),'mean_reward':statistics.fmean(rewards),'unique_candidate_count':len(seqs),'value_mae':statistics.fmean(errors)},'candidate_count':len(rows),'value_pair_count':len(pairs),'locked_test_opened':False}
 a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
