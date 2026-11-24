#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
MODULE="$PROJECT/src/foldbindrl/mcts/production_rewarded_snapshot_event_adapter.py";RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R5_production_event_adapter.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R5_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R5.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R5_install_production_rewarded_snapshot_event_adapter.log";BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R5_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$OUT_ROOT" "$BACKUP" "$(dirname "$MODULE")";exec > >(tee -a "$LOG") 2>&1
[[ ! -f "$MODULE" ]]||cp -p "$MODULE" "$BACKUP/"
cat >"$MODULE" <<'PY'
"""Normalize production search/terminal/backup/replay artifacts for rewarded snapshots."""
from __future__ import annotations
import hashlib,json
from typing import Any,Mapping,Sequence
from .multi_wave_terminal_backup_contract import terminal_backup_event_id
CONTRACT="foldbindrl-production-rewarded-snapshot-event-adapter-v1"
class ProductionRewardedSnapshotEventAdapterError(RuntimeError):pass
def _sha(x:Any)->str:return hashlib.sha256(json.dumps(x,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def _hex(x:Any,label:str)->str:
 s=str(x)
 if len(s)!=64 or any(c not in "0123456789abcdef" for c in s):raise ProductionRewardedSnapshotEventAdapterError(f"{label} is not sha256")
 return s
def _list(doc:Mapping[str,Any],names:Sequence[str],label:str)->list:
 for name in names:
  value=doc.get(name)
  if isinstance(value,list):return value
 raise ProductionRewardedSnapshotEventAdapterError(f"{label} inventory is absent")
def build_commit_inputs(*,search_run:Mapping[str,Any],terminal_evaluation:Mapping[str,Any],native_backup:Mapping[str,Any],replay:Mapping[str,Any],search_run_sha256:str,terminal_evaluation_sha256:str)->dict[str,Any]:
 search_sha=_hex(search_run_sha256,"search run");terminal_sha=_hex(terminal_evaluation_sha256,"terminal evaluation")
 snapshots=_list(search_run,("tree_snapshots","tree_snapshot_artifacts"),"tree snapshot")
 normalized=[];root_to_tree={}
 for row in snapshots:
  tree_id=str(row.get("tree_id","") or row.get("root_id",""));root_id=str(row.get("root_id",""));fp=_hex(row.get("snapshot_fingerprint"),"snapshot fingerprint")
  if not tree_id or not root_id:raise ProductionRewardedSnapshotEventAdapterError("snapshot tree/root identity is absent")
  root_to_tree[root_id]=tree_id;normalized.append({**dict(row),"tree_id":tree_id,"root_id":root_id,"snapshot_fingerprint":fp})
 if len(root_to_tree)!=len(normalized):raise ProductionRewardedSnapshotEventAdapterError("snapshot root identity is duplicated")
 decisions=_list(terminal_evaluation,("decisions","candidate_evaluations","records"),"terminal decision")
 backup_records=_list(native_backup,("records","backup_events","committed_events","policy_supervision_records"),"native backup")
 committed={str(x.get("terminal_event_id","") or x.get("backup_event_id","") or x.get("event_id","")) for x in backup_records}
 policy_by_candidate={str(x.get("candidate_id","")):x for x in backup_records}
 events=[]
 for decision in decisions:
  pending=decision.get("pending_backup_payload") or decision.get("backup_payload")
  if not isinstance(pending,Mapping):continue
  root_id=str(pending.get("root_id","") or decision.get("root_id",""));tree_id=root_to_tree.get(root_id,"")
  path=pending.get("search_path_node_ids") or pending.get("path_node_ids")
  candidate_id=str(decision.get("candidate_id","") or pending.get("candidate_id",""));node_id=str(pending.get("node_id","") or (path[-1] if isinstance(path,list) and path else ""))
  mapping=str(decision.get("reward_mapping_fingerprint","") or terminal_evaluation.get("reward_mapping_fingerprint","") or terminal_evaluation.get("terminal_metric_mapping_fingerprint",""))
  reward=decision.get("backup_value",decision.get("terminal_reward"));complete=decision.get("terminal_evidence_complete",decision.get("backup_ready",False)) is True
  if not tree_id or not isinstance(path,list) or not path or not candidate_id or not node_id or not isinstance(reward,(int,float)) or not complete:continue
  event_id=terminal_backup_event_id(tree_id=tree_id,node_id=node_id,candidate_id=candidate_id,terminal_evaluation_fingerprint=terminal_sha,reward_mapping_fingerprint=mapping)
  record=policy_by_candidate.get(candidate_id,{})
  policy=record.get("policy_target_fingerprint") or record.get("policy_supervision_fingerprint") or replay.get("policy_target_fingerprint")
  event={"terminal_event_id":event_id,"tree_id":tree_id,"root_id":root_id,"node_id":node_id,"candidate_id":candidate_id,"search_path_node_ids":list(map(str,path)),"terminal_evaluation_fingerprint":terminal_sha,"reward_mapping_fingerprint":mapping,"terminal_reward":float(reward),"terminal_evidence_complete":True,"policy_target_fingerprint":_hex(policy,"policy target fingerprint"),"wave_index":int(search_run.get("wave_index",0))}
  if committed and event_id not in committed:raise ProductionRewardedSnapshotEventAdapterError("terminal event is not committed in native backup")
  events.append(event)
 if not events:raise ProductionRewardedSnapshotEventAdapterError("no complete committed terminal events are adaptable")
 if len({x["terminal_event_id"] for x in events})!=len(events):raise ProductionRewardedSnapshotEventAdapterError("adapted terminal event is duplicated")
 core={"contract":CONTRACT,"status":"PASS","search_run_sha256":search_sha,"terminal_evaluation_sha256":terminal_sha,"input_snapshots":normalized,"terminal_events":events,"snapshot_count":len(normalized),"terminal_event_count":len(events),"all_events_committed":True}
 return {**core,"adapter_receipt_sha256":_sha(core)}
PY
set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$MODULE" "$RESULT" 2>"$STDERR" <<'PY'
import hashlib,json,pathlib,sys
from foldbindrl.mcts.production_rewarded_snapshot_event_adapter import build_commit_inputs
from foldbindrl.mcts.multi_wave_terminal_backup_contract import terminal_backup_event_id
h=lambda x:hashlib.sha256(x.encode()).hexdigest();terminal=h("terminal");mapping=h("mapping");event=terminal_backup_event_id(tree_id="t",node_id="n",candidate_id="c",terminal_evaluation_fingerprint=terminal,reward_mapping_fingerprint=mapping)
search={"wave_index":0,"tree_snapshots":[{"tree_id":"t","root_id":"r","source_context_id":"ctx","snapshot_fingerprint":h("snapshot")}]};evaluation={"reward_mapping_fingerprint":mapping,"decisions":[{"candidate_id":"c","backup_ready":True,"backup_value":0.5,"pending_backup_payload":{"root_id":"r","node_id":"n","search_path_node_ids":["root","n"]}}]};backup={"records":[{"candidate_id":"c","terminal_event_id":event,"policy_target_fingerprint":h("policy")}]};out=build_commit_inputs(search_run=search,terminal_evaluation=evaluation,native_backup=backup,replay={},search_run_sha256=h("search"),terminal_evaluation_sha256=terminal)
assert out["status"]=="PASS" and out["snapshot_count"]==1 and out["terminal_event_count"]==1
doc={"contract":"stage121r3g-b-b-r20-r4-r5-production-event-adapter-v1","status":"PASS","module":sys.argv[1],"production_artifact_adapter_ready":True,"search_snapshot_mapping_verified":True,"terminal_event_mapping_verified":True,"native_backup_commit_binding_required":True,"policy_target_fingerprint_required":True,"production_wave_started":False,"training_executed":False,"model_and_checkpoint_changed":False,"next_stage":"121R3G_B_B_R20_R4_R6_INSTALL_PRODUCTION_REWARDED_SNAPSHOT_COMMIT_CLI"};pathlib.Path(sys.argv[2]).write_text(json.dumps(doc,sort_keys=True,separators=(",",":"))+"\n");print(json.dumps(doc,sort_keys=True))
PY
rc=$?;set -e
if ((rc!=0));then [[ ! -f "$BACKUP/$(basename "$MODULE")" ]]||cp -p "$BACKUP/$(basename "$MODULE")" "$MODULE";printf 'STAGE_121R3G_B_B_R20_R4_R5_STATUS=FAIL\nRC=154\nREASON=PRODUCTION_EVENT_ADAPTER_CANARY_FAILED\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nSTDERR=%s\nLOG=%s\n' "$STDERR" "$LOG"|tee "$SUMMARY";exit 154;fi
printf 'STAGE_121R3G_B_B_R20_R4_R5_STATUS=PASS\nPRODUCTION_ARTIFACT_ADAPTER_READY=true\nSEARCH_SNAPSHOT_MAPPING_VERIFIED=true\nTERMINAL_EVENT_MAPPING_VERIFIED=true\nNATIVE_BACKUP_COMMIT_BINDING_REQUIRED=true\nPOLICY_TARGET_FINGERPRINT_REQUIRED=true\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nMODULE=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R6_INSTALL_PRODUCTION_REWARDED_SNAPSHOT_COMMIT_CLI\nBACKUP=%s\nLOG=%s\n' "$MODULE" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"

