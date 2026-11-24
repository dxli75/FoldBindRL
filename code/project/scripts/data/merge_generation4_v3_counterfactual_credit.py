#!/usr/bin/env python3
import argparse,copy,hashlib,json,os,tempfile
from pathlib import Path
def canonical(v):return json.dumps(v,sort_keys=True,separators=(',',':'),ensure_ascii=False)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--delayed-dataset',type=Path,required=True);ap.add_argument('--plan',type=Path,required=True);ap.add_argument('--credit-dataset',type=Path,required=True);ap.add_argument('--output-root',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();base=json.loads(a.delayed_dataset.read_text());plan=json.loads(a.plan.read_text());credit=json.loads(a.credit_dataset.read_text())
 if base.get('contract')!='generation4-single-iteration-corrected-semantic-state-replay-v4' or credit.get('contract')!='generation4-v3-counterfactual-credit-dataset-v1':raise RuntimeError('merge source contract differs')
 plan_by={str(x['group_sha256']):x for x in plan['groups']};updates={};informative=0
 for group in credit['groups']:
  source=plan_by[str(group['source_group_sha256'])];branch=source['branches'][0];parent_history=[list(x) for x in branch['mutation_history'][:-1]];key=(str(source['root_id']),canonical(parent_history));updates[key]={ (int(x['position']),str(x['amino_acid'])):x for x in group['actions']};informative+=bool(group['informative'])
 rows=copy.deepcopy(base['records']);matched_states=0;matched_actions=0
 for row in rows:
  state=row.get('semantic_state') or {};key=(str(row.get('root_id') or state.get('root_id')),canonical(state.get('mutation_history') or []));actions=updates.get(key)
  if not actions:continue
  matched_states+=1
  for target in row.get('policy_target') or []:
   ak=(int(target['position']),str(target.get('amino_acid')))
   if ak in actions:target['reward_advantage']=float(actions[ak]['reward_advantage']);target['counterfactual_terminal_reward']=actions[ak].get('counterfactual_terminal_reward');target['counterfactual_outcome_type']=actions[ak].get('counterfactual_outcome_type');matched_actions+=1
  row['counterfactual_credit_applied']=True;row['counterfactual_credit_informative']=any(float(x.get('reward_advantage',0))!=0 for x in row.get('policy_target') or [])
 out=copy.deepcopy(base);out['records']=rows;out['delayed_credit_contract']='generation4-v3-counterfactual-same-state-terminal-reward-credit-v1';out['counterfactual_plan_sha256']=plan['plan_sha256'];out['counterfactual_credit_dataset_sha256']=credit['dataset_sha256'];out['counterfactual_matched_state_count']=matched_states;out['counterfactual_matched_action_count']=matched_actions;out['delayed_credit_informative_state_count']=informative
 raw=(canonical(out)+'\n').encode();digest=hashlib.sha256(raw).hexdigest();dst=a.output_root/'datasets'/(digest+'.json');dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(raw)
 result={'contract':'generation4-v3-counterfactual-semantic-credit-merge-v1','status':'PASS','dataset':str(dst),'dataset_sha256':digest,'record_count':len(rows),'matched_state_count':matched_states,'matched_action_count':matched_actions,'informative_state_count':informative,'visit_fallback_state_count':max(0,len(updates)-informative),'training_executed':False,'promotion_executed':False};a.result.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
