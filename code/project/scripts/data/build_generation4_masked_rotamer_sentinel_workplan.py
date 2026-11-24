#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, os
from pathlib import Path

CONTRACT="rotamer-screen-sentinel-workplan-v1"

def canonical(value):
    return json.dumps(value,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()

def identity(value):
    return hashlib.sha256(canonical(value)).hexdigest()

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--project-root",required=True,type=Path)
    p.add_argument("--context-artifact",required=True,type=Path)
    p.add_argument("--geometry-design-mask-artifact",required=True,type=Path)
    p.add_argument("--context-limit",default=512,type=int)
    p.add_argument("--position-limit-per-context",default=4,type=int)
    p.add_argument("--amino-acid-limit-per-position",default=6,type=int)
    p.add_argument("--candidate-limit-per-amino-acid",default=4,type=int)
    p.add_argument("--cumulative-probability",default=.90,type=float)
    p.add_argument("--shard-count",default=32,type=int)
    p.add_argument("--write",action="store_true")
    a=p.parse_args()
    contexts=json.loads(a.context_artifact.read_text(encoding="utf-8"))
    masks=json.loads(a.geometry_design_mask_artifact.read_text(encoding="utf-8"))
    if contexts.get("contract")!="generalized-multi-scaffold-pose-context-collection-v1": raise RuntimeError("context contract differs")
    if masks.get("contract")!="geometry-bound-design-position-mask-collection-v1" or masks.get("terminal_information_used") is not False: raise RuntimeError("mask contract differs")
    mask_by_id={str(x["context_id"]):x for x in masks["records"]}
    static_by_id={str(x["scaffold_static_id"]):x for x in contexts["scaffolds"]}
    selected=sorted(contexts["contexts"],key=lambda x:int(x["global_refine_rank"]))[:a.context_limit]
    tasks=[]
    context_sha=a.context_artifact.stem
    mask_sha=a.geometry_design_mask_artifact.stem
    for context in selected:
        cid=str(context["context_id"])
        if cid not in mask_by_id: raise RuntimeError("mask context absent:"+cid)
        static=static_by_id[str(context["scaffold_static_id"])]
        order=str(static["amino_acid_order"]); legal=static["legal_action_mask"]
        opportunities=context["interaction_opportunity"]; labels=context["residue_labels"]
        allowed={int(x) for x in mask_by_id[cid]["designable_interface_positions"]}
        positions=[]
        for position in sorted(allowed):
            if position<=0 or position>=int(static["length"])-1: continue
            row=opportunities[position]
            amino=[{"amino_acid":order[i],"opportunity":float(v)} for i,v in enumerate(row) if bool(legal[position][i]) and float(v)>0]
            amino.sort(key=lambda x:(-x["opportunity"],x["amino_acid"]))
            if amino: positions.append((amino[0]["opportunity"],position,amino))
        positions.sort(key=lambda x:(-x[0],x[1]))
        for maximum,position,amino in positions[:a.position_limit_per_context]:
            chosen=amino[:a.amino_acid_limit_per_position]
            body={"contract":"rotamer-screen-sentinel-task-v1","context_artifact_sha256":context_sha,"geometry_design_mask_sha256":mask_sha,"context_id":cid,"residue_index_zero_based":position,"amino_acids":chosen,"candidate_limit_per_amino_acid":a.candidate_limit_per_amino_acid,"cumulative_probability":a.cumulative_probability}
            tasks.append({"task_id":identity(body),"global_refine_rank":int(context["global_refine_rank"]),"context_id":cid,"scaffold_static_id":str(context["scaffold_static_id"]),"scaffold_id":context["scaffold_id"],"pose_id":context["pose_id"],"residue_index_zero_based":position,"residue_label":str(labels[position]),"maximum_opportunity":maximum,"amino_acids":chosen,"candidate_limit_per_amino_acid":a.candidate_limit_per_amino_acid,"cumulative_probability":a.cumulative_probability,"maximum_candidate_screen_count":len(chosen)*a.candidate_limit_per_amino_acid})
    if not tasks: raise RuntimeError("no geometry-bound sentinel tasks")
    loads=[0]*a.shard_count; assignment={}
    for task in sorted(tasks,key=lambda x:(-x["maximum_candidate_screen_count"],x["task_id"])):
        shard=min(range(a.shard_count),key=lambda i:(loads[i],i)); assignment[task["task_id"]]=shard; loads[shard]+=task["maximum_candidate_screen_count"]
    for task in tasks: task["shard_id"]=assignment[task["task_id"]]
    tasks.sort(key=lambda x:(x["global_refine_rank"],x["residue_index_zero_based"],x["task_id"]))
    config={"context_limit":a.context_limit,"position_limit_per_context":a.position_limit_per_context,"amino_acid_limit_per_position":a.amino_acid_limit_per_position,"candidate_limit_per_amino_acid":a.candidate_limit_per_amino_acid,"cumulative_probability":a.cumulative_probability,"shard_count":a.shard_count}
    core={"contract":CONTRACT,"target_id":contexts["target_id"],"context_artifact_sha256":context_sha,"geometry_design_mask_sha256":mask_sha,"generation":4,"data_namespace":"generation4_fresh","source_context_count":int(contexts["context_count"]),"config":config,"screen_phase":"GENERATION4_GEOMETRY_BOUND_SENTINEL_COARSE_GEOMETRY","task_count":len(tasks),"scheduled_context_count":len({x["context_id"] for x in tasks}),"scheduled_scaffold_count":len({x["scaffold_id"] for x in tasks}),"maximum_candidate_screen_count":sum(x["maximum_candidate_screen_count"] for x in tasks),"shard_candidate_screen_loads":loads,"tasks":tasks,"execution_status":"PENDING","threshold_policy":"STAGE_10I_THRESHOLDS_UNCHANGED","directional_interaction_geometry_status":"PENDING_AFTER_SENTINEL_SELECTION","simultaneous_sidechain_packing_status":"PENDING_AFTER_SENTINEL_SELECTION","production_rotamer_feasibility_ready":False,"production_mcts_eligible":False,"production_rl_training_eligible":False}
    doc={**core,"workplan_fingerprint":identity(core)}
    payload=canonical(doc); digest=hashlib.sha256(payload).hexdigest(); path=a.project_root/"cache/rotamer_screen_workplans"/(digest+".json")
    if a.write:
        path.parent.mkdir(parents=True,exist_ok=True); tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}"); tmp.write_bytes(payload); os.replace(tmp,path)
    print(json.dumps({"status":"PASS","artifact_sha256":digest,"cache_path":str(path),"task_count":len(tasks),"scheduled_context_count":doc["scheduled_context_count"],"maximum_candidate_screen_count":doc["maximum_candidate_screen_count"],"geometry_design_mask_sha256":mask_sha},sort_keys=True))
if __name__=="__main__": main()
