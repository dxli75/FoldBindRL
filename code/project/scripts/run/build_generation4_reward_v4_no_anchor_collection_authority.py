#!/usr/bin/env python3
import argparse,hashlib,json
from pathlib import Path

REWARD_VERSION='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def canon(x):return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def put(root,doc):
 b=canon(doc);h=hashlib.sha256(b).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=b:raise RuntimeError('content collision')
 if not p.exists():p.write_bytes(b)
 return p,h
def resolve_source(project,queue,queue_ids):
 requested=str(load(queue['source_split_config'])['source_seed_portfolio_sha256'])
 candidates=[]
 for ap in (project/'cache/generation4_reward_v4_no_anchor_source_authorities').glob('*.json'):
  try:
   authority=load(ap);ph=str(authority['portfolio_sha256']);pp=project/'cache/generation4_mcts_root_portfolios'/(ph+'.json')
   if authority.get('status')!='PASS' or authority.get('reward_version')!=REWARD_VERSION:continue
   if not authority.get('queryable_context_sha256') or not authority.get('verified_context_sha256'):continue
   if not pp.is_file() or sha(pp)!=ph:continue
   portfolio=load(pp);ids={str(x['root_id']) for x in portfolio['roots']}
   if not queue_ids.issubset(ids):continue
   candidates.append((ap,authority,pp,portfolio))
  except Exception:continue
 exact=[x for x in candidates if x[1].get('source_split_config_sha256')==queue.get('source_split_config_sha256')]
 if exact:candidates=exact
 requested_candidates=[x for x in candidates if x[2].stem==requested]
 if requested_candidates:candidates=requested_candidates
 portfolio_ids={x[2].stem for x in candidates}
 if len(portfolio_ids)!=1:raise RuntimeError('canonical final-seed portfolio cardinality differs: '+str(len(portfolio_ids)))
 candidates.sort(key=lambda x:str(x[0]))
 return candidates[0],requested
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--transaction-state',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();s=load(a.transaction_state);queue=load(s['queue']);queue_ids={str(x['root_id']) for x in queue['roots']};resolved,requested=resolve_source(Path('/public/ldx/x_proj/FoldBindRL_next'),queue,queue_ids);sourcep,source,portfolio,pd=resolved;byid={str(x['root_id']):x for x in pd['roots']}
 rows=queue['roots'][int(s['queue_cursor']):];selected=[]
 for row in rows:
  if str(row['root_id']) not in byid:raise RuntimeError('queue root absent from canonical final portfolio')
  selected.append(row)
  if len(selected)==int(s['successful_root_target']):break
 if len(selected)<int(s['successful_root_target']):raise RuntimeError('insufficient unseen TRAIN roots')
 mask_paths={str(x['design_mask_source']) for x in selected}
 if len(mask_paths)!=1 or not Path(next(iter(mask_paths))).is_file():raise RuntimeError('design mask authority differs')
 mask=Path(next(iter(mask_paths)))
 if source.get('geometry_design_mask_sha256')!=mask.stem:raise RuntimeError('canonical source authority design mask differs')
 sourcesha=sourcep.stem
 tasks=[]
 for slot,row in enumerate(selected):
  rid=hashlib.sha256(canon({'iteration_id':s['iteration_id'],'slot':slot,'source_root_id':row['root_id'],'role':'V4_FRESH_ROOT'})).hexdigest();tid=hashlib.sha256(canon({'iteration_id':s['iteration_id'],'root_id':rid,'collection_index':0})).hexdigest();tasks.append({'cycle_id':s['iteration_id'],'wave_index':0,'activation_mode':'INITIALIZE_FRESH_TREE','root_id':rid,'tree_id':tid,'source_root_id':str(row['root_id']),'source_context_id':str(row['source_context_id']),'scaffold_id':str(row['scaffold_id']),'root_tier':'TIER_A_VERIFIED_PRIMARY' if row['packing_preverified'] else 'TIER_B_UNVERIFIED_QUERYABLE','packing_runtime_mode':row['packing_runtime_mode'],'simulation_budget':12,'mutation_budget':int(row['mutation_budget']),'geometry_design_mask_sha256':mask.stem,'on_demand_packing_required':True,'previous_rewarded_snapshot_required':False,'old_tree_statistics_inherited':False})
 au={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':s['iteration_id'],'cycle_wave_index':0,'checkpoint_sha256':s['parent_checkpoint_sha256'],'source_production_authority':str(sourcep),'source_root_portfolio':str(portfolio),'task_count':len(tasks),'fresh_root_id_count':len(tasks),'fresh_tree_id_count':len(tasks),'unique_scaffold_count':len({x['scaffold_id'] for x in tasks}),'selection_policy':'TIER_NEUTRAL_STATIC_SCORE_ORDER_FROM_SCAFFOLD_DISJOINT_TRAIN_QUEUE','simulations_per_root':12,'selected_source_root_ids':[str(x['root_id']) for x in selected],'legacy_replay_used':False,'reward_version':s['reward_version'],'tasks':tasks};aup,aush=put(p/'cache/generation4_reward_v4_no_anchor_cycle_authorities',au)
 le={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':s['iteration_id'],'cycle_wave_index':0,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'checkpoint_sha256':s['parent_checkpoint_sha256'],'authority_sha256':aush,'fresh_tree_ids':[x['tree_id'] for x in tasks],'restored_tree_ids':[],'replay_by_cycle_wave':{},'rewarded_snapshot_by_tree_id':{},'historical_replay_namespace':'FORBIDDEN','old_tree_restore_allowed':False};lep,lesh=put(p/'cache/generation4_reward_v4_no_anchor_search_ledgers',le)
 out={'contract':'generation4-reward-v4-no-anchor-collection-binding-v3','status':'PASS','source_authority':str(sourcep),'source_authority_sha256':sourcesha,'source_split_requested_portfolio_sha256':requested,'resolved_canonical_portfolio':str(portfolio),'resolved_canonical_portfolio_sha256':portfolio.stem,'queue_root_coverage_verified':True,'collection_authority':str(aup),'collection_authority_sha256':aush,'search_ledger':str(lep),'search_ledger_sha256':lesh,'task_count':len(tasks),'simulations_per_root':12,'fresh_tree_each_iteration':True,'search_executed':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
