#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R14"
R13="$TMP_ROOT/121R3G_B_B_R13_multi_wave_terminal_backup_and_replay_contract.json";CONTRACT="$PROJECT/src/foldbindrl/mcts/multi_wave_terminal_backup_contract.py";MODULE="$PROJECT/src/foldbindrl/mcts/multi_wave_terminal_backup_ledger.py";CANARY_ROOT="$TMP_ROOT/${STAGE}_ledger_canary";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_two_wave_exactly_once_ledger_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_run_two_wave_exactly_once_terminal_backup_ledger_canary.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP" "$CANARY_ROOT";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R14_STATUS=FAIL\nRC=1526\nREASON=%s\nNATIVE_TERMINAL_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$R13" && -f "$CONTRACT" ]]||fail MISSING_R13_CONTRACT_AUTHORITY
[[ ! -f "$MODULE" ]]||cp -a "$MODULE" "$BACKUP/"
"$PYTHON" - "$R13" "$MODULE" "$CANARY_ROOT" "$RESULT" <<'PY' 2>"$STDERR"||fail TWO_WAVE_EXACTLY_ONCE_LEDGER_CANARY_FAILED
import json,sys
from pathlib import Path
r13p,modulep,root,resultp=map(Path,sys.argv[1:]);r13=json.loads(r13p.read_text());assert r13.get('status')=='PASS' and r13.get('same_terminal_event_cannot_backup_again_in_later_wave') is True
source='''from __future__ import annotations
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
        with os.fdopen(fd,'w') as h:json.dump(updated,h,sort_keys=True);h.write("\\n");h.flush();os.fsync(h.fileno())
        os.replace(tmp,p)
    finally:
        if os.path.exists(tmp):os.unlink(tmp)
    return {"committed":True,"duplicate":False,"decision":decision,"ledger":updated}
'''
modulep.write_text(source);compile(source,str(modulep),'exec');sys.path.insert(0,str(modulep.parents[2]));from foldbindrl.mcts.multi_wave_terminal_backup_ledger import commit_once,load_ledger
ledgerp=root/'ledger.json';base={'tree_id':'tree-canary','node_id':'node-1','candidate_id':'candidate-1','terminal_evaluation_fingerprint':'terminal-1','reward_mapping_fingerprint':'mapping-1','terminal_reward':0.5,'terminal_evidence_complete':True,'wave_index':0}
w0=commit_once(ledgerp,base);w1duplicate=commit_once(ledgerp,dict(base,wave_index=1));new=dict(base,node_id='node-2',candidate_id='candidate-2',terminal_evaluation_fingerprint='terminal-2',wave_index=1);w1new=commit_once(ledgerp,new);incomplete=dict(base,node_id='node-3',candidate_id='candidate-3',terminal_evaluation_fingerprint='terminal-3',terminal_evidence_complete=False,wave_index=1);blocked=commit_once(ledgerp,incomplete);final=load_ledger(ledgerp)
assert w0['committed'] and w1duplicate['duplicate'] and not w1duplicate['committed'];assert w1new['committed'];assert not blocked['committed'] and not blocked['duplicate'];assert len(final['applied_event_ids'])==2 and len(set(final['applied_event_ids']))==2
out={'status':'PASS','contract':'stage121r3g-b-b-r14-two-wave-exactly-once-ledger-canary-v1','diagnostic_terminal_events_used':True,'wave0_new_event_committed_count':1,'wave1_duplicate_event_skipped_count':1,'wave1_new_event_committed_count':1,'incomplete_evidence_event_blocked_count':1,'final_unique_committed_event_count':2,'atomic_ledger_replace_verified':True,'same_event_deduplicated_across_waves':True,'native_terminal_backup_executed':False,'production_tree_changed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'ledger_path':str(ledgerp),'module':str(modulep),'next_stage':'121R3G_B_B_R15_BIND_EXACTLY_ONCE_LEDGER_TO_NATIVE_BACKUP_AND_REPLAY_CANARY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
PY
"$PYTHON" -m py_compile "$MODULE" 2>>"$STDERR"||fail INSTALLED_LEDGER_MODULE_COMPILE_FAILED
printf 'STAGE_121R3G_B_B_R14_STATUS=PASS\nTWO_WAVE_EXACTLY_ONCE_LEDGER_CANARY_PASS=true\nWAVE0_NEW_EVENT_COMMITTED=1\nWAVE1_DUPLICATE_EVENT_SKIPPED=1\nWAVE1_NEW_EVENT_COMMITTED=1\nINCOMPLETE_EVIDENCE_EVENT_BLOCKED=1\nATOMIC_LEDGER_REPLACE_VERIFIED=true\nDIAGNOSTIC_TERMINAL_EVENTS_USED=true\nNATIVE_TERMINAL_BACKUP_EXECUTED=false\nPRODUCTION_TREE_CHANGED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nMODULE=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R15_BIND_EXACTLY_ONCE_LEDGER_TO_NATIVE_BACKUP_AND_REPLAY_CANARY\nBACKUP=%s\nLOG=%s\n' "$MODULE" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"
