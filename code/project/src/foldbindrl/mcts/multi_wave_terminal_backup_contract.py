from __future__ import annotations
import hashlib
import json
from typing import Any, Mapping

class MultiWaveTerminalContractError(RuntimeError):
    pass

def _digest(value: Mapping[str, Any]) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

def terminal_backup_event_id(*, tree_id: str, node_id: str, candidate_id: str, terminal_evaluation_fingerprint: str, reward_mapping_fingerprint: str) -> str:
    identity={"tree_id":str(tree_id),"node_id":str(node_id),"candidate_id":str(candidate_id),"terminal_evaluation_fingerprint":str(terminal_evaluation_fingerprint),"reward_mapping_fingerprint":str(reward_mapping_fingerprint)}
    if not all(identity.values()):
        raise MultiWaveTerminalContractError("terminal backup identity is incomplete")
    return _digest(identity)

def qualify_terminal_backup(*, ledger: Mapping[str, Any], event: Mapping[str, Any]) -> dict[str, Any]:
    event_id=terminal_backup_event_id(tree_id=event.get("tree_id",""),node_id=event.get("node_id",""),candidate_id=event.get("candidate_id",""),terminal_evaluation_fingerprint=event.get("terminal_evaluation_fingerprint",""),reward_mapping_fingerprint=event.get("reward_mapping_fingerprint",""))
    committed=set(map(str,ledger.get("applied_event_ids",())))
    reward=event.get("terminal_reward")
    evidence_complete=event.get("terminal_evidence_complete") is True
    eligible=evidence_complete and isinstance(reward,(int,float)) and event_id not in committed
    return {"backup_event_id":event_id,"already_committed":event_id in committed,"terminal_backup_eligible":eligible,"terminal_reward":float(reward) if isinstance(reward,(int,float)) else None,"wave_index":int(event.get("wave_index",-1))}

def qualify_replay(*, backup_decision: Mapping[str, Any], committed_ledger: Mapping[str, Any], state_snapshot_fingerprint: str, policy_target_fingerprint: str) -> dict[str, Any]:
    event_id=str(backup_decision.get("backup_event_id",""));committed=set(map(str,committed_ledger.get("applied_event_ids",())))
    eligible=bool(event_id and event_id in committed and state_snapshot_fingerprint and policy_target_fingerprint)
    payload={"backup_event_id":event_id,"state_snapshot_fingerprint":str(state_snapshot_fingerprint),"policy_target_fingerprint":str(policy_target_fingerprint)}
    return {"rl_replay_eligible":eligible,"replay_record_id":_digest(payload) if eligible else None}
