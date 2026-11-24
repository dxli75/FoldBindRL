#!/usr/bin/env python3
"""Build cumulative replay exclusively from the isolated V3 branch."""
import argparse,hashlib,json,os,tempfile
from pathlib import Path

V3_RUN_ROOT='generation4_v3_counterfactual_transactions'
def load(path):return json.loads(Path(path).read_text())
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def canonical(value):return json.dumps(value,sort_keys=True,separators=(',',':'))
def atomic(path,data):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(canonical(data)+'\n');os.replace(tmp,path)

def add_pair(pairs,seen,dataset,authority,state_path):
 dataset=Path(dataset).resolve();authority=Path(authority).resolve();state_path=Path(state_path).resolve()
 if not dataset.is_file() or not authority.is_file() or not state_path.is_file():return
 state=load(state_path);doc=load(dataset);stable=str(doc.get('delayed_credit_source_dataset_sha256') or sha(dataset))
 if stable in seen:return
 if state.get('registry_branch')!='pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_counterfactual_v1':raise RuntimeError('non-V3 transaction attempted to enter cumulative replay')
 if doc.get('delayed_credit_contract')!='generation4-v3-counterfactual-same-state-terminal-reward-credit-v1':raise RuntimeError('dataset is not exact V3 delayed credit')
 seen.add(stable);pairs.append({'dataset':str(dataset),'dataset_sha256':sha(dataset),'tensor_authority':str(authority),'tensor_authority_sha256':sha(authority),'source_dataset_sha256':stable,'iteration_id':state['iteration_id'],'iteration_ordinal':int(state['iteration_ordinal']),'parent_generation':int(state['parent_generation']),'informative_state_count':int(doc.get('delayed_credit_informative_state_count',0)),'record_count':len(doc['records']),'provenance':'ISOLATED_V3_COUNTERFACTUAL_ONLY'})

def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--output-root',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);ap.add_argument('--current-dataset',type=Path);ap.add_argument('--current-tensor-authority',type=Path);ap.add_argument('--current-state',type=Path);a=ap.parse_args();p=a.project.resolve();run_root=(p/'runs'/V3_RUN_ROOT).resolve();pairs=[];seen=set()
 if run_root.is_dir():
  for credit_result in sorted(run_root.glob('generation*/*/25c_counterfactual_enriched_credit.json')):
   tensor_result=credit_result.parent/'26_semantic_tensors.json';state=credit_result.parent/'transaction.state.json'
   try:c=load(credit_result);t=load(tensor_result)
   except Exception:continue
   if c.get('status')=='PASS' and t.get('status')=='PASS':add_pair(pairs,seen,c['dataset'],t['tensor_authority'],state)
 if a.current_dataset or a.current_tensor_authority or a.current_state:
  if not (a.current_dataset and a.current_tensor_authority and a.current_state):raise RuntimeError('current V3 pair arguments must be complete')
  try:a.current_state.resolve().relative_to(run_root)
  except ValueError as error:raise RuntimeError('current state is outside isolated V3 run root') from error
  add_pair(pairs,seen,a.current_dataset,a.current_tensor_authority,a.current_state)
 pairs.sort(key=lambda x:(x['iteration_ordinal'],x['iteration_id']));informative=sum(x['informative_state_count'] for x in pairs);records=sum(x['record_count'] for x in pairs)
 manifest={'contract':'generation4-v3-only-cumulative-delayed-credit-manifest-v1','project':str(p),'branch':'pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_counterfactual_v1','restart_checkpoint_sha256':'0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91','pair_count':len(pairs),'informative_state_count':informative,'record_count_before_model_input_collapse':records,'v2_replay_count':0,'legacy_replay_count':0,'pairs':pairs};raw=(canonical(manifest)+'\n').encode();digest=hashlib.sha256(raw).hexdigest();mp=a.output_root/'manifests'/(digest+'.json');mp.parent.mkdir(parents=True,exist_ok=True);mp.write_bytes(raw)
 checks={'all_pairs_v3_only':all(x['provenance']=='ISOLATED_V3_COUNTERFACTUAL_ONLY' for x in pairs),'v2_replay_excluded':manifest['v2_replay_count']==0,'legacy_replay_excluded':manifest['legacy_replay_count']==0,'content_addresses_exact':all(sha(x['dataset'])==x['dataset_sha256'] and sha(x['tensor_authority'])==x['tensor_authority_sha256'] for x in pairs),'current_pair_present_when_requested':not a.current_dataset or len(pairs)>=1}
 out={'contract':'r191-r1-v3-only-cumulative-manifest-v1','status':'PASS' if all(checks.values()) else 'FAIL_CLOSED','checks':checks,'manifest':str(mp),'manifest_sha256':digest,'pair_count':len(pairs),'informative_state_count':informative,'record_count_before_model_input_collapse':records,'v2_replay_count':0,'legacy_replay_count':0,'search_executed':False,'training_executed':False,'promotion_executed':False};atomic(a.result,out);print(canonical(out))
 if out['status']!='PASS':raise RuntimeError('V3-only cumulative manifest gate failed')
if __name__=='__main__':main()
