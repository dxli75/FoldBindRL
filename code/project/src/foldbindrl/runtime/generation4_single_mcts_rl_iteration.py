"""Checkpoint-generation scoped state for one MCTS collection followed by one RL transaction."""
from __future__ import annotations
import hashlib, json, os, tempfile
from pathlib import Path
from typing import Any

CONTRACT="generation4-single-mcts-rl-iteration-state-v1"
REWARD_VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V3"

def canonical(value: Any) -> bytes:
    return json.dumps(value,sort_keys=True,separators=(",",":"),ensure_ascii=True).encode()

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def atomic(path: Path, value: dict) -> None:
    path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd)
    try: Path(tmp).write_bytes(canonical(value));os.replace(tmp,path)
    finally:
        if Path(tmp).exists():Path(tmp).unlink()

def initialize(*,project:Path,iteration_id:str,target_id:str="pdl1_generic_v1")->tuple[Path,dict]:
    if not iteration_id or "/" in iteration_id or "\\" in iteration_id:raise ValueError("invalid iteration id")
    registry=project/"releases/model_registry"/target_id;pointer_path=registry/"CURRENT.json"
    pointer=json.loads(pointer_path.read_text());checkpoint_sha=str(pointer.get("checkpoint_sha256",""));generation=int(pointer.get("generation",-1))
    checkpoint=project/"checkpoints/mcts_policy_value"/(checkpoint_sha+".pt")
    if len(checkpoint_sha)!=64 or not checkpoint.is_file() or sha(checkpoint)!=checkpoint_sha:raise RuntimeError("active checkpoint identity differs")
    root=project/"runs/generation4_single_mcts_rl_iterations"/f"generation{generation:04d}"/iteration_id
    state_path=root/"iteration.state.json"
    if state_path.exists():
        state=json.loads(state_path.read_text())
        if state.get("contract")!=CONTRACT or state.get("parent_checkpoint_sha256")!=checkpoint_sha:raise RuntimeError("iteration state collision")
        return state_path,state
    state={"contract":CONTRACT,"status":"INITIALIZED","iteration_id":iteration_id,"target_id":target_id,"parent_generation":generation,"parent_checkpoint":str(checkpoint),"parent_checkpoint_sha256":checkpoint_sha,"reward_version":REWARD_VERSION,"boltz_confidence_used":False,"boltz_affinity_used":False,"legacy_replay_allowed":False,"replay_namespace":str(root/"replay_v3"),"collection_count_required":1,"mcts_collection_completed":False,"reward_completed":False,"replay_committed":False,"training_completed":False,"validation_completed":False,"promotion_completed":False,"next_iteration_checkpoint_sha256":None}
    atomic(state_path,state);return state_path,state

def transition(path:Path,expected:str,new_status:str,**fields:Any)->dict:
    state=json.loads(path.read_text())
    if state.get("contract")!=CONTRACT or state.get("status")!=expected:raise RuntimeError("single-iteration state transition differs")
    state.update(fields);state["status"]=new_status;atomic(path,state);return state
