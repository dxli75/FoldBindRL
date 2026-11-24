from __future__ import annotations
import json,os,tempfile
from pathlib import Path
from typing import Any,Mapping
from .multi_wave_terminal_backup_contract import qualify_terminal_backup

class MultiWaveTerminalLedgerError(RuntimeError): pass

def load_ledger(path: str | os.PathLike[str]) -> dict[str,Any]:
    p=Path(path)
    if not p.exists(): return {"contract":"generation4-multi-wave-terminal-backup-ledger-v1","applied_event_ids":[],"events":[]}
    doc=json.loads(p.read_text())
    if doc.get("contract")!="generation4-multi-wave-terminal-backup-ledger-v1": raise MultiWaveTerminalLedgerError("ledger contract differs")
    return doc

def commit_once(path: str | os.PathLike[str], event: Mapping[str,Any]) -> dict[str,Any]:
    p=Path(path);p.parent.mkdir(parents=True,exist_ok=True);ledger=load_ledger(p);decision=qualify_terminal_backup(ledger=ledger,event=event)
    if decision["already_committed"]: return {"committed":False,"duplicate":True,"decision":decision,"ledger":ledger}
    if not decision["terminal_backup_eligible"]: return {"committed":False,"duplicate":False,"decision":decision,"ledger":ledger}
    updated=dict(ledger);updated["applied_event_ids"]=[*ledger["applied_event_ids"],decision["backup_event_id"]];updated["events"]=[*ledger["events"],{"backup_event_id":decision["backup_event_id"],"tree_id":str(event["tree_id"]),"node_id":str(event["node_id"]),"candidate_id":str(event["candidate_id"]),"terminal_evaluation_fingerprint":str(event["terminal_evaluation_fingerprint"]),"reward_mapping_fingerprint":str(event["reward_mapping_fingerprint"]),"terminal_reward":decision["terminal_reward"],"first_committed_wave_index":decision["wave_index"]}]
    fd,tmp=tempfile.mkstemp(prefix='.'+p.name+'.',dir=p.parent)
    try:
        with os.fdopen(fd,'w') as h:json.dump(updated,h,sort_keys=True);h.write("\n");h.flush();os.fsync(h.fileno())
        os.replace(tmp,p)
    finally:
        if os.path.exists(tmp):os.unlink(tmp)
    return {"committed":True,"duplicate":False,"decision":decision,"ledger":updated}
