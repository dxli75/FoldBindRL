#!/usr/bin/env python3
import argparse, hashlib, json, os, tempfile
from pathlib import Path

def canonical(v):return (json.dumps(v,sort_keys=True,separators=(',',':'))+'\n').encode()
def digest(v):return hashlib.sha256(canonical(v)).hexdigest()
def put(root,doc):
 raw=canonical(doc);sha=hashlib.sha256(raw).hexdigest();path=root/(sha+'.json');root.mkdir(parents=True,exist_ok=True)
 if path.exists() and path.read_bytes()!=raw:raise RuntimeError('content collision')
 path.write_bytes(raw);return path,sha
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--source-authority',type=Path,required=True);ap.add_argument('--plan',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();source=json.loads(a.source_authority.read_text());plan=json.loads(a.plan.read_text())
 if source.get('contract')!='generation4-new-checkpoint-cycle-wave0-authority-v1' or plan.get('contract')!='generation4-v3-counterfactual-branch-plan-v1':raise RuntimeError('authority/plan contract differs')
 by_root={str(x['root_id']):x for x in source['tasks']};tasks=[]
 for group in plan['groups']:
  if str(group['root_id']) not in by_root:raise RuntimeError('counterfactual root absent from source authority')
  for index,branch in enumerate(group['branches']):
   base=dict(by_root[str(group['root_id'])]);identity={'source_tree_id':base['tree_id'],'group_sha256':group['group_sha256'],'branch_index':index,'state_sha256':branch['state_sha256']}
   source_counterfactual_root_id=str(base['root_id']);base.update(root_id=digest({**identity,'kind':'COUNTERFACTUAL_ROOT'}),source_counterfactual_root_id=source_counterfactual_root_id,tree_id=digest({**identity,'kind':'COUNTERFACTUAL_TREE'}),task_id=digest({**identity,'kind':'COUNTERFACTUAL_TASK'}),activation_mode='INITIALIZE_COUNTERFACTUAL_FORCED_ACTION_TREE',counterfactual_initial_state=branch,previous_rewarded_snapshot_required=False,old_tree_statistics_inherited=False,simulation_budget=12,counterfactual_group_sha256=group['group_sha256'],counterfactual_branch_index=index)
   tasks.append(base)
 core={k:v for k,v in source.items() if k not in ('tasks','task_count','fresh_root_id_count','fresh_tree_id_count','selected_source_root_ids')};core.update(contract='generation4-v3-counterfactual-branch-search-authority-v1',counterfactual_source_authority=str(a.source_authority.resolve()),counterfactual_plan_sha256=plan['plan_sha256'],task_count=len(tasks),fresh_tree_id_count=len(tasks),old_tree_restore_allowed=False,tasks=tasks)
 authority,authority_sha=put(p/'cache/generation4_v3_counterfactual_branch_authorities',core)
 ledger_doc={'contract':'generation4-v3-counterfactual-branch-search-ledger-v1','status':'PASS','cycle_id':source['cycle_id'],'cycle_wave_index':0,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'checkpoint_sha256':source['checkpoint_sha256'],'authority_sha256':authority_sha,'fresh_tree_ids':[x['tree_id'] for x in tasks],'restored_tree_ids':[],'replay_by_cycle_wave':{},'rewarded_snapshot_by_tree_id':{},'historical_replay_namespace':'COUNTERFACTUAL_V1_ONLY','old_tree_restore_allowed':False}
 ledger,ledger_sha=put(p/'cache/generation4_v3_counterfactual_branch_search_ledgers',ledger_doc)
 result={'contract':'generation4-v3-counterfactual-branch-authority-binding-v1','status':'PASS','authority':str(authority),'authority_sha256':authority_sha,'ledger':str(ledger),'ledger_sha256':ledger_sha,'task_count':len(tasks),'fresh_tree_each_branch':True,'forced_action_single_mutation':True,'old_tree_statistics_inherited':False,'search_executed':False,'training_executed':False,'promotion_executed':False};atomic(a.result,result);print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
