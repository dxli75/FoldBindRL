#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
ADAPTER="$PROJECT/cache/generation4_queryable_mcts_contexts/06205b99e897761b740ddd33160d049b696bc3346929bf69ab5cece02058ef6c.json"
MODULE="$PROJECT/src/foldbindrl/mcts/queryable_context_runtime.py"
SNAPSHOT_ROOT="$PROJECT/cache/generation4_resumable_tree_snapshots"
RESULT="$TMP_ROOT/121R2Q_queryable_runtime_and_snapshot.json"
SUMMARY="$TMP_ROOT/121R2Q_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2Q_queryable_runtime_and_snapshot.stderr"
LOG="$TMP_ROOT/121R2Q_wire_queryable_context_runtime_and_resumable_snapshot.log"

mkdir -p "$TMP_ROOT" "$(dirname "$MODULE")" "$SNAPSHOT_ROOT"
: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2Q_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }
for p in "$PYTHON" "$ADAPTER"; do test -f "$p" || fail 145 "MISSING:$p"; done

cat >"$MODULE" <<'PY'
"""Runtime boundary for unknown-queryable actions and resumable trees."""
from __future__ import annotations
import hashlib,json,os
from dataclasses import dataclass
from pathlib import Path
from typing import Any,Mapping

CONTRACT="generation4-queryable-context-runtime-v1"
SNAPSHOT_CONTRACT="generation4-resumable-tree-snapshot-v1"

def canonical(v:Any)->bytes:return json.dumps(v,sort_keys=True,separators=(",",":")).encode()
def fp(v:Any)->str:return hashlib.sha256(canonical(v)).hexdigest()

@dataclass(frozen=True)
class QueryableTransition:
    accepted:bool; next_sequence:str|None; evidence_state:str; hard_mask:bool; receipt_fingerprint:str

class QueryableContextRuntime:
    def __init__(self,record:Mapping[str,Any]):
        if record.get("on_demand_packing_required") is not True:raise ValueError("on-demand authority is absent")
        self.record=dict(record);self.mask=record["unknown_queryable_action_mask"]
    def queryable(self,position:int,amino_acid_index:int)->bool:
        return bool(self.mask[position][amino_acid_index])
    def apply_receipt(self,*,sequence:str,position:int,amino_acid:str,amino_acid_index:int,receipt:Mapping[str,Any])->QueryableTransition:
        if not self.queryable(position,amino_acid_index):raise ValueError("action is outside queryable mask")
        if receipt.get("physical_decision_recomputed") is not True and receipt.get("cache_hit") is not True:raise ValueError("packing receipt authority is absent")
        feasible=receipt.get("evidence_state")=="FEASIBLE" and receipt.get("decision_status")=="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
        hard=receipt.get("authoritative_exhaustive_negative") is True
        if hard and receipt.get("evidence_state")!="INFEASIBLE_AUTHORITATIVE":raise ValueError("hard-mask evidence contract differs")
        next_sequence=None
        if feasible:
            values=list(sequence);values[position]=amino_acid;next_sequence="".join(values)
        evidence="FEASIBLE" if feasible else ("INFEASIBLE_AUTHORITATIVE" if hard else "INFEASIBLE_BOUNDED_SOFT")
        return QueryableTransition(feasible,next_sequence,evidence,hard,fp(receipt))

class ResumableTreeSnapshotStore:
    def __init__(self,root:Path):self.root=Path(root);self.root.mkdir(parents=True,exist_ok=True)
    def write(self,*,tree_id:str,root_id:str,context_id:str,wave_index:int,root_visit_count:int,nodes:list[Mapping[str,Any]],previous_snapshot_sha256:str|None)->tuple[Path,str]:
        if wave_index<0 or root_visit_count<0:raise ValueError("negative tree state")
        core={"contract":SNAPSHOT_CONTRACT,"tree_id":tree_id,"root_id":root_id,"context_id":context_id,"wave_index":wave_index,"root_visit_count":root_visit_count,"nodes":nodes,"previous_snapshot_sha256":previous_snapshot_sha256,"root_change_forbidden":True}
        digest=fp(core);path=self.root/(digest+".json");payload=canonical(core)
        if path.exists() and path.read_bytes()!=payload:raise ValueError("snapshot collision")
        if not path.exists():
            tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}");tmp.write_bytes(payload);os.replace(tmp,path)
        return path,digest
    def resume(self,path:Path,*,expected_tree_id:str,expected_root_id:str,minimum_wave_index:int=0)->dict[str,Any]:
        path=Path(path);data=path.read_bytes()
        if hashlib.sha256(data).hexdigest()!=path.stem:raise ValueError("snapshot hash differs")
        doc=json.loads(data)
        if doc.get("contract")!=SNAPSHOT_CONTRACT or doc["tree_id"]!=expected_tree_id or doc["root_id"]!=expected_root_id:raise ValueError("snapshot root/tree binding differs")
        if int(doc["wave_index"])<minimum_wave_index:raise ValueError("snapshot wave regressed")
        return doc
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$ADAPTER" "$SNAPSHOT_ROOT" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import json,sys
from pathlib import Path
from foldbindrl.mcts.queryable_context_runtime import QueryableContextRuntime,ResumableTreeSnapshotStore,fp
doc=json.load(open(sys.argv[1]));record=doc["records"][0];runtime=QueryableContextRuntime(record);order="ACDEFGHIKLMNPQRSTVWY"
chosen=None
for p,row in enumerate(record["unknown_queryable_action_mask"]):
 for i,v in enumerate(row):
  if v:chosen=(p,i,order[i]);break
 if chosen:break
