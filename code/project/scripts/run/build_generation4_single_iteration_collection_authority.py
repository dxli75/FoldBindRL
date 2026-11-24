#!/usr/bin/env python3
import argparse,hashlib,json
from collections import defaultdict,deque
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def canon(x):return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def digest(x):return hashlib.sha256(canon(x)).hexdigest()
def put(root,doc):
 data=canon(doc);h=hashlib.sha256(data).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=data:raise RuntimeError('content-address collision')
 if not p.exists():p.write_bytes(data)
 return p,h
def diverse(roots,n):
 groups=defaultdict(list)
 for r in roots:groups[str(r['scaffold_id'])].append(r)
 queues={k:deque(sorted(v,key=lambda x:str(x['root_id']))) for k,v in groups.items()};out=[]
 while queues and len(out)<n:
  for k in sorted(list(queues)):
   out.append(queues[k].popleft())
   if not queues[k]:del queues[k]
   if len(out)==n:break
 return out
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--iteration-state',type=Path,required=True);q.add_argument('--source-production-authority',type=Path,required=True);q.add_argument('--root-count',type=int,default=32);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();state=load(a.iteration_state);source=load(a.source_production_authority);iid=state['iteration_id'];cp=state['parent_checkpoint_sha256']
 if state.get('status')!='INITIALIZED' or state.get('legacy_replay_allowed') is not False:raise RuntimeError('iteration state differs')
 portfolio_path=p/'cache/generation4_mcts_root_portfolios'/(str(source['portfolio_sha256'])+'.json');portfolio=load(portfolio_path);roots=list(portfolio.get('roots',[]))
 if source.get('contract')!='generation4-production-mixed-tier-wave-authority-v1' or portfolio.get('contract')!='generation4-tiered-mcts-root-portfolio-v1' or len(roots)!=512:raise RuntimeError('full production root inventory differs')
 if a.root_count<2 or a.root_count>len(roots):raise RuntimeError('root-count must be between 2 and 512')
 tier_a=sorted([x for x in roots if x.get('root_tier')=='TIER_A_VERIFIED_PRIMARY'],key=lambda x:str(x['root_id']));tier_b=[x for x in roots if x.get('root_tier')=='TIER_B_UNVERIFIED_QUERYABLE']
 if len(tier_a)!=10 or len(tier_b)!=502:raise RuntimeError('expected 10A+502B root inventory')
 selected=tier_a[:min(len(tier_a),a.root_count)];tier_b_needed=a.root_count-len(selected);tier_b_order=diverse(tier_b,len(tier_b));selection_offset=(int(state['parent_generation'])*tier_b_needed)%len(tier_b_order) if tier_b_needed else 0
 selected+=[tier_b_order[(selection_offset+i)%len(tier_b_order)] for i in range(tier_b_needed)];tasks=[]
 for slot,old in enumerate(selected):
  source_root=str(old['root_id']);rid=digest({'iteration_id':iid,'slot':slot,'source_root_id':source_root,'role':'FRESH_ROOT'});tid=digest({'iteration_id':iid,'root_id':rid,'collection_index':0})
  tasks.append({'cycle_id':iid,'wave_index':0,'activation_mode':'INITIALIZE_FRESH_TREE','root_id':rid,'tree_id':tid,'source_root_id':source_root,'source_context_id':str(old['source_context_id']),'scaffold_id':str(old['scaffold_id']),'root_tier':str(old['root_tier']),'simulation_budget':int(source['tier_a_simulation_budget'] if old['root_tier']=='TIER_A_VERIFIED_PRIMARY' else source['tier_b_simulation_budget']),'geometry_design_mask_sha256':source['geometry_design_mask_sha256'],'on_demand_packing_required':True,'previous_rewarded_snapshot_required':False,'old_tree_statistics_inherited':False})
 scaffold_count=len({x['scaffold_id'] for x in tasks})
 if len(tasks)!=a.root_count or scaffold_count<2:raise RuntimeError('diverse root collection is insufficient')
 authority={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':iid,'cycle_wave_index':0,'checkpoint_sha256':cp,'source_production_authority':str(a.source_production_authority.resolve()),'source_root_portfolio':str(portfolio_path),'task_count':len(tasks),'fresh_root_id_count':len(tasks),'fresh_tree_id_count':len(tasks),'unique_scaffold_count':scaffold_count,'selection_policy':'TIER_A_FIXED_ANCHORS_THEN_GENERATION_ROTATED_TIER_B_SCAFFOLD_ROUND_ROBIN','tier_b_selection_offset':selection_offset,'parent_generation':int(state['parent_generation']),'selected_source_root_ids':[str(x['root_id']) for x in selected],'historical_reward_ranking_used':False,'old_tree_statistics_inherited':False,'legacy_replay_used':False,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','tasks':tasks}
 ap,ah=put(p/'cache/generation4_cycle_wave_authorities',authority);bootstrap={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':iid,'cycle_wave_index':0,'next_cycle_wave_index':0,'checkpoint_sha256':cp,'authority_sha256':ah,'replay_by_cycle_wave':{},'rewarded_snapshot_by_tree_id':{},'historical_replay_namespace':'FORBIDDEN','old_tree_restore_allowed':False};bp,bh=put(p/'cache/generation4_checkpoint_scoped_cycle_coverage_ledgers',bootstrap)
 out={'contract':'generation4-single-iteration-configurable-fresh-collection-authority-v1','status':'PASS','iteration_id':iid,'collection_authority':str(ap),'collection_authority_sha256':ah,'bootstrap_coverage':str(bp),'bootstrap_coverage_sha256':bh,'task_count':len(tasks),'unique_scaffold_count':scaffold_count,'tier_a_count':sum(x['root_tier']=='TIER_A_VERIFIED_PRIMARY' for x in tasks),'tier_b_count':sum(x['root_tier']=='TIER_B_UNVERIFIED_QUERYABLE' for x in tasks),'tier_b_selection_offset':selection_offset,'parent_generation':int(state['parent_generation']),'selected_source_root_ids':[str(x['root_id']) for x in selected],'fresh_tree_count':len(tasks),'historical_reward_ranking_used':False,'legacy_replay_used':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
