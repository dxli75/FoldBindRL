#!/usr/bin/env python3
import argparse,hashlib,json,os,subprocess
from pathlib import Path
PHASES=("INITIALIZED","COLLECTING","COLLECTION_COMPLETE","REWARD_V4_COMMITTED","SEMANTIC_REPLAY_V4_COMMITTED","TENSORS_V4_COMMITTED","TRAINING_COMPLETE","VALIDATION_COMPLETE","PROMOTION_COMPLETE")
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--transaction-state',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,required=True);q.add_argument('--preflight-only',action='store_true');q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();s=load(a.transaction_state)
 checks={'contract':s.get('contract')=='generation4-reward-v4-no-anchor-transaction-state-v1','phase':s.get('phase') in PHASES,'reward':s.get('reward_version')=='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE','precompute':s.get('search_precompute_guard_passed') is True,'budget':s.get('simulations_per_root')==12,'packing':Path(p/'cache/generation4_persistent_on_demand_packing_decisions').is_dir(),'legacy_forbidden':s.get('v3_runner_allowed') is False and s.get('v3_dataset_tensor_training_commands_allowed') is False,'locked_test':s.get('locked_test_opened') is False,'prospective_validation':s.get('promotion_requires_prospective_validation') is True,'reward_writer_isolated':s.get('reward_v4_transaction_writer_isolated') is True}
 collection_ok=all(v for k,v in checks.items() if k!='reward_writer_isolated');full_ok=all(checks.values())
 if not a.preflight_only:raise RuntimeError('R88 orchestrator execution is locked until R89 isolates Reward V4 writers')
 out={'contract':'generation4-reward-v4-no-anchor-formal-transaction-preflight-v1','status':'PASS','checks':checks,'collection_launch_eligible':collection_ok,'full_transaction_launch_eligible':full_ok,'execution_locked':not full_ok,'phase':s['phase'],'physical_gpu_id':a.physical_gpu_id,'search_executed':False,'training_executed':False,'promotion_executed':False,'next_stage':'R89_ISOLATE_REWARD_V4_TRANSACTION_WRITERS_AND_LAUNCH_COLLECTION'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
