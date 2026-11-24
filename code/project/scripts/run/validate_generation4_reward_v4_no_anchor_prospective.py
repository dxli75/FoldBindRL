#!/usr/bin/env python3
import argparse,hashlib,json
from pathlib import Path
VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
def load(p):return json.loads(Path(p).read_text())
def main():
 q=argparse.ArgumentParser();q.add_argument('--protocol',type=Path,required=True);q.add_argument('--parent-result',type=Path,required=True);q.add_argument('--candidate-result',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();protocol=load(a.protocol);parent=load(a.parent_result);candidate=load(a.candidate_result)
 if protocol.get('formal_validation_source')!='PROSPECTIVE_FIXED_VALIDATION_ROOT_SEARCH' or protocol.get('locked_test_opened') is not False:raise RuntimeError('prospective validation protocol differs')
 for doc,label in ((parent,'parent'),(candidate,'candidate')):
  if doc.get('status')!='PASS' or doc.get('reward_version')!=VERSION:raise RuntimeError(label+' validation result differs')
  if doc.get('split')!='VALIDATION' or doc.get('simulations_per_root')!=12:raise RuntimeError(label+' split/budget differs')
 keys=('source_root_ids','root_seed_map','search_seed','simulation_budget_by_root')
 if any(parent.get(k)!=candidate.get(k) for k in keys):raise RuntimeError('parent/candidate matched-budget identity differs')
 pm=parent['metrics'];cm=candidate['metrics'];criteria={'reward_ready_rate_noninferior':cm['reward_ready_rate']>=pm['reward_ready_rate'],'mean_reward_improved':cm['mean_reward']>pm['mean_reward'],'unique_candidate_count_noninferior':cm['unique_candidate_count']>=pm['unique_candidate_count'],'value_calibration_not_worse':cm['value_mae']<=pm['value_mae']}
 eligible=all(criteria.values());out={'contract':'generation4-reward-v4-no-anchor-prospective-validation-gate-v1','status':'PASS','criteria':criteria,'promotion_preflight_eligible':eligible,'parent_result':str(a.parent_result),'candidate_result':str(a.candidate_result),'matched_budget':True,'locked_test_opened':False,'promotion_executed':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
