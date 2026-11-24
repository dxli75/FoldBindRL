#!/usr/bin/env python3
from __future__ import annotations
import argparse,json
from pathlib import Path
from foldbindrl.runtime.generation4_single_mcts_rl_iteration import initialize
def main():
    p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);p.add_argument('--iteration-id',required=True);p.add_argument('--result',type=Path,required=True);a=p.parse_args()
    state_path,state=initialize(project=a.project.resolve(),iteration_id=a.iteration_id)
    out={"contract":"r73-r39-single-mcts-rl-iteration-initialization-v1","status":"PASS","state":str(state_path),"parent_generation":state["parent_generation"],"parent_checkpoint_sha256":state["parent_checkpoint_sha256"],"replay_namespace":state["replay_namespace"],"legacy_replay_allowed":False,"collection_count_required":1,"search_executed":False,"training_executed":False,"next_stage":"BIND_REAL_SINGLE_MCTS_REWARD_REPLAY_TRAINING_VALIDATION_PROMOTION_COMMANDS"}
    a.result.parent.mkdir(parents=True,exist_ok=True);a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
