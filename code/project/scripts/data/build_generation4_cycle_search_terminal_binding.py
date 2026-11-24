#!/usr/bin/env python3
import argparse,hashlib,json
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def canon(x):return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def main():
 p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);p.add_argument('--result',type=Path,required=True);a=p.parse_args();project=a.project.resolve()
 r3=load('/tmp/a_x/121R3G_B_B_R73_R3_CYCLE_WAVE0_AUTHORITY.json');authp=Path(r3['cycle_wave0_authority']);auth=load(authp)
 sourcep=Path(auth['source_production_authority']);source=load(sourcep)
 portfolio_path=project/'cache/generation4_mcts_root_portfolios'/(source['portfolio_sha256']+'.json');portfolio=load(portfolio_path);roots={str(x['root_id']):x for x in portfolio['roots']}
 query_path=project/'cache/generation4_queryable_mcts_contexts'/(source['queryable_context_sha256']+'.json');query=load(query_path);queries={str(x['portfolio_root_id']):x for x in query['records']}
 resolved=[]
 for task in auth['tasks']:
  inherited=task['activation_mode']=='INITIALIZE_TREE_FROM_LINEAGE_SEED';source_root=str(task['source_lineage']['old_root_id'] if inherited else task['source_root_id'])
  if source_root not in roots:raise RuntimeError('source portfolio root absent: '+source_root)
  root=roots[source_root];seq=str(task['initial_sequence'] if inherited else root['initial_sequence'])
  if task['root_tier']=='TIER_B_UNVERIFIED_QUERYABLE' and source_root not in queries:raise RuntimeError('Tier B query authority absent: '+source_root)
  resolved.append({'cycle_id':auth['cycle_id'],'cycle_wave_index':0,'root_id':task['root_id'],'tree_id':task['tree_id'],'root_tier':task['root_tier'],'source_root_id':source_root,'source_context_id':task['source_context_id'],'scaffold_id':task['scaffold_id'],'initial_sequence':seq,'simulation_budget':task['simulation_budget'],'activation_mode':task['activation_mode'],'old_tree_restore_allowed':False,'source_lineage':task.get('source_lineage'),'terminal_inventory_identity_fields':['cycle_id','cycle_wave_index','root_id','tree_id','node_id','initial_sequence','terminal_sequence','source_lineage']})
 if len(resolved)!=32 or len({x['initial_sequence'] for x in resolved[:10]})!=10:raise RuntimeError('resolved cycle search binding differs')
 binding={'contract':'generation4-checkpoint-scoped-cycle-search-terminal-binding-v1','status':'PASS','cycle_id':auth['cycle_id'],'cycle_wave_index':0,'checkpoint_sha256':auth['checkpoint_sha256'],'cycle_authority':str(authp),'cycle_authority_sha256':authp.stem,'source_production_authority':str(sourcep),'source_portfolio':str(portfolio_path),'source_queryable_contexts':str(query_path),'task_count':32,'tier_a_seed_count':10,'tier_b_fresh_count':22,'inherited_seed_sequence_count':10,'source_root_resolution_count':32,'old_tree_restore_allowed':False,'terminal_inventory_cycle_identity_required':True,'tasks':resolved}
 b=canon(binding);h=hashlib.sha256(b).hexdigest();outdir=project/'cache/generation4_cycle_search_terminal_bindings';outdir.mkdir(parents=True,exist_ok=True);out=outdir/(h+'.json');out.write_bytes(b)
 result={'contract':'stage-r73-r6-cycle-aware-search-terminal-binding-canary-v1','status':'PASS','cycle_id':auth['cycle_id'],'binding':str(out),'binding_sha256':h,'task_count':32,'source_root_resolution_count':32,'inherited_seed_sequence_count':10,'terminal_inventory_cycle_identity_required':True,'old_tree_restore_allowed':False,'gpu_search_executed':False,'new_cycle_started':False,'next_stage':'R73_R7_INSTALL_REAL_CYCLE_AWARE_SEARCH_EXECUTOR_AND_READ_ONLY_FORWARD_CANARY'}
 a.result.write_bytes(canon(result));print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
