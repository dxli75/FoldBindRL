#!/usr/bin/env python3
import argparse,collections,copy,hashlib,json,math
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def canonical(v):return json.dumps(v,sort_keys=True,separators=(',',':'),ensure_ascii=False)
def action_key(x):return int(x['position']),int(x['amino_acid_index'])
def state_key(row,history=None):
 s=row.get('semantic_state') or {};h=s.get('mutation_history') if history is None else history
 return str(row.get('root_id') or s.get('root_id')),canonical(h or [])
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--semantic-dataset',type=Path,required=True);ap.add_argument('--output-root',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();source=load(a.semantic_dataset)
 if source.get('contract')!='generation4-single-iteration-corrected-semantic-state-replay-v4':raise RuntimeError('semantic replay contract differs')
 rows=copy.deepcopy(source.get('records') or []);by_state={state_key(x):x for x in rows};returns=collections.defaultdict(lambda:collections.defaultdict(list));links=0;rejected=collections.Counter()
 for child in rows:
  state=child.get('semantic_state') or {};history=state.get('mutation_history') or [];transitions=[x for x in (child.get('transition_action_from_parent') or []) if isinstance(x,dict)]
  reward=child.get('terminal_reward')
  if not transitions:continue
  if not isinstance(reward,(int,float)) or not math.isfinite(float(reward)):rejected['nonfinite_reward']+=len(transitions);continue
  if not history:rejected['transition_without_history']+=len(transitions);continue
  last=history[-1]
  for action in transitions:
   try:key=action_key(action)
   except Exception:rejected['invalid_action']+=1;continue
   if isinstance(last,list) and len(last)>=3 and (int(last[0])!=key[0] or str(last[2])!=str(action.get('amino_acid'))):rejected['last_mutation_action_mismatch']+=1;continue
   parent=state_key(child,history[:-1])
   if parent not in by_state:rejected['parent_state_absent']+=1;continue
   returns[parent][key].append(float(reward));links+=1
 informative=0;supervised_actions=0;fallback=0
 for row in rows:
  targets=row.get('policy_target') or []
  if not targets:continue
  observed=returns.get(state_key(row),{});means={k:sum(v)/len(v) for k,v in observed.items() if v};matched=[action_key(x) for x in targets if action_key(x) in means]
  if len(set(matched))>=2:
   weights={action_key(x):max(float(x.get('visit_probability',0.0)),0.0) for x in targets if action_key(x) in means};total=sum(weights.values());baseline=sum(means[k]*(weights[k]/total if total>0 else 1/len(weights)) for k in weights);informative+=1
  else:baseline=0.0;fallback+=1
  decoded=[]
  for x in targets:
   k=action_key(x);visit=max(float(x.get('visit_probability',0.0)),0.0);adv=(means[k]-baseline) if len(set(matched))>=2 and k in means else 0.0;x['behavior_visit_probability']=visit;x['reward_advantage']=adv;decoded.append({'position':k[0],'amino_acid_index':k[1],'amino_acid':x.get('amino_acid'),'behavior_visit_probability':visit,'reward_advantage':adv,'mean_terminal_target':means.get(k),'descendant_terminal_count':len(observed.get(k,[]))});supervised_actions+=1
  row['reward_aware_policy_advantage']=decoded;row['reward_aware_source_parent_state_key']=hashlib.sha256(canonical(state_key(row)).encode()).hexdigest();row['reward_aware_descendant_action_count']=len(observed);row['reward_aware_policy_informative']=len(set(matched))>=2
 out=copy.deepcopy(source);out['records']=rows;out['delayed_credit_contract']='generation4-v3-exact-parent-state-delayed-terminal-reward-credit-v1';out['delayed_credit_source_dataset']=str(a.semantic_dataset.resolve());out['delayed_credit_source_dataset_sha256']=hashlib.sha256(a.semantic_dataset.read_bytes()).hexdigest();out['delayed_credit_link_count']=links;out['delayed_credit_informative_state_count']=informative
 raw=(canonical(out)+'\n').encode();digest=hashlib.sha256(raw).hexdigest();dst=a.output_root/'datasets'/(digest+'.json');dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(raw)
 checks={'source_contract_exact':True,'parent_action_links_positive':links>0,'all_policy_actions_materialized':supervised_actions==sum(len(x.get('policy_target') or []) for x in rows),'reward_advantages_finite':all(math.isfinite(float(y.get('reward_advantage',0))) for x in rows for y in x.get('policy_target') or []),'q_excluded':True}
 result={'contract':'generation4-v3-delayed-credit-materialization-v1','status':'PASS' if all(checks.values()) else 'FAIL','checks':checks,'dataset':str(dst),'dataset_sha256':digest,'record_count':len(rows),'parent_action_link_count':links,'informative_state_count':informative,'fallback_policy_state_count':fallback,'supervised_action_count':supervised_actions,'rejection_counts':dict(rejected),'search_executed':False,'training_executed':False,'promotion_executed':False};a.result.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
 if result['status']!='PASS':raise RuntimeError('delayed credit materialization failed')
if __name__=='__main__':main()
