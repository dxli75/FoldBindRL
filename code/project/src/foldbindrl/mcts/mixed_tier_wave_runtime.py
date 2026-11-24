"""Executable activation boundary for Generation-4 mixed-tier MCTS waves."""
from __future__ import annotations
import hashlib,json,os
from pathlib import Path
from typing import Any,Mapping

CONTRACT="generation4-mixed-tier-wave-activation-v1"
def canonical(v:Any)->bytes:return json.dumps(v,sort_keys=True,separators=(",",":")).encode()
def fingerprint(v:Any)->str:return hashlib.sha256(canonical(v)).hexdigest()

def build_activation(schedule:Mapping[str,Any],wave_index:int,previous:Mapping[str,Any]|None=None)->dict[str,Any]:
 if schedule.get("contract")!="generation4-mixed-tier-wave-schedule-v1" or schedule.get("one_root_one_tree") is not True:raise ValueError("mixed-tier schedule contract differs")
 rows=[dict(x) for x in schedule["schedule"] if int(x["wave_index"])==wave_index]
 if len(rows)!=int(schedule["active_tree_count_per_wave"]):raise ValueError("wave active-tree count differs")
 seen=set();activations=[]
 previous_by_root={} if previous is None else {str(x["root_id"]):x for x in previous["activations"]}
 for row in rows:
  root_id=str(row["root_id"]);context_id=str(row["context_id"]);tier=str(row["root_tier"])
  tree_id=fingerprint({"contract":"generation4-immutable-root-tree-binding-v1","root_id":root_id,"context_id":context_id})
  if tree_id in seen:raise ValueError("tree activation is duplicated")
  seen.add(tree_id);incumbent=previous_by_root.get(root_id);resume=tier=="TIER_A_VERIFIED_PRIMARY" and wave_index>0
  if resume and incumbent is None:raise ValueError("persistent Tier A tree is absent from previous wave")
  if not resume and incumbent is not None and tier=="TIER_B_UNVERIFIED_QUERYABLE":raise ValueError("rotating Tier B root was reused")
  activations.append({**row,"tree_id":tree_id,"activation_mode":"RESTORE_SNAPSHOT" if resume else "INITIALIZE_TREE","required_previous_snapshot_sha256":None if incumbent is None else incumbent.get("output_snapshot_sha256"),"output_snapshot_required":True,"root_change_forbidden":True})
 core={"contract":CONTRACT,"schedule_sha256":fingerprint(schedule),"wave_index":wave_index,"previous_activation_sha256":None if previous is None else str(previous["activation_sha256"]),"activation_count":len(activations),"activations":activations,"terminal_evaluation_executed":False,"native_backup_executed":False}
 return {**core,"activation_sha256":fingerprint(core)}

def write_activation(root:Path,document:Mapping[str,Any])->tuple[Path,str]:
 root=Path(root);root.mkdir(parents=True,exist_ok=True);payload=canonical(document);digest=hashlib.sha256(payload).hexdigest();path=root/(digest+".json")
 if path.exists() and path.read_bytes()!=payload:raise ValueError("activation collision")
 if not path.exists():
  tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}");tmp.write_bytes(payload);os.replace(tmp,path)
 return path,digest
