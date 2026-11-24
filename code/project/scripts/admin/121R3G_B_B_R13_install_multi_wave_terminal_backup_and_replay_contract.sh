#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R13"
R12="$TMP_ROOT/121R3G_B_B_R12_R4_bounded_two_wave_canary.json";MODULE="$PROJECT/src/foldbindrl/mcts/multi_wave_terminal_backup_contract.py";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_multi_wave_terminal_backup_and_replay_contract.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_install_multi_wave_terminal_backup_and_replay_contract.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R13_STATUS=FAIL\nRC=1525\nREASON=%s\nNATIVE_TERMINAL_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$R12" ]]||fail MISSING_R12_PASS_AUTHORITY
[[ ! -f "$MODULE" ]]||cp -a "$MODULE" "$BACKUP/"
"$PYTHON" - "$R12" "$MODULE" "$RESULT" <<'PY' 2>"$STDERR"||fail CONTRACT_INSTALL_OR_CANARY_FAILED
import hashlib,json,sys
from pathlib import Path
r12p,modulep,resultp=map(Path,sys.argv[1:]);r12=json.loads(r12p.read_text())
assert r12.get('status')=='PASS' and r12.get('wave_count')==2
assert r12.get('same_tree_identity_across_waves') is True
assert r12.get('visit_or_backup_monotonicity_verified') is True
source='''from __future__ import annotations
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
'''
modulep.write_text(source);compile(source,str(modulep),'exec')
sys.path.insert(0,str(modulep.parents[2]));from foldbindrl.mcts.multi_wave_terminal_backup_contract import qualify_terminal_backup,qualify_replay
base={'tree_id':'tree','node_id':'node','candidate_id':'candidate','terminal_evaluation_fingerprint':'terminal','reward_mapping_fingerprint':'mapping','terminal_reward':0.4,'terminal_evidence_complete':True,'wave_index':0}
d0=qualify_terminal_backup(ledger={'applied_event_ids':[]},event=base);d1=qualify_terminal_backup(ledger={'applied_event_ids':[d0['backup_event_id']]},event=dict(base,wave_index=1));assert d0['terminal_backup_eligible'] and d1['already_committed'] and not d1['terminal_backup_eligible'];q0=qualify_replay(backup_decision=d0,committed_ledger={'applied_event_ids':[]},state_snapshot_fingerprint='s',policy_target_fingerprint='p');q1=qualify_replay(backup_decision=d0,committed_ledger={'applied_event_ids':[d0['backup_event_id']]},state_snapshot_fingerprint='s',policy_target_fingerprint='p');assert not q0['rl_replay_eligible'] and q1['rl_replay_eligible']
out={'status':'PASS','contract':'stage121r3g-b-b-r13-multi-wave-terminal-backup-and-replay-contract-v1','r12_two_wave_authority_verified':True,'terminal_event_identity_excludes_wave_index':True,'same_terminal_event_cannot_backup_again_in_later_wave':True,'terminal_evidence_required_before_backup':True,'replay_requires_committed_backup_event':True,'replay_requires_state_and_policy_fingerprints':True,'native_terminal_backup_executed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'module':str(modulep),'next_stage':'121R3G_B_B_R14_RUN_TWO_WAVE_EXACTLY_ONCE_TERMINAL_BACKUP_CANARY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True))
PY
"$PYTHON" -m py_compile "$MODULE" 2>>"$STDERR"||fail INSTALLED_MODULE_COMPILE_FAILED
printf 'STAGE_121R3G_B_B_R13_STATUS=PASS\nMULTI_WAVE_TERMINAL_BACKUP_CONTRACT_READY=true\nSAME_TERMINAL_EVENT_DEDUPLICATED_ACROSS_WAVES=true\nTERMINAL_EVIDENCE_REQUIRED=true\nREPLAY_REQUIRES_COMMITTED_BACKUP=true\nNATIVE_TERMINAL_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nMODULE=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R14_RUN_TWO_WAVE_EXACTLY_ONCE_TERMINAL_BACKUP_CANARY\nBACKUP=%s\nLOG=%s\n' "$MODULE" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"