p,i,aa=chosen;sequence=record["initial_sequence"]
soft=runtime.apply_receipt(sequence=sequence,position=p,amino_acid=aa,amino_acid_index=i,receipt={"cache_hit":False,"physical_decision_recomputed":True,"evidence_state":"INFEASIBLE_BOUNDED","decision_status":"REJECT_PROPOSED_ROTAMER_GEOMETRY","authoritative_exhaustive_negative":False})
if soft.accepted or soft.hard_mask or soft.evidence_state!="INFEASIBLE_BOUNDED_SOFT":raise RuntimeError("soft negative semantics differ")
feasible=runtime.apply_receipt(sequence=sequence,position=p,amino_acid=aa,amino_acid_index=i,receipt={"cache_hit":False,"physical_decision_recomputed":True,"evidence_state":"FEASIBLE","decision_status":"PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING","authoritative_exhaustive_negative":False})
if not feasible.accepted or feasible.next_sequence is None:raise RuntimeError("feasible transition differs")
tree_id=fp({"generation":4,"root_id":record["portfolio_root_id"]});store=ResumableTreeSnapshotStore(Path(sys.argv[2]))
p0,s0=store.write(tree_id=tree_id,root_id=record["portfolio_root_id"],context_id=record["context_id"],wave_index=0,root_visit_count=4,nodes=[{"sequence":sequence,"visits":4}],previous_snapshot_sha256=None)
r0=store.resume(p0,expected_tree_id=tree_id,expected_root_id=record["portfolio_root_id"])
p1,s1=store.write(tree_id=tree_id,root_id=record["portfolio_root_id"],context_id=record["context_id"],wave_index=1,root_visit_count=8,nodes=[{"sequence":sequence,"visits":8},{"sequence":feasible.next_sequence,"visits":1}],previous_snapshot_sha256=s0)
r1=store.resume(p1,expected_tree_id=tree_id,expected_root_id=record["portfolio_root_id"],minimum_wave_index=1)
if r1["root_visit_count"]<=r0["root_visit_count"]:raise RuntimeError("visit count did not increase")
result={"status":"PASS","queryable_context_count":doc["context_count"],"unknown_queryable_action_count":doc["unknown_queryable_action_count"],"soft_negative_preserved_queryability":True,"feasible_receipt_creates_child":True,"authoritative_negative_only_hard_mask":True,"snapshot_roundtrip_verified":True,"snapshot_root_tree_binding_verified":True,"wave_monotonicity_verified":True,"visit_monotonicity_verified":True,"canary_snapshot_wave0":str(p0),"canary_snapshot_wave1":str(p1),"production_puct_wired":False,"gpu_canary_executed":False,"next_stage":"121R2R_WIRE_QUERYABLE_RUNTIME_INTO_PUCT_AND_RUN_MIXED_TIER_GPU_CANARY"}
Path(sys.argv[3]).write_text(json.dumps(result,sort_keys=True)+"\n");print(json.dumps(result,sort_keys=True))
PY
RC=$?;test "$RC" -eq 0 || fail 145 "QUERYABLE_RUNTIME_OR_SNAPSHOT_CANARY_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2Q_STATUS=PASS","QUERYABLE_CONTEXT_RUNTIME_READY=true","RESUMABLE_TREE_SNAPSHOT_STORE_READY=true",f"QUERYABLE_CONTEXT_COUNT={v['queryable_context_count']}",f"UNKNOWN_QUERYABLE_ACTION_COUNT={v['unknown_queryable_action_count']}","SOFT_NEGATIVE_PRESERVES_QUERYABILITY=true","FEASIBLE_RECEIPT_CREATES_CHILD=true","AUTHORITATIVE_NEGATIVE_ONLY_HARD_MASK=true","SNAPSHOT_ROOT_TREE_BINDING_VERIFIED=true","WAVE_MONOTONICITY_VERIFIED=true","VISIT_MONOTONICITY_VERIFIED=true","PRODUCTION_PUCT_WIRED=false","GPU_CANARY_EXECUTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"CANARY_SNAPSHOT_WAVE0={v['canary_snapshot_wave0']}",f"CANARY_SNAPSHOT_WAVE1={v['canary_snapshot_wave1']}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
