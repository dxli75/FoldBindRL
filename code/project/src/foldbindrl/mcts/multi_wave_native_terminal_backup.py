from __future__ import annotations
from typing import Any,Mapping,Sequence
from .multi_wave_terminal_backup_contract import qualify_terminal_backup,qualify_replay
from .multi_wave_terminal_backup_ledger import commit_once,load_ledger

class MultiWaveNativeBackupError(RuntimeError): pass

def apply_terminal_backup_once(*, tree: Any, path: Sequence[Any], event: Mapping[str,Any], ledger_path: str, state_snapshot_fingerprint: str, policy_target_fingerprint: str) -> dict[str,Any]:
    ledger=load_ledger(ledger_path);decision=qualify_terminal_backup(ledger=ledger,event=event);event_id=decision["backup_event_id"]
    applied=set(map(str,getattr(tree,"applied_terminal_event_ids",())))
    if decision["already_committed"]:
        return {"native_backup_applied":False,"duplicate_skipped":True,"ledger_reconciled":False,"decision":decision,"replay":qualify_replay(backup_decision=decision,committed_ledger=ledger,state_snapshot_fingerprint=state_snapshot_fingerprint,policy_target_fingerprint=policy_target_fingerprint)}
    if event_id in applied:
        committed=commit_once(ledger_path,event);final=load_ledger(ledger_path)
        return {"native_backup_applied":False,"duplicate_skipped":True,"ledger_reconciled":committed["committed"],"decision":decision,"replay":qualify_replay(backup_decision=decision,committed_ledger=final,state_snapshot_fingerprint=state_snapshot_fingerprint,policy_target_fingerprint=policy_target_fingerprint)}
    if not decision["terminal_backup_eligible"]:
        return {"native_backup_applied":False,"duplicate_skipped":False,"ledger_reconciled":False,"decision":decision,"replay":{"rl_replay_eligible":False,"replay_record_id":None}}
    tree.backup(path,float(decision["terminal_reward"]),source="TERMINAL_EVALUATION")
    applied.add(event_id);tree.applied_terminal_event_ids=sorted(applied)
    committed=commit_once(ledger_path,event)
    if not committed["committed"]: raise MultiWaveNativeBackupError("native backup completed but ledger commit failed")
    final=load_ledger(ledger_path);replay=qualify_replay(backup_decision=decision,committed_ledger=final,state_snapshot_fingerprint=state_snapshot_fingerprint,policy_target_fingerprint=policy_target_fingerprint)
    return {"native_backup_applied":True,"duplicate_skipped":False,"ledger_reconciled":False,"decision":decision,"replay":replay}
