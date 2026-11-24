from __future__ import annotations
import hashlib,json,os,tempfile
from pathlib import Path

CONTRACT="generation4-reward-v4-no-anchor-transaction-state-v1"
REWARD_VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
PHASES=("INITIALIZED","COLLECTING","COLLECTION_COMPLETE","REWARD_V4_COMMITTED","SEMANTIC_REPLAY_V4_COMMITTED","TENSORS_V4_COMMITTED","TRAINING_COMPLETE","VALIDATION_COMPLETE","PROMOTION_COMPLETE")

def canonical(value):return (json.dumps(value,sort_keys=True,separators=(",",":"))+"\n").encode()
def digest(value):return hashlib.sha256(canonical(value)).hexdigest()
def atomic(path,value):
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_bytes(canonical(value));os.replace(tmp,path)
def validate(state):
    if state.get("contract")!=CONTRACT:raise RuntimeError("V4 transaction state contract differs")
    if state.get("reward_version")!=REWARD_VERSION:raise RuntimeError("V4 reward version differs")
    if state.get("phase") not in PHASES:raise RuntimeError("V4 transaction phase differs")
    if state.get("legacy_replay_allowed") is not False or state.get("v3_runner_allowed") is not False:raise RuntimeError("legacy data path enabled")
    if int(state.get("successful_root_target",0))<2:raise RuntimeError("successful root target invalid")
    return True
def transition(path,expected,new_phase,updates):
    state=json.loads(Path(path).read_text());validate(state)
    if state["phase"]!=expected:raise RuntimeError("non-atomic V4 phase transition")
    if PHASES.index(new_phase)!=PHASES.index(expected)+1:raise RuntimeError("V4 phase skip forbidden")
    state.update(updates);state["phase"]=new_phase;validate(state);atomic(path,state);return state
