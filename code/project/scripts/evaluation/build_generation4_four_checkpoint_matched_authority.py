#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path

CHECKPOINTS={0:'0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91',1:'cc374fccedd57cbcde6b016530b0df72882ecc8a801b3a9a05569b86323033e3',3:'a82952e31caabf1a249329bae940ee91d0a49841d9cee1142982da3a1d33b9a0',5:'609a07d1ae8364c4dbe9f91cc3cd59f63badbe5f2abcb74ff39fd44f99cdf684'}
def load(p): return json.loads(Path(p).read_text())
def canon(x): return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def ident(x): return hashlib.sha256(canon(x)).hexdigest()
def put(root,doc):
 data=canon(doc);h=hashlib.sha256(data).hexdigest();root.mkdir(parents=True,exist_ok=True);out=root/(h+'.json')
 if out.exists() and out.read_bytes()!=data: raise RuntimeError('content-address collision')
 if not out.exists():
  fd,tmp=tempfile.mkstemp(dir=root,prefix='.'+out.name);os.close(fd);Path(tmp).write_bytes(data);os.replace(tmp,out)
 return out,h
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--generation0-authority',type=Path,required=True);q.add_argument('--production-authority',type=Path,required=True);q.add_argument('--generation',type=int,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve()
 if a.generation not in CHECKPOINTS: raise RuntimeError('unsupported generation')
 source=load(a.generation0_authority);prod=load(a.production_authority);base=list(source.get('tasks',[]))
 if len(base)!=32 or len({str(x['source_root_id']) for x in base})!=32: raise RuntimeError('generation0 fixed source-root panel differs')
 cp=CHECKPOINTS[a.generation];cpath=p/'checkpoints/mcts_policy_value'/(cp+'.pt')
 if not cpath.is_file() or hashlib.sha256(cpath.read_bytes()).hexdigest()!=cp: raise RuntimeError('checkpoint identity differs')
 eid=ident({'contract':'generation4-four-checkpoint-prospective-matched-evaluation-v1','generation':a.generation,'checkpoint_sha256':cp,'fixed_source_root_ids':[str(x['source_root_id']) for x in base],'master_seed':20260829})
 tasks=[]
 for slot,old in enumerate(base):
  sid=str(old['source_root_id']);rid=ident({'evaluation_id':eid,'slot':slot,'source_root_id':sid,'role':'FRESH_MATCHED_ROOT'});tid=ident({'evaluation_id':eid,'root_id':rid})
  tasks.append({**old,'cycle_id':eid,'wave_index':0,'activation_mode':'INITIALIZE_FRESH_TREE','root_id':rid,'tree_id':tid,'source_root_id':sid,'previous_rewarded_snapshot_required':False,'old_tree_statistics_inherited':False,'matched_budget_seed':20260829})
 authority={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':eid,'cycle_wave_index':0,'active_checkpoint_sha256':cp,'checkpoint_sha256':cp,'parent_generation':a.generation,'source_production_authority':str(a.production_authority.resolve()),'task_count':32,'selection_policy':'GENERATION0_FIXED_SOURCE_ROOT_PANEL_PROTOCOL_ORDER','selected_source_root_ids':[str(x['source_root_id']) for x in base],'historical_reward_ranking_used':False,'old_tree_statistics_inherited':False,'training_forbidden':True,'promotion_forbidden':True,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','tasks':tasks}
 ap,ah=put(p/'cache/generation4_matched_budget_authorities',authority);tree=[x['tree_id'] for x in tasks]
 ledger={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':eid,'checkpoint_sha256':cp,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'restored_tree_ids':[],'fresh_tree_ids':tree,'rewarded_snapshot_by_tree_id':{},'replay_by_cycle_wave':{},'historical_replay_namespace':'MATCHED_EVALUATION_ISOLATED','old_tree_restore_allowed':False}
 lp,lh=put(p/'cache/generation4_matched_budget_coverages',ledger)
 result={'contract':'generation4-four-checkpoint-prospective-matched-authority-result-v1','status':'PASS','generation':a.generation,'checkpoint_sha256':cp,'evaluation_id':eid,'authority':str(ap),'authority_sha256':ah,'search_ledger':str(lp),'search_ledger_sha256':lh,'fixed_source_root_count':32,'training_forbidden':True,'promotion_forbidden':True};a.result.parent.mkdir(parents=True,exist_ok=True);a.result.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
