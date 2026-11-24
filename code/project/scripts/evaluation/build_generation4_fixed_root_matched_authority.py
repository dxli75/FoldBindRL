#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path

def load(p): return json.loads(Path(p).read_text())
def canon(x): return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def ident(x): return hashlib.sha256(canon(x)).hexdigest()
def put(root,doc):
    data=canon(doc); h=hashlib.sha256(data).hexdigest(); root.mkdir(parents=True,exist_ok=True); out=root/(h+'.json')
    if out.exists() and out.read_bytes()!=data: raise RuntimeError('content-address collision')
    if not out.exists():
        fd,tmp=tempfile.mkstemp(dir=root,prefix='.'+out.name); os.close(fd); Path(tmp).write_bytes(data); os.replace(tmp,out)
    return out,h

def main():
    q=argparse.ArgumentParser()
    q.add_argument('--project',type=Path,required=True); q.add_argument('--protocol',type=Path,required=True)
    q.add_argument('--generation',type=int,required=True); q.add_argument('--evaluation-id',required=True)
    q.add_argument('--source-production-authority',type=Path,required=True); q.add_argument('--result',type=Path,required=True)
    a=q.parse_args(); p=a.project.resolve(); proto=load(a.protocol); source=load(a.source_production_authority)
    if proto.get('contract')!='generation4-fixed-root-four-checkpoint-matched-budget-protocol-v1' or a.generation not in proto['checkpoint_generations']: raise RuntimeError('matched protocol differs')
    cp=str(proto['checkpoints'][str(a.generation)]); checkpoint=p/'checkpoints/mcts_policy_value'/(cp+'.pt')
    if not checkpoint.is_file(): raise RuntimeError('checkpoint absent')
    portfolio_path=p/'cache/generation4_mcts_root_portfolios'/(str(source['portfolio_sha256'])+'.json'); roots=load(portfolio_path).get('roots',[])
    byid={str(x['root_id']):x for x in roots}; ids=list(proto['fixed_source_root_ids'])
    if len(roots)!=512 or len(ids)!=32 or len(set(ids))!=32 or any(x not in byid for x in ids): raise RuntimeError('fixed root inventory differs')
    tasks=[]
    for slot,sid in enumerate(ids):
        old=byid[sid]; rid=ident({'evaluation_id':a.evaluation_id,'generation':a.generation,'slot':slot,'source_root_id':sid,'role':'FRESH_MATCHED_ROOT'}); tid=ident({'evaluation_id':a.evaluation_id,'root_id':rid,'collection_index':0})
        budget=int(source['tier_a_simulation_budget'] if old['root_tier']=='TIER_A_VERIFIED_PRIMARY' else source['tier_b_simulation_budget'])
        tasks.append({'cycle_id':a.evaluation_id,'wave_index':0,'activation_mode':'INITIALIZE_FRESH_TREE','root_id':rid,'tree_id':tid,'source_root_id':sid,'source_context_id':str(old['source_context_id']),'scaffold_id':str(old['scaffold_id']),'root_tier':str(old['root_tier']),'simulation_budget':budget,'geometry_design_mask_sha256':source['geometry_design_mask_sha256'],'on_demand_packing_required':True,'previous_rewarded_snapshot_required':False,'old_tree_statistics_inherited':False,'matched_budget_seed':int(proto['master_seed'])})
    authority={'contract':'generation4-new-checkpoint-cycle-wave0-authority-v1','status':'PASS','cycle_id':a.evaluation_id,'cycle_wave_index':0,'active_checkpoint_sha256':cp,'checkpoint_sha256':cp,'parent_generation':a.generation,'source_production_authority':str(a.source_production_authority.resolve()),'protocol_sha256':hashlib.sha256(a.protocol.read_bytes()).hexdigest(),'task_count':32,'selection_policy':'EXACT_FROZEN_32_SOURCE_ROOT_IDS_IN_PROTOCOL_ORDER','selected_source_root_ids':ids,'historical_reward_ranking_used':False,'old_tree_statistics_inherited':False,'training_forbidden':True,'promotion_forbidden':True,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','tasks':tasks}
    ap,ah=put(p/'cache/generation4_matched_budget_authorities',authority)
    tree_ids=[x['tree_id'] for x in tasks]
    coverage={'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':a.evaluation_id,'checkpoint_sha256':cp,'completed_cycle_wave_index':-1,'next_cycle_wave_index':0,'restored_tree_ids':[],'fresh_tree_ids':tree_ids,'rewarded_snapshot_by_tree_id':{},'replay_by_cycle_wave':{},'historical_replay_namespace':'MATCHED_EVALUATION_ISOLATED','old_tree_restore_allowed':False}
    bp,bh=put(p/'cache/generation4_matched_budget_coverages',coverage)
    result={'contract':'generation4-fixed-root-matched-budget-authority-result-v2','status':'PASS','generation':a.generation,'checkpoint_sha256':cp,'evaluation_id':a.evaluation_id,'authority':str(ap),'authority_sha256':ah,'bootstrap_coverage':str(bp),'bootstrap_coverage_sha256':bh,'task_count':32,'selected_source_root_ids':ids,'training_executed':False,'promotion_executed':False}
    a.result.parent.mkdir(parents=True,exist_ok=True); a.result.write_text(json.dumps(result,sort_keys=True)+'\n'); print(json.dumps(result,sort_keys=True))
if __name__=='__main__': main()
