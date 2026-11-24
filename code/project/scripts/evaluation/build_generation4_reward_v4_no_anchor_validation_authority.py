#!/usr/bin/env python3
import argparse,hashlib,json,os
from pathlib import Path
V='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(Path(p).read_text())
def canonical(x):return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def digest(x):return hashlib.sha256(canonical(x)).hexdigest()
def put(root,doc):
 b=canonical(doc);h=hashlib.sha256(b).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=b:raise RuntimeError('content collision')
 if not p.exists():p.write_bytes(b)
 return p,h
def budget(n):return min(n,6,max(2,(n+1)//2))
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--split-config',type=Path,required=True);q.add_argument('--source-authority',type=Path,required=True);q.add_argument('--checkpoint',type=Path,required=True);q.add_argument('--matched-seed',required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();d=load(a.split_config);source=load(a.source_authority);mask_sha=source['geometry_design_mask_sha256'];mp=p/'cache/generation4_geometry_bound_design_position_masks'/(mask_sha+'.json');mp=mp if mp.is_file() else p/'cache/geometry_bound_design_position_masks'/(mask_sha+'.json');mask=load(mp);byctx={str(x['context_id']):x for x in mask['records']};all_roots=sorted([x for x in d['roots'] if x['split']=='VALIDATION'],key=lambda x:(str(x.get('scaffold_id','')),str(x['root_id'])))
 if not all_roots:raise RuntimeError('VALIDATION roots empty')
 count=int(os.environ.get('VALIDATION_ROOT_COUNT','5'))
 if count!=5:raise RuntimeError('transaction validation root count must be exactly 5')
 if len(all_roots)<count:raise RuntimeError('insufficient VALIDATION roots')
 indices=[round(i*(len(all_roots)-1)/(count-1)) for i in range(count)]
 roots=[all_roots[i] for i in indices]
 panel=[str(x['root_id']) for x in roots];cycle=digest({'checkpoint':a.checkpoint.stem,'roots':panel,'budget':12,'matched_seed':a.matched_seed});tasks=[];seedmap={}
 for x in roots:
  rid=str(x['root_id']);seed=int(digest({'matched_seed':a.matched_seed,'root_id':rid})[:15],16);seedmap[rid]=seed;positions=byctx[str(x['source_context_id'])]['designable_interface_positions'];n=len(set(map(int,positions)));tasks.append({'activation_mode':'INITIALIZE_FRESH_TREE','cycle_id':cycle,'geometry_design_mask_sha256':mask_sha,'mutation_budget':budget(n),'old_tree_statistics_inherited':False,'on_demand_packing_required':True,'packing_runtime_mode':'PREVERIFIED' if x.get('packing_preverified') else 'PERSISTENT_ON_DEMAND','previous_rewarded_snapshot_required':False,'root_id':rid,'source_root_id':rid,'root_tier':'TIER_A_VERIFIED_PRIMARY' if x.get('packing_preverified') else 'TIER_B_UNVERIFIED_QUERYABLE','scaffold_id':x['scaffold_id'],'simulation_budget':12,'source_context_id':x['source_context_id'],'tree_id':digest({'cycle':cycle,'root':rid,'seed':seed}),'search_seed':seed,'wave_index':0})
 au={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':cycle,'cycle_wave_index':0,'checkpoint_sha256':a.checkpoint.stem,'source_production_authority':str(a.source_authority.resolve()),'source_root_portfolio':source.get('portfolio_sha256'),'tasks':tasks,'task_count':len(tasks),'selected_source_root_ids':panel,'source_root_ids':panel,'root_seed_map':seedmap,'search_seed':a.matched_seed,'simulation_budget_by_root':{x:12 for x in panel},'simulations_per_root':12,'reward_version':V,'split':'VALIDATION','old_tree_statistics_inherited':False,'legacy_replay_used':False};ap,ah=put(p/'cache/generation4_reward_v4_no_anchor_validation_authorities',au)
 le={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':cycle,'cycle_wave_index':0,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'checkpoint_sha256':a.checkpoint.stem,'authority_sha256':ah,'fresh_tree_ids':[x['tree_id'] for x in tasks],'restored_tree_ids':[],'replay_by_cycle_wave':{},'rewarded_snapshot_by_tree_id':{},'historical_replay_namespace':'FORBIDDEN','old_tree_restore_allowed':False};lp,lh=put(p/'cache/generation4_reward_v4_no_anchor_validation_search_ledgers',le)
 out={'contract':'generation4-reward-v4-no-anchor-validation-authority-binding-v3','status':'PASS','split':'VALIDATION','reward_version':V,'checkpoint_sha256':a.checkpoint.stem,'authority':str(ap),'authority_sha256':ah,'search_ledger':str(lp),'search_ledger_sha256':lh,'source_root_ids':panel,'root_seed_map':seedmap,'search_seed':a.matched_seed,'simulation_budget_by_root':{x:12 for x in panel},'simulations_per_root':12,'validation_root_count':len(panel),'validation_panel_policy':'FIXED_FIVE_EVENLY_SPACED_OVER_SCAFFOLD_ROOT_ORDER','periodic_validation_forbidden':True,'full_validation_forbidden':True,'locked_test_opened':False,'fresh_tree':True};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
