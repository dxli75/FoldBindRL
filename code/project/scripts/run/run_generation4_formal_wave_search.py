#!/usr/bin/env python3
from __future__ import annotations

import argparse, hashlib, json, os
from pathlib import Path

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder, PackingPUCTTree
from foldbindrl.mcts.generation4_cross_wave_tree_restore import restore_tree_for_next_wave
from foldbindrl.mcts.per_tier_resumable_search_wave import execute_per_tier_resumable_search_wave
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample, collate_packing_policy_value_inputs
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path): return json.loads(Path(path).read_text(encoding="utf-8"))
def digest(value): return hashlib.sha256(canonical(value)).hexdigest()


def ca_positions(structure, chain):
    return tuple(Vector3(*(float(x) for x in residue["CA"].coord))
                 for residue in structure.first_model[chain].get_residues() if "CA" in residue)


def main():
    p=argparse.ArgumentParser()
    for name in ("project","authority","ledger","config","checkpoint","native_feature","output"):
        p.add_argument("--"+name, required=True)
    p.add_argument("--wave-index", type=int, default=0)
    p.add_argument("--physical-gpu-id", type=int, default=3)
    a=p.parse_args(); project=Path(a.project).resolve()
    visible=[x.strip() for x in os.environ.get("CUDA_VISIBLE_DEVICES","").split(",") if x.strip()]
    if visible != [str(a.physical_gpu_id)]: raise RuntimeError("exactly the requested physical GPU must be visible")
    authority=load(a.authority); ledger_doc=load(a.ledger); config=load(a.config)
    if authority.get("contract")!="generation4-production-mixed-tier-wave-authority-v1": raise RuntimeError("R21 authority differs")
    if ledger_doc.get("next_wave_index") != a.wave_index: raise RuntimeError("coverage ledger next wave differs")
    wave=authority["waves"][a.wave_index]

    portfolio_path=project/"cache/generation4_mcts_root_portfolios"/(authority["portfolio_sha256"]+".json")
    query_path=project/"cache/generation4_queryable_mcts_contexts"/(authority["queryable_context_sha256"]+".json")
    verified_path=project/"cache/rotamer_verified_contexts"/(authority["verified_context_sha256"]+".json")
    mask_path=project/"cache/geometry_bound_design_position_masks"/(authority["geometry_design_mask_sha256"]+".json")
    source_path=project/str(config["artifacts"]["context"]); field_path=project/str(config["artifacts"]["field"])
    scaffold_root=project/str(config["artifacts"]["scaffold_root"]); od=config["on_demand_packing"]
    required=[portfolio_path,query_path,verified_path,mask_path,source_path,field_path,scaffold_root,
              Path(od["rotamer_index_artifact"]),Path(od["geometry_audit"]),Path(od["receptor"]),Path(a.checkpoint),Path(a.native_feature)]
    missing=[str(x) for x in required if not x.exists()]
    if missing: raise RuntimeError("formal production Wave runtime artifact absent: "+",".join(missing))
    if sha256_file(Path(a.checkpoint)) != Path(a.checkpoint).stem: raise RuntimeError("checkpoint content address differs")

    portfolio=load(portfolio_path); query=load(query_path); verified=load(verified_path); masks=load(mask_path)
    source=load(source_path); native=load(a.native_feature)
    root_by={str(x["root_id"]):x for x in portfolio["roots"]}
    query_by={str(x["portfolio_root_id"]):x for x in query["records"]}
    context_by={str(x["context_id"]):x for x in source["contexts"]}
    static_by={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}
    verified_by_source={str(x.get("source_context_id",x["context_id"])):x for x in verified["contexts"]}
    mask_by={str(x["context_id"]):x for x in masks["records"]}
    native_by_source={str(x["source_context_id"]):x for x in native["records"]}

    field=FieldCache(field_path.parent).load(field_path.stem)
    anchors=[{"interaction_kind":x.interaction_kind.value,"partner_amino_acids":list(x.partner_amino_acids),
              "position":list(x.position.as_tuple()),"direction":list(x.direction.as_tuple()) if x.direction else None,
              "weight":x.weight,"distance_tolerance":x.distance_tolerance,
              "angular_tolerance_degrees":x.angular_tolerance_degrees} for x in field.anchors]
    resolver=StaticGeometryResolver(project_root=project,context_artifact=source_path,
        verified_context_artifact=verified_path,field_artifact=field_path,scaffold_root=scaffold_root,
        receptor_path=Path(od["receptor"]))
    packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=source_path,
        verified_context_artifact=verified_path,index_artifact=Path(od["rotamer_index_artifact"]),
        geometry_audit_artifact=Path(od["geometry_audit"]),config=OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=int(od["candidate_limit"]),
            cumulative_probability=float(od["cumulative_probability"])))
    model=load_production_policy_value_provider(Path(a.checkpoint),device="cuda:0")
    loader=StructureLoader(); base_encoder=PolicyValueInputEncoder(); structure_cache={}
    trees=[]; initial_samples={}
    for scheduled in wave["tasks"]:
        root=root_by[str(scheduled["root_id"])]; cid=str(scheduled["source_context_id"]); ctx=context_by[cid]
        static=static_by[str(ctx["scaffold_static_id"])]; sid=str(static["scaffold_id"]); seq=str(root["initial_sequence"])
        if sid not in structure_cache:
            path=(scaffold_root/str(static["relative_path"])).resolve()
            if sha256_file(path)!=str(static["structure_sha256"]): raise RuntimeError("scaffold identity differs")
            structure_cache[sid]=ca_positions(loader.load(path),str(static["chain_id"]))
        rigid=ctx["rigid_body_transform"]
        transform=RigidTransform(Matrix3(tuple(tuple(float(v) for v in row) for row in rigid["rotation"])),
                                 Vector3(*(float(v) for v in rigid["translation"])))
        coords=[list(transform.apply_position(v).as_tuple()) for v in structure_cache[sid]]
        base=base_encoder.encode(sequence=seq,parent_sequence=seq,residue_roles=static["residue_roles"],
            legal_action_mask=static["legal_action_mask"],interaction_opportunity=ctx["interaction_opportunity"],
            binder_coordinates=coords,target_anchors=anchors,rotation=rigid["rotation"],translation=rigid["translation"],
            interface_separation=float(ctx["interface_separation"]),minimum_distance=float(ctx["minimum_distance"]),
            contacting_scaffold_atom_count=int(ctx["contacting_scaffold_atom_count"]),
            normalized_coarse_score=float(ctx["normalized_coarse_score"]),remaining_budget=4,initial_budget=4,mutation_history=[])
        if scheduled["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE":
            record=query_by[str(root["root_id"])]
            proposal=np.asarray(record["unknown_queryable_action_mask"],dtype=np.bool_) & base.legal_action_mask
            pack_mask=np.zeros_like(proposal); pack_features=np.zeros((*proposal.shape,4),dtype=np.float32)
            state_features=np.zeros((7,),dtype=np.float32)
            feature_fp=digest({"contract":"unknown-queryable-packing-feature-v1","context_id":cid,"sequence":seq})
            view_fp=str(record["unknown_queryable_action_mask_fingerprint"]); vctx={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]}
        else:
            vctx=verified_by_source[cid]; feature=native_by_source[cid]
            pack_mask=np.asarray(feature["packing_action_mask"],dtype=np.bool_)
            pack_features=np.asarray(feature["packing_action_features"],dtype=np.float32)
            state_features=np.asarray(feature["packing_state_features"],dtype=np.float32)
            proposal=np.zeros_like(pack_mask)
            for ev in vctx.get("action_evidence_states",[]):
                if not bool(ev.get("hard_mask",False)): proposal[int(ev["position"]),"ACDEFGHIKLMNPQRSTVWY".index(str(ev["amino_acid"]))]=True
            proposal &= base.legal_action_mask
            feature_fp=str(feature["dynamic_feature_fingerprint"]); view_fp=str(feature.get("policy_action_view_fingerprint",feature_fp))
        if not proposal.any(): raise RuntimeError("root has no legal proposal action: "+str(root["root_id"]))
        sample=PackingAwarePolicyValueSample(base=PolicyValueSample(str(root["root_id"]),cid,sid,str(ctx["pose_id"]),base),
            packing_action_mask=pack_mask,packing_action_features=pack_features,packing_state_features=state_features,
            packing_feature_fingerprint=feature_fp,proposal_action_mask=proposal,packing_features_current=False,
            policy_action_view_fingerprint=view_fp)
        state={"context_id":cid,"source_context_id":cid,"sequence":seq,"mutation_history":[],"remaining_budget":4,
               "viable_packing_fingerprints":[],"rotamer_assignments":[]}
        task={**dict(scheduled),"task_id":digest({"tree_id":scheduled["tree_id"],"wave_index":a.wave_index}),
              "context_id":cid,"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0}
        root_record={**dict(root),"parent_sequence":seq,"initial_mcts_state":state,"source_context_id":cid}
        static_geometry=resolver.resolve(cid)
        tree=PackingPUCTTree(task=task,root_record=root_record,verified_context=vctx,maximum_branching=16,c_puct=2.5,
            packing_provider=packing,static_geometry=static_geometry,maximum_on_demand_proposals=64,
            geometry_designable_positions=tuple(int(x) for x in mask_by[cid]["designable_interface_positions"]),
            geometry_design_mask_sha256=mask_path.stem)
        if bool(scheduled.get("previous_rewarded_snapshot_required")):
            artifact_sha=str(ledger_doc["rewarded_snapshot_by_tree_id"][str(scheduled["tree_id"])])
            snapshot_path=project/"cache/generation4_resumable_puct_tree_snapshots"/(artifact_sha+".json")
            document=load(snapshot_path)
            tree=restore_tree_for_next_wave(document,next_task=task,root_record=root_record,
                verified_context=vctx,checkpoint_sha256=Path(a.checkpoint).stem,
                packing_provider=packing,static_geometry=static_geometry)
        trees.append(tree); initial_samples[str(root["root_id"])]=sample
    dynamic=DynamicPackingSampleEncoder(on_demand_mode=True)
    def encode_leaf(tree,node):
        return dynamic.encode(initial_sample=initial_samples[str(tree.task["root_id"])],
            parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=node,initial_budget=4)
    def infer_batch(samples):
        output=model.predict(collate_packing_policy_value_inputs(samples))
        policies=output["policy_probability"].detach().cpu().numpy(); values=output["value"].detach().cpu().tolist()
        return [(np.asarray(policy[:int(sample.base.encoded.binder_valid_mask.shape[0])],dtype=np.float64),float(value))
                for sample,policy,value in zip(samples,policies,values,strict=True)]
    run_id=f"generation4-formal-wave{a.wave_index}-{wave['wave_fingerprint'][:12]}"
    result=execute_per_tier_resumable_search_wave(trees=trees,encode_leaf=encode_leaf,infer_batch=infer_batch,
        ledger=TerminalCandidateLedger.create(run_id=run_id),target_id=str(authority["target_id"]),cycle_id="generation4-production",
        run_id=run_id,wave_index=a.wave_index,search_workplan_sha256=str(wave["wave_fingerprint"]),
        checkpoint_sha256=Path(a.checkpoint).stem,inference_batch_size=32,maximum_candidates_per_root=None,
        tier_a_simulations_per_root=int(authority["tier_a_simulation_budget"]),
        tier_b_simulations_per_root=int(authority["tier_b_simulation_budget"]))
    result={**result,"authority_fingerprint":authority["authority_fingerprint"],"coverage_ledger_fingerprint":ledger_doc["ledger_fingerprint"],
            "formal_production_wave":True,"complete_terminal_inventory_required":True,"next_stage":"FULL_WAVE_TERMINAL_TRANSACTION"}
    payload=canonical(result); artifact_sha=hashlib.sha256(payload).hexdigest(); cache=project/"cache/generation4_formal_wave_search_runs"/(artifact_sha+".json")
    cache.parent.mkdir(parents=True,exist_ok=True); cache.write_bytes(payload)
    Path(a.output).write_text(json.dumps({**result,"artifact_sha256":artifact_sha,"cache_path":str(cache)},sort_keys=True)+"\n",encoding="utf-8")
    packing.close()

if __name__=="__main__": main()
