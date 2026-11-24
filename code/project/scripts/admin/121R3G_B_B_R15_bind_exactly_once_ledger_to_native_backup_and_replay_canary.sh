#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R15"
R14="$TMP_ROOT/121R3G_B_B_R14_two_wave_exactly_once_ledger_canary.json";ADAPTER="$PROJECT/src/foldbindrl/mcts/multi_wave_native_terminal_backup.py";CANARY_ROOT="$TMP_ROOT/${STAGE}_canary";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_native_backup_and_replay_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_bind_exactly_once_ledger_to_native_backup_and_replay_canary.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP" "$CANARY_ROOT";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R15_STATUS=FAIL\nRC=1527\nREASON=%s\nPRODUCTION_TREE_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$R14" ]]||fail MISSING_R14_LEDGER_AUTHORITY
[[ ! -f "$ADAPTER" ]]||cp -a "$ADAPTER" "$BACKUP/"
"$PYTHON" - "$R14" "$ADAPTER" "$CANARY_ROOT" "$RESULT" <<'PY' 2>"$STDERR"||fail NATIVE_BACKUP_REPLAY_ADAPTER_CANARY_FAILED
import json,sys
from pathlib import Path
r14p,adapterp,root,resultp=map(Path,sys.argv[1:]);r14=json.loads(r14p.read_text());assert r14.get('status')=='PASS' and r14.get('same_event_deduplicated_across_waves') is True
source='''from __future__ import annotations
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
'''
adapterp.write_text(source);compile(source,str(adapterp),'exec');sys.path.insert(0,str(adapterp.parents[2]));from foldbindrl.mcts.multi_wave_native_terminal_backup import apply_terminal_backup_once
class SpyTree:
 def __init__(self):self.applied_terminal_event_ids=[];self.calls=[]
 def backup(self,path,value,source):self.calls.append({'path':list(path),'value':value,'source':source})
tree=SpyTree();ledger=str(root/'ledger.json');base={'tree_id':'tree','node_id':'node1','candidate_id':'candidate1','terminal_evaluation_fingerprint':'terminal1','reward_mapping_fingerprint':'mapping','terminal_reward':0.6,'terminal_evidence_complete':True,'wave_index':0}
w0=apply_terminal_backup_once(tree=tree,path=['root','node1'],event=base,ledger_path=ledger,state_snapshot_fingerprint='snapshot0',policy_target_fingerprint='policy0');w1dup=apply_terminal_backup_once(tree=tree,path=['root','node1'],event=dict(base,wave_index=1),ledger_path=ledger,state_snapshot_fingerprint='snapshot1',policy_target_fingerprint='policy1');assert w0['native_backup_applied'] and w0['replay']['rl_replay_eligible'];assert not w1dup['native_backup_applied'] and w1dup['duplicate_skipped'] and len(tree.calls)==1
recovery_tree=SpyTree();recovery_tree.applied_terminal_event_ids=list(tree.applied_terminal_event_ids);recovery_ledger=str(root/'recovery-ledger.json');reconciled=apply_terminal_backup_once(tree=recovery_tree,path=['root','node1'],event=dict(base,wave_index=1),ledger_path=recovery_ledger,state_snapshot_fingerprint='snapshot1',policy_target_fingerprint='policy1');assert not reconciled['native_backup_applied'] and reconciled['ledger_reconciled'] and not recovery_tree.calls and reconciled['replay']['rl_replay_eligible']
incomplete=dict(base,node_id='node2',candidate_id='candidate2',terminal_evaluation_fingerprint='terminal2',terminal_evidence_complete=False);blocked=apply_terminal_backup_once(tree=tree,path=['root','node2'],event=incomplete,ledger_path=ledger,state_snapshot_fingerprint='snapshot1',policy_target_fingerprint='policy2');assert not blocked['native_backup_applied'] and len(tree.calls)==1
out={'status':'PASS','contract':'stage121r3g-b-b-r15-native-backup-and-replay-adapter-canary-v1','isolated_native_backup_api_called_count':len(tree.calls),'wave0_native_backup_applied_count':1,'wave1_duplicate_native_backup_skipped_count':1,'recovery_ledger_reconciliation_without_rebackup_verified':True,'incomplete_evidence_native_backup_blocked':True,'committed_event_replay_eligible':True,'state_and_policy_fingerprint_required':True,'diagnostic_tree_used':True,'production_tree_changed':False,'production_native_terminal_backup_executed':False,'production_replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'adapter':str(adapterp),'next_stage':'121R3G_B_B_R16_PERSIST_TERMINAL_EVENT_IDS_IN_TREE_SNAPSHOTS_AND_RUN_RESTORE_CANARY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
PY
"$PYTHON" -m py_compile "$ADAPTER" 2>>"$STDERR"||fail INSTALLED_ADAPTER_COMPILE_FAILED
printf 'STAGE_121R3G_B_B_R15_STATUS=PASS\nNATIVE_BACKUP_API_BOUND_TO_EXACTLY_ONCE_LEDGER=true\nWAVE1_DUPLICATE_BACKUP_SKIPPED=true\nRECOVERY_LEDGER_RECONCILIATION_WITHOUT_REBACKUP=true\nCOMMITTED_EVENT_REPLAY_ELIGIBLE=true\nDIAGNOSTIC_TREE_USED=true\nPRODUCTION_TREE_CHANGED=false\nPRODUCTION_NATIVE_TERMINAL_BACKUP_EXECUTED=false\nPRODUCTION_REPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nADAPTER=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R16_PERSIST_TERMINAL_EVENT_IDS_IN_TREE_SNAPSHOTS_AND_RUN_RESTORE_CANARY\nBACKUP=%s\nLOG=%s\n' "$ADAPTER" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"
