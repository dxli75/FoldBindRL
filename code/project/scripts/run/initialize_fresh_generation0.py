#!/usr/bin/env python3
import argparse, hashlib, json, os, sys
from pathlib import Path
import torch
from torch import nn

def sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def canonical(x): return json.dumps(x, sort_keys=True, separators=(",", ":")).encode() + b"\n"
def atomic(path, data):
    tmp = path.with_name(path.name + f".tmp.{os.getpid()}")
    tmp.write_bytes(data); os.replace(tmp, path)
def last_linear(module):
    values = [m for m in module.modules() if isinstance(m, nn.Linear)]
    if not values: raise RuntimeError("neutral output head has no linear layer")
    return values[-1]

def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--project',type=Path,required=True); ap.add_argument('--result',type=Path,required=True); a=ap.parse_args()
    project=a.project.resolve(); sys.path.insert(0,str(project/'src'))
    from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
    from foldbindrl.training.mcts_joint_training import FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT, model_state_fingerprint, clone_cpu_state
    torch.manual_seed(20260828); model=PackingAwarePolicyValueNetwork()
    for module in (model.geometry_network.policy_delta, model.geometry_network.value_head, model.packing_action_head, model.packing_value_head):
        layer=last_linear(module); nn.init.zeros_(layer.weight)
        if layer.bias is not None: nn.init.zeros_(layer.bias)
    meta={"contract":FRESH_POLICY_VALUE_CHECKPOINT_CONTRACT,"target_id":"pdl1_generic_v1","generation":0,"architecture":model.architecture,"random_seed":20260828,"initialization":"DETERMINISTIC_RANDOM_TRUNK_WITH_NEUTRAL_POLICY_VALUE_OUTPUT_HEADS","model_state_fingerprint":model_state_fingerprint(model),"policy_weights_trained":False,"value_weights_trained":False,"geometry_trunk_frozen":False,"full_network_training_required":True,"rl_replay_record_count":0,"reward_version":"GENERATION4_STRUCTURE_ONLY_REWARD_V3","legacy_replay_allowed":False,"production_mcts_eligible":True,"production_rl_training_eligible":True}
    root=project/'checkpoints/mcts_policy_value'; root.mkdir(parents=True,exist_ok=True); tmp=root/f'tmp.fresh.{os.getpid()}.pt'; torch.save({"metadata":meta,"model_state_dict":clone_cpu_state(model)},tmp); digest=sha(tmp); checkpoint=root/f'{digest}.pt'
    if checkpoint.exists(): tmp.unlink()
    else: os.replace(tmp,checkpoint)
    atomic(checkpoint.with_suffix('.json'),canonical({**meta,"checkpoint_sha256":digest}))
    registry=project/'releases/model_registry/pdl1_generic_v1'; registry.mkdir(parents=True,exist_ok=True)
    manifest={"contract":"promoted-mcts-policy-value-model-v1","target_id":"pdl1_generic_v1","generation":0,"checkpoint_sha256":digest,"checkpoint_relative_path":f"checkpoints/mcts_policy_value/{digest}.pt","model_state_fingerprint":meta['model_state_fingerprint'],"promotion_status":"ACTIVE_FOR_NEXT_MCTS_CYCLE","bootstrap_initialization":True}
    mb=canonical(manifest); msha=hashlib.sha256(mb).hexdigest(); atomic(registry/f'{msha}.json',mb)
    current=registry/'CURRENT.json'; backup=registry/'CURRENT.pre-r47-r1.json'
    if current.is_file() and not backup.exists(): backup.write_bytes(current.read_bytes())
    pointer={"contract":"active-mcts-model-pointer-v1","target_id":"pdl1_generic_v1","status":"ACTIVE","generation":0,"checkpoint_sha256":digest,"model_state_fingerprint":meta['model_state_fingerprint'],"promotion_manifest_sha256":msha}
    atomic(current,canonical(pointer))
    out={"contract":"r73-r47-r1-fresh-generation0-install-v1","status":"PASS","generation":0,"checkpoint":str(checkpoint),"checkpoint_sha256":digest,"current_pointer":str(current),"old_pointer_backup":str(backup),"full_network_training_required":True,"old_replay_allowed":False,"search_executed":False,"training_executed":False,"promotion_executed":False,"next_stage":"R73_R48_FINAL_SINGLE_MCTS_RL_LAUNCH_PREFLIGHT"}; a.result.write_text(json.dumps(out,sort_keys=True)+'\n'); print(json.dumps(out,sort_keys=True))
if __name__=='__main__': main()
