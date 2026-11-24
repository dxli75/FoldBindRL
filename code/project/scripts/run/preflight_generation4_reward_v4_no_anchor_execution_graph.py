#!/usr/bin/env python3
import argparse,hashlib,json
from pathlib import Path
VERSION='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--transaction-state',type=Path,required=True);q.add_argument('--collection-binding',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();state=json.loads(a.transaction_state.read_text());collection=json.loads(a.collection_binding.read_text())
 checks={'transaction_initialized':state.get('phase')=='INITIALIZED','reward_v4_no_anchor':state.get('reward_version')==VERSION,'fixed_simulations_12':state.get('simulations_per_root')==12,'dynamic_mutation_budget':state.get('fixed_global_mutation_budget_forbidden') is True,'collection_bound':collection.get('status')=='PASS' and collection.get('simulations_per_root')==12,'persistent_search_exact':sha(p/'scripts/run/run_generation4_reward_v4_no_anchor_search.py')==state.get('v4_search_sha256'),'v3_runner_forbidden':state.get('v3_runner_allowed') is False,'locked_test_closed':state.get('locked_test_opened') is False}
 if not all(checks.values()):raise RuntimeError('V4 execution graph preflight failed '+json.dumps(checks,sort_keys=True))
 stages=['COLLECTION','REWARD_V4_NO_ANCHOR','SEMANTIC_REPLAY_V4','TENSOR_V4','FULL_NETWORK_TRAINING','SCAFFOLD_DISJOINT_VALIDATION','ATOMIC_PROMOTION']
 out={'contract':'generation4-reward-v4-no-anchor-execution-graph-preflight-v1','status':'PASS','checks':checks,'stages':stages,'collection_authority':collection['collection_authority'],'search_ledger':collection['search_ledger'],'persistent_packing_cache':str(p/'cache/generation4_persistent_on_demand_packing_decisions'),'launch_eligible':False,'search_executed':False,'training_executed':False,'promotion_executed':False,'next_stage':'R85_RESOLVE_RUNTIME_ARTIFACTS_AND_RUN_SEARCH_PRECOMPUTE_GUARD'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
