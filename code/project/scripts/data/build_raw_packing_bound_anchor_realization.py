#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, os, statistics
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.anchor_realization import evaluate_root_anchor_realization
from foldbindrl.mcts.portfolio_anchor_realization import MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT
from foldbindrl.mcts.portfolio_complex_validity import MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT
from foldbindrl.mcts.portfolio_interface_chemistry import MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT

def load(path): return json.loads(Path(path).read_text(encoding="utf-8"))
def write(project, document):
    payload=canonical(document); digest=hashlib.sha256(payload).hexdigest(); root=project/"cache/mcts_portfolio_anchor_realization"; root.mkdir(parents=True,exist_ok=True); path=root/(digest+".json")
    if path.exists() and path.read_bytes()!=payload: raise RuntimeError("content-addressed anchor collision")
    if not path.exists():
        tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}"); tmp.write_bytes(payload); os.replace(tmp,path)
    return path,digest,sha256_file(path)==digest

def main():
    p=argparse.ArgumentParser(); p.add_argument("--project-root",type=Path,required=True); p.add_argument("--chemistry-artifact",type=Path,required=True); p.add_argument("--validity-gate-artifact",type=Path,required=True); p.add_argument("--expected-candidate-count",type=int,required=True); p.add_argument("--write",action="store_true"); a=p.parse_args(); project=a.project_root.resolve()
    chemistry_path,chemistry=load_content_addressed(a.chemistry_artifact,MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT); gate_path,gate=load_content_addressed(a.validity_gate_artifact,MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT)
    if chemistry.get("source_validity_gate_sha256")!=gate_path.stem or chemistry.get("target_id")!=gate.get("target_id"): raise RuntimeError("chemistry/validity provenance differs")
    rows=chemistry.get("results",[])
    if len(rows)!=a.expected_candidate_count: raise RuntimeError("anchor candidate count differs")
    passing={str(x["candidate_id"]) for x in gate["decisions"] if x["validity_status"]=="PASS"}
    if passing!={str(x["candidate_id"]) for x in rows}: raise RuntimeError("anchor candidate coverage differs")
    raw_root=project/"cache/on_demand_raw_packing_evidence"; results=[]; used=set(); projected=set()
    for row in sorted(rows,key=lambda x:str(x["candidate_id"])):
        cid=str(row["context_id"]); sequence=str(row["sequence"]); alternatives=[]; nodes={}
        fingerprints=sorted({str(x) for x in row["terminal_compatible_packing_fingerprints"]})
        if not fingerprints: raise RuntimeError("candidate packing fingerprint inventory is empty")
        for fingerprint in fingerprints:
            path=raw_root/(fingerprint+".json")
            if not path.is_file(): raise RuntimeError("raw packing evidence is absent")
            wrapper=load(path); raw=wrapper.get("raw_evidence",{})
            if wrapper.get("packing_fingerprint")!=fingerprint or raw.get("packing_fingerprint")!=fingerprint or str(raw.get("context_id"))!=cid: raise RuntimeError("raw packing evidence identity differs")
            assignments=raw.get("assignments"); raw_nodes=raw.get("nodes")
            if not assignments or not raw_nodes: raise RuntimeError("raw packing assignments or nodes are absent")
            raw_sequence=str(raw.get("sequence","")); assigned_positions=set()
            for assignment in assignments:
                label=str(assignment.get("residue_label","")); amino=str(assignment.get("amino_acid",""))
                if not label.isdigit() or int(label)<1 or int(label)>len(sequence) or int(label)>len(raw_sequence): raise RuntimeError("raw packing assignment position differs")
                position=int(label); assigned_positions.add(position)
                if sequence[position-1]!=amino or raw_sequence[position-1]!=amino: raise RuntimeError("raw packing assignment is incompatible with candidate sequence")
            if raw_sequence!=sequence:
                changed={i+1 for i,(left,right) in enumerate(zip(raw_sequence,sequence)) if left!=right}
                changed.update(range(min(len(raw_sequence),len(sequence))+1,max(len(raw_sequence),len(sequence))+1))
                if changed & assigned_positions: raise RuntimeError("sequence projection changes a packed residue")
                projected.add(fingerprint)
            for node in raw_nodes:
                nid=str(node["node_id"])
                if nid in nodes and canonical(nodes[nid])!=canonical(node): raise RuntimeError("raw rotamer node identity conflicts")
                nodes[nid]=node
            alternatives.append({"packing_fingerprint":fingerprint,"packing_score":float(raw["packing_score"]),"packed_position_count":int(raw["packed_position_count"]),"assignments":assignments})
            used.add(fingerprint)
        root={"root_id":str(row["root_id"]),"context_id":cid,"source_context_id":cid,"sequence":sequence,"compatible_packing_fingerprints":fingerprints}
        verified={"context_id":cid,"source_context_id":cid,"packing_alternatives":alternatives}
        packing={"context_id":cid,"nodes":[nodes[k] for k in sorted(nodes)]}
        realization=evaluate_root_anchor_realization(root=root,verified_context=verified,packing_context=packing,observed_interactions=row["chemistry"]["interaction_inventory"])
        results.append({"candidate_id":row["candidate_id"],"root_id":row["root_id"],"task_id":row["task_id"],"context_id":cid,"scaffold_static_id":row["scaffold_static_id"],"scaffold_id":row["scaffold_id"],"pose_id":row["pose_id"],"sequence":sequence,"mutation_history":row["mutation_history"],"search_path_node_ids":row["search_path_node_ids"],"path_fingerprint":row["path_fingerprint"],"runtime_request_key":row["runtime_request_key"],"structure_sha256":row["structure_sha256"],"validity_decision_fingerprint":row["validity_decision_fingerprint"],"chemistry_fingerprint":row["chemistry"]["chemistry_fingerprint"],"terminal_compatible_packing_fingerprints":fingerprints,"terminal_packing_evidence_mode":"PERSISTED_RAW_ON_DEMAND_AUTHORITY_WITH_SEARCH_DECLARED_SEQUENCE_COMPATIBLE_PROJECTION","sequence_projected_packing_fingerprints":sorted(set(fingerprints)&projected),"physical_packing_labels_fabricated":False,"terminal_packing_replay_fingerprint":None,"anchor_realization":realization,"anchor_realization_fraction":realization["anchor_realization_fraction"],"weighted_anchor_realization":realization["weighted_anchor_realization"],"anchor_position_realization_fraction":realization["anchor_position_realization_fraction"],"native_terminal_backup_status":"PENDING_TERMINAL_METRIC_MAPPING","native_terminal_tree_backup_count":0,"rl_replay_record_count":0})
    values=[float(x["weighted_anchor_realization"]) for x in results]
    value_min=min(values) if values else None
    value_median=statistics.median(values) if values else None
    value_max=max(values) if values else None
    anchor_status="COMPLETE" if results else "COMPLETE_EMPTY_VALIDITY_PASS_SET"
    doc={"contract":MCTS_PORTFOLIO_ANCHOR_REALIZATION_CONTRACT,"target_id":chemistry["target_id"],"source_chemistry_artifact_sha256":chemistry_path.stem,"source_validity_gate_sha256":gate_path.stem,"source_portfolio_sha256":chemistry["source_portfolio_sha256"],"candidate_count":len(results),"root_realization_count":len(results),"results":results,"weighted_anchor_realization_minimum":value_min,"weighted_anchor_realization_median":value_median,"weighted_anchor_realization_maximum":value_max,"zero_anchor_realization_candidate_count":sum(x==0.0 for x in values),"full_anchor_realization_candidate_count":sum(x==1.0 for x in values),"dynamic_sequence_packing_compatibility_status":"VERIFIED_FROM_PERSISTED_RAW_EVIDENCE_AND_SEARCH_DECLARED_COMPATIBILITY","terminal_packing_evidence_mode":"PERSISTED_RAW_ON_DEMAND_AUTHORITY_WITH_SEARCH_DECLARED_SEQUENCE_COMPATIBLE_PROJECTION","raw_packing_fingerprint_count":len(used),"sequence_projected_packing_fingerprint_count":len(projected),"physical_packing_labels_fabricated":False,"anchor_realization_status":anchor_status,"terminal_reward_status":"PENDING_METRIC_MAPPING","native_terminal_tree_backup_count":0,"rl_replay_record_count":0,"production_mcts_eligible":False,"production_rl_training_eligible":False}
    path=digest=roundtrip=None
    if a.write: path,digest,roundtrip=write(project,doc)
    print(json.dumps({"status":"PASS","candidate_count":len(results),"raw_packing_fingerprint_count":len(used),"sequence_projected_packing_fingerprint_count":len(projected),"physical_packing_labels_fabricated":False,"weighted_anchor_realization_minimum":value_min,"weighted_anchor_realization_median":value_median,"weighted_anchor_realization_maximum":value_max,"anchor_realization_status":anchor_status,"zero_anchor_realization_candidate_count":doc["zero_anchor_realization_candidate_count"],"artifact_sha256":digest,"cache_path":str(path) if path else None,"roundtrip_verified":roundtrip},sort_keys=True))
if __name__=="__main__": main()
