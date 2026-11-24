from __future__ import annotations
import hashlib,json,math

REWARD_VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"

def semantic_state_document(*,root_id,source_context_id,sequence,mutation_history,remaining_budget,pose_id):
    return {"root_id":str(root_id),"source_context_id":str(source_context_id),"pose_id":str(pose_id),"sequence":str(sequence),"mutation_history":[list(x) for x in mutation_history],"remaining_budget":int(remaining_budget)}

def semantic_state_id(**kwargs):
    doc=semantic_state_document(**kwargs)
    return hashlib.sha256(json.dumps(doc,sort_keys=True,separators=(",",":")).encode()).hexdigest()

def aggregate_unique_terminal_returns(events):
    unique={}
    for event_id,value in events:
        value=float(value)
        if not math.isfinite(value): raise RuntimeError("non-finite terminal return")
        event_id=str(event_id)
        if not event_id: raise RuntimeError("terminal event identity absent")
        if event_id in unique and abs(unique[event_id]-value)>1e-12: raise RuntimeError("terminal event reward conflict")
        unique[event_id]=value
    if not unique: raise RuntimeError("semantic state has no terminal return")
    return sum(unique.values())/len(unique),tuple(sorted(unique))
