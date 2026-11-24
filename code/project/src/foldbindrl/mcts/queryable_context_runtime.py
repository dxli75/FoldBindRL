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
