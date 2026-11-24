#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path
CP='609a07d1ae8364c4dbe9f91cc3cd59f63badbe5f2abcb74ff39fd44f99cdf684'
def load(p):return json.loads(Path(p).read_text())
def canon(x):return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def ident(x):return hashlib.sha256(canon(x)).hexdigest()
def put(root,x):
 data=canon(x);h=hashlib.sha256(data).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if not p.exists():p.write_bytes(data)
 elif p.read_bytes()!=data:raise RuntimeError('collision')
 return p,h
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--source-authority',type=Path,required=True);q.add_argument('--production-authority',type=Path,required=True);q.add_argument('--mode',required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();source=load(a.source_authority);base=source['tasks'];eid=ident({'contract':'generation4-evaluation-arm-v1','checkpoint':CP,'mode':a.mode,'source_root_ids':[x['source_root_id'] for x in base],'seed':20260829});tasks=[]
 for i,x in enumerate(base):
  rid=ident({'evaluation_id':eid,'slot':i,'source_root_id':x['source_root_id']});tasks.append({**x,'cycle_id':eid,'wave_index':0,'activation_mode':'INITIALIZE_FRESH_TREE','root_id':rid,'tree_id':ident({'evaluation_id':eid,'root_id':rid}),'previous_rewarded_snapshot_required':False,'old_tree_statistics_inherited':False,'matched_budget_seed':20260829})
 auth={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':eid,'cycle_wave_index':0,'active_checkpoint_sha256':CP,'checkpoint_sha256':CP,'parent_generation':5,'source_production_authority':str(a.production_authority.resolve()),'task_count':32,'selection_policy':'FIXED_GENERATION0_SOURCE_ROOT_PANEL','evaluation_mode':a.mode,'training_forbidden':True,'promotion_forbidden':True,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','tasks':tasks};ap,ah=put(p/'cache/generation4_evaluation_arm_authorities',auth)
 ledger={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':eid,'checkpoint_sha256':CP,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'restored_tree_ids':[],'fresh_tree_ids':[x['tree_id'] for x in tasks],'rewarded_snapshot_by_tree_id':{},'replay_by_cycle_wave':{},'historical_replay_namespace':'EVALUATION_ONLY','old_tree_restore_allowed':False};lp,lh=put(p/'cache/generation4_evaluation_arm_ledgers',ledger)
 out={'contract':'generation4-evaluation-arm-authority-result-v1','status':'PASS','generation':5,'evaluation_mode':a.mode,'evaluation_id':eid,'checkpoint_sha256':CP,'authority':str(ap),'authority_sha256':ah,'search_ledger':str(lp),'search_ledger_sha256':lh,'fixed_source_root_count':32,'training_forbidden':True,'promotion_forbidden':True};a.result.parent.mkdir(parents=True,exist_ok=True);a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
