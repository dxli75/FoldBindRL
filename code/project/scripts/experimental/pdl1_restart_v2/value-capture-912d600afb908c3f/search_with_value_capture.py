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
from foldbindrl.mcts.persistent_on_demand_packing_cache import PersistentOnDemandPackingProvider
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder, PackingPUCTTree
from foldbindrl.mcts.generation4_cross_wave_tree_restore import restore_tree_for_next_wave
from foldbindrl.mcts.tier_neutral_resumable_search_wave import execute_tier_neutral_resumable_search_wave
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample, collate_packing_policy_value_inputs
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path): return json.loads(Path(path).read_text(encoding="utf-8"))
def digest(value): return hashlib.sha256(canonical(value)).hexdigest()


def resolve_scheduled_root(scheduled, root_by):
    """Resolve runtime metadata without confusing a dynamic root with a static portfolio root."""
    inherited=scheduled.get("activation_mode")=="INITIALIZE_TREE_FROM_LINEAGE_SEED"
    restored=scheduled.get("activation_mode")=="RESTORE_TREE_FROM_PREVIOUS_CYCLE_WAVE"
    lineage=scheduled.get("replacement_lineage") or {}
    dynamic=lineage.get("seed_origin")=="DYNAMIC_REWARDED_DESCENDANT_SAME_TREE"
    if inherited:
        source_root_id=str(scheduled["source_lineage"]["old_root_id"])
    elif restored:
        source_root_id=str(scheduled.get("source_root_id") or scheduled.get("source_lineage",{}).get("old_root_id") or "")
        if not source_root_id:
            raise RuntimeError("restored tree source identity unresolved: "+str(scheduled.get("tree_id")))
    else:
        source_root_id=str(scheduled["source_root_id"])
    template_root_id=source_root_id
    if dynamic:
        required=("ancestral_source_root_id","dynamic_seed_source_tree_id","dynamic_seed_source_node_id",
                  "dynamic_seed_source_snapshot_sha256","dynamic_seed_sequence_sha256")
        missing=[x for x in required if not lineage.get(x)]
        if missing: raise RuntimeError("dynamic replacement lineage fields missing: "+str(missing))
        template_root_id=str(lineage["ancestral_source_root_id"])
        sequence=str(scheduled.get("initial_sequence") or "")
        if hashlib.sha256(sequence.encode("utf-8")).hexdigest()!=str(lineage["dynamic_seed_sequence_sha256"]):
            raise RuntimeError("dynamic replacement sequence identity mismatch")
    if template_root_id not in root_by:
        raise RuntimeError("root metadata template unresolved: "+template_root_id)
    root=dict(root_by[template_root_id])
    root["root_id"]=str(scheduled["root_id"])
    root["initial_sequence"]=str(scheduled.get("initial_sequence",root["initial_sequence"]))
    return source_root_id,template_root_id,root,dynamic


def adaptive_interface_mutation_budget(designable_positions):
    """Maximum distinct mutated sites, derived only from receptor-interface design sites."""
    positions=tuple(sorted({int(x) for x in designable_positions}))
    count=len(positions)
    if count < 1: raise RuntimeError("root has no receptor-interface designable position")
    return min(count, 6, max(1, max(2, (count + 1)//2)))


def ca_positions(structure, chain):
    return tuple(Vector3(*(float(x) for x in residue["CA"].coord))
                 for residue in structure.first_model[chain].get_residues() if "CA" in residue)


def main():
    p=argparse.ArgumentParser()
    for name in ("project","authority","ledger","config","checkpoint","native_feature","output"):
        p.add_argument("--"+name, required=True)
    p.add_argument("--terminal-ledger")
    p.add_argument("--wave-index", type=int, default=0)
    p.add_argument("--physical-gpu-id", type=int, default=3)
    p.add_argument("--precompute-only", action="store_true")
    a=p.parse_args(); project=Path(a.project).resolve()
    visible=[x.strip() for x in os.environ.get("CUDA_VISIBLE_DEVICES","").split(",") if x.strip()]
    if visible != [str(a.physical_gpu_id)]: raise RuntimeError("exactly the requested physical GPU must be visible")
    cycle_authority=load(Path(a.authority)); config=load(Path(a.config)); ledger_doc=load(Path(a.ledger))
    # Pre-compute fail-closed guard: validate before tree/model/provider/MCTS work.
    ledger_path=Path(a.ledger)
    ledger_content_sha256=hashlib.sha256(ledger_path.read_bytes()).hexdigest()
    if ledger_content_sha256 != ledger_path.stem:
        raise RuntimeError("PRECOMPUTE_GUARD: cycle search ledger file content identity mismatch")
    required_ledger_fields={"contract","status","cycle_id","checkpoint_sha256","completed_cycle_wave_index","next_cycle_wave_index","restored_tree_ids","fresh_tree_ids","rewarded_snapshot_by_tree_id"}
    missing_ledger_fields=sorted(required_ledger_fields-set(ledger_doc))
    if missing_ledger_fields:
        raise RuntimeError("PRECOMPUTE_GUARD: cycle search ledger fields missing: "+str(missing_ledger_fields))
    if str(ledger_doc["status"])!="PASS" or str(ledger_doc["cycle_id"])!=str(cycle_authority["cycle_id"]):
        raise RuntimeError("PRECOMPUTE_GUARD: cycle search ledger status/cycle mismatch")
    if str(ledger_doc["checkpoint_sha256"])!=Path(a.checkpoint).stem:
        raise RuntimeError("PRECOMPUTE_GUARD: cycle search ledger checkpoint mismatch")
    if int(ledger_doc["next_cycle_wave_index"])!=int(a.wave_index) or int(ledger_doc["completed_cycle_wave_index"])+1!=int(a.wave_index):
        raise RuntimeError("PRECOMPUTE_GUARD: cycle search ledger wave transition mismatch")
    embedded_ledger_fingerprint=str(ledger_doc.get("ledger_fingerprint") or "")
    if embedded_ledger_fingerprint and (len(embedded_ledger_fingerprint)!=64 or any(c not in "0123456789abcdef" for c in embedded_ledger_fingerprint)):
        raise RuntimeError("PRECOMPUTE_GUARD: malformed legacy semantic ledger fingerprint")
    ledger_identity=ledger_path.stem
    if cycle_authority.get("contract") not in {"generation4-new-checkpoint-cycle-wave0-authority-v1","generation4-checkpoint-scoped-cycle-wave-authority-v1","generation4-checkpoint-scoped-cycle-wave-authority-v2","generation4-v3-counterfactual-branch-search-authority-v1"}: raise RuntimeError("cycle authority differs")
    if int(cycle_authority.get("cycle_wave_index",0)) != a.wave_index or int(ledger_doc.get("next_cycle_wave_index",-1)) != a.wave_index: raise RuntimeError("Cycle wave ledger differs")
    authority=load(cycle_authority["source_production_authority"])
    wave={"tasks":cycle_authority["tasks"],"wave_fingerprint":Path(a.authority).stem}
    if a.precompute_only:
        print(json.dumps({"contract":"generation4-cycle-search-precompute-canary-v1","status":"PASS","cycle_id":cycle_authority["cycle_id"],"cycle_wave_index":a.wave_index,"authority_sha256":Path(a.authority).stem,"search_ledger_sha256":ledger_identity},sort_keys=True))
        return

    portfolio_path=Path('/public/ldx/x_proj/FoldBindRL_next')/"cache/generation4_mcts_root_portfolios"/(authority["portfolio_sha256"]+".json")
    query_path=Path('/public/ldx/x_proj/FoldBindRL_next')/"cache/generation4_queryable_mcts_contexts"/(authority["queryable_context_sha256"]+".json")
    verified_path=Path('/public/ldx/x_proj/FoldBindRL_next')/"cache/rotamer_verified_contexts"/(authority["verified_context_sha256"]+".json")
    mask_path=Path('/public/ldx/x_proj/FoldBindRL_next')/"cache/geometry_bound_design_position_masks"/(authority["geometry_design_mask_sha256"]+".json")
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
    native_by_source={str(x.get("source_context_id",x.get("context_id"))):x for x in native["records"] if x.get("source_context_id",x.get("context_id")) is not None}

    field=FieldCache(field_path.parent).load(field_path.stem)
    anchors=[{"interaction_kind":x.interaction_kind.value,"partner_amino_acids":list(x.partner_amino_acids),
              "position":list(x.position.as_tuple()),"direction":list(x.direction.as_tuple()) if x.direction else None,
              "weight":x.weight,"distance_tolerance":x.distance_tolerance,
              "angular_tolerance_degrees":x.angular_tolerance_degrees} for x in field.anchors]
    resolver=StaticGeometryResolver(project_root=project,context_artifact=source_path,
        verified_context_artifact=verified_path,field_artifact=field_path,scaffold_root=scaffold_root,
        receptor_path=Path(od["receptor"]))
    raw_packing=BBDepOnDemandPackingProvider(project_root=Path('/public/ldx/x_proj/FoldBindRL_next'),resolver=resolver,context_artifact=source_path,
        verified_context_artifact=verified_path,index_artifact=Path(od["rotamer_index_artifact"]),
        geometry_audit_artifact=Path(od["geometry_audit"]),config=OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=int(od["candidate_limit"]),
            cumulative_probability=float(od["cumulative_probability"])))
    packing=PersistentOnDemandPackingProvider(raw_packing,
        cache_root=project/"cache/generation4_persistent_on_demand_packing_decisions")
    model=load_production_policy_value_provider(Path(a.checkpoint),device="cuda:0")
    loader=StructureLoader(); base_encoder=PolicyValueInputEncoder(); structure_cache={}
    trees=[]; initial_samples={}
    for scheduled in wave["tasks"]:
        restored=scheduled.get("activation_mode")=="RESTORE_TREE_FROM_PREVIOUS_CYCLE_WAVE"
        source_root_id,template_root_id,root,dynamic_seed=resolve_scheduled_root(scheduled,root_by)
        scheduled_cid=str(scheduled["source_context_id"])
        cid=str(root_by[template_root_id].get("source_context_id",scheduled_cid)) if restored else scheduled_cid
        if cid not in context_by: raise RuntimeError("tree-native source context unresolved: "+cid)
        ctx=context_by[cid]
        static=static_by[str(ctx["scaffold_static_id"])] ; sid=str(static["scaffold_id"])
        seq=str(root["initial_sequence"])
        counterfactual_state=scheduled.get("counterfactual_initial_state")
        if counterfactual_state is not None:
            counterfactual_state=dict(counterfactual_state)
            required_cf=("context_id","sequence","mutation_history","remaining_budget","viable_packing_fingerprints","rotamer_assignments","forced_action","state_sha256")
            missing_cf=[key for key in required_cf if key not in counterfactual_state]
            if missing_cf: raise RuntimeError("counterfactual initial state fields missing: "+str(missing_cf))
            if str(counterfactual_state["context_id"])!=cid: raise RuntimeError("counterfactual context differs")
            seq=str(counterfactual_state["sequence"])
            if len(seq)!=len(str(root["initial_sequence"])): raise RuntimeError("counterfactual sequence length differs")
            cf_history=[list(value) for value in counterfactual_state["mutation_history"]]
            if not cf_history or int(counterfactual_state["remaining_budget"])<0: raise RuntimeError("counterfactual forced transition is absent or exhausted")
            forced=dict(counterfactual_state["forced_action"]);last=cf_history[-1]
            if int(last[0])!=int(forced["position"]) or str(last[2])!=str(forced["amino_acid"]): raise RuntimeError("counterfactual forced action/history differs")
        else:
            cf_history=[]
        if sid not in structure_cache:
            path=(scaffold_root/str(static["relative_path"])).resolve()
            if sha256_file(path)!=str(static["structure_sha256"]): raise RuntimeError("scaffold identity differs")
            structure_cache[sid]=ca_positions(loader.load(path),str(static["chain_id"]))
        rigid=ctx["rigid_body_transform"]
        transform=RigidTransform(Matrix3(tuple(tuple(float(v) for v in row) for row in rigid["rotation"])),
                                 Vector3(*(float(v) for v in rigid["translation"])))
        coords=[list(transform.apply_position(v).as_tuple()) for v in structure_cache[sid]]
        designable_positions=tuple(sorted({int(x) for x in mask_by[cid]["designable_interface_positions"]}))
        mutation_budget=(int(counterfactual_state["remaining_budget"])
                         if counterfactual_state is not None
                         else adaptive_interface_mutation_budget(designable_positions))
        initial_budget=(mutation_budget+len(cf_history) if counterfactual_state is not None else mutation_budget)
        interface_mask=np.zeros_like(np.asarray(static["legal_action_mask"],dtype=np.bool_))
        for position in designable_positions:
            if position < 0 or position >= interface_mask.shape[0]:
                raise RuntimeError("interface design position outside binder sequence: "+str(position))
            interface_mask[position,:]=True
        root_legal_mask=np.asarray(static["legal_action_mask"],dtype=np.bool_) & interface_mask
        if not root_legal_mask.any(): raise RuntimeError("root interface design mask has no legal action: "+str(root["root_id"]))
        encoder_legal_mask=root_legal_mask.copy()
        amino_acids="ACDEFGHIKLMNPQRSTVWY"
        for position,amino_acid in enumerate(seq):
            if position not in designable_positions:
                encoder_legal_mask[position,amino_acids.index(amino_acid)]=True
        base=base_encoder.encode(sequence=seq,parent_sequence=seq,residue_roles=static["residue_roles"],
            legal_action_mask=encoder_legal_mask,interaction_opportunity=ctx["interaction_opportunity"],
            binder_coordinates=coords,target_anchors=anchors,rotation=rigid["rotation"],translation=rigid["translation"],
            interface_separation=float(ctx["interface_separation"]),minimum_distance=float(ctx["minimum_distance"]),
            contacting_scaffold_atom_count=int(ctx["contacting_scaffold_atom_count"]),
            normalized_coarse_score=float(ctx["normalized_coarse_score"]),remaining_budget=mutation_budget,initial_budget=initial_budget,mutation_history=cf_history)
        if scheduled["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE":
            record=query_by[template_root_id]
            proposal=np.asarray(record["unknown_queryable_action_mask"],dtype=np.bool_) & root_legal_mask
            pack_mask=np.zeros_like(proposal); pack_features=np.zeros((*proposal.shape,4),dtype=np.float32)
            state_features=np.zeros((7,),dtype=np.float32)
            feature_fp=digest({"contract":"unknown-queryable-packing-feature-v1","context_id":cid,"sequence":seq})
            view_fp=str(record["unknown_queryable_action_mask_fingerprint"]); vctx={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]}
        else:
            packing_source_cid=cid
            if cid not in verified_by_source or cid not in native_by_source:
                packing_source_cid=str(root_by[template_root_id].get("source_context_id",""))
            native_available=(counterfactual_state is None and packing_source_cid in verified_by_source and packing_source_cid in native_by_source)
            if native_available:
                vctx=verified_by_source[packing_source_cid]; feature=native_by_source[packing_source_cid]
                pack_mask=np.asarray(feature["packing_action_mask"],dtype=np.bool_)
                pack_features=np.asarray(feature["packing_action_features"],dtype=np.float32)
                state_features=np.asarray(feature["packing_state_features"],dtype=np.float32)
                proposal=np.zeros_like(pack_mask)
                for ev in vctx.get("action_evidence_states",[]):
                    if not bool(ev.get("hard_mask",False)): proposal[int(ev["position"]),"ACDEFGHIKLMNPQRSTVWY".index(str(ev["amino_acid"]))]=True
                proposal &= root_legal_mask
                feature_fp=str(feature["dynamic_feature_fingerprint"]); view_fp=str(feature.get("policy_action_view_fingerprint",feature_fp))
            else:
                # Tier is historical metadata, not proof that a native context exists.
                # Expose legal interface actions to the persistent on-demand provider;
                # it will reuse cached decisions and compute only cache misses.
                proposal=root_legal_mask.copy();pack_mask=np.zeros_like(proposal)
                pack_features=np.zeros((*proposal.shape,4),dtype=np.float32);state_features=np.zeros((7,),dtype=np.float32)
                feature_fp=digest({"contract":"persistent-on-demand-fallback-feature-v1","context_id":cid,"sequence":seq})
                view_fp=digest({"contract":"persistent-on-demand-fallback-view-v1","context_id":cid,"proposal":proposal.tolist()})
                vctx={"context_id":cid,"source_context_id":cid,"packing_alternatives":[],"runtime_packing_mode":"PERSISTENT_ON_DEMAND_FALLBACK"}
        if not proposal.any(): raise RuntimeError("root has no legal proposal action: "+str(root["root_id"]))
        sample=PackingAwarePolicyValueSample(base=PolicyValueSample(str(root["root_id"]),cid,sid,str(ctx["pose_id"]),base),
            packing_action_mask=pack_mask,packing_action_features=pack_features,packing_state_features=state_features,
            packing_feature_fingerprint=feature_fp,proposal_action_mask=proposal,packing_features_current=False,
            policy_action_view_fingerprint=view_fp)
        state={"context_id":cid,"source_context_id":cid,"sequence":seq,"mutation_history":cf_history,
               "remaining_budget":mutation_budget,"initial_budget":initial_budget,
               "designable_interface_positions":list(designable_positions),
               "designable_interface_position_count":len(designable_positions),
               "designable_position_semantics":"RECEPTOR_INTERFACE_ONLY_ZERO_BASED",
               "viable_packing_fingerprints":list(counterfactual_state.get("viable_packing_fingerprints",[])) if counterfactual_state is not None else [],
               "rotamer_assignments":list(counterfactual_state.get("rotamer_assignments",[])) if counterfactual_state is not None else [],
               "counterfactual_branch":counterfactual_state is not None,
               "forced_action":None if counterfactual_state is None else dict(counterfactual_state["forced_action"]),
               "counterfactual_state_sha256":None if counterfactual_state is None else str(counterfactual_state["state_sha256"])}
        task={**dict(scheduled),"task_id":str(scheduled.get("task_id") or digest({"tree_id":scheduled["tree_id"],"wave_index":a.wave_index})),
              "context_id":cid,"scaffold_id":sid,"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0}
        root_record={**dict(root),"parent_sequence":seq,"initial_mcts_state":state,"source_context_id":cid}
        static_geometry=resolver.resolve(cid)
        tree=PackingPUCTTree(task=task,root_record=root_record,verified_context=vctx,maximum_branching=4,c_puct=2.5,
            packing_provider=packing,static_geometry=static_geometry,maximum_on_demand_proposals=4,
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

    capture_work = os.environ.get('PDL1_RESTART_V2_CAPTURE_WORK')
    if not capture_work:
        raise RuntimeError('Dedicated capture work directory is required')
    Path(a.output).resolve().relative_to(Path(capture_work).resolve())
    dynamic=DynamicPackingSampleEncoder(on_demand_mode=True)
    from search_input_capture import InputLedger
    capture_ledger = InputLedger(str(cycle_authority['cycle_id']), sha256_file(Path(a.checkpoint)))
    def encode_leaf(tree,node):
        sample = dynamic.encode(initial_sample=initial_samples[str(tree.task["root_id"])],
            parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=node,initial_budget=int(tree.root_record["initial_mcts_state"]["initial_budget"]))
        capture_ledger.capture(str(tree.task['task_id']), node.node_id, sample)
        return sample
    def infer_batch(samples):
        output=model.predict(collate_packing_policy_value_inputs(samples))
        policies=output["policy_probability"].detach().cpu().numpy(); values=output["value"].detach().cpu().tolist()
        return [(np.asarray(policy[:int(sample.base.encoded.binder_valid_mask.shape[0])],dtype=np.float64),float(value))
                for sample,policy,value in zip(samples,policies,values,strict=True)]
    run_id=f"generation4-cycle-{cycle_authority['cycle_id'][:12]}-wave{a.wave_index}-{wave['wave_fingerprint'][:12]}"
    terminal_seed={} if not a.terminal_ledger else load(a.terminal_ledger)
    terminal_seed=terminal_seed.get("terminal_candidate_ledger",terminal_seed)
    cumulative_ledger=TerminalCandidateLedger.create(run_id=run_id,issued_request_ids=terminal_seed.get("issued_request_ids",()),issued_node_ids=terminal_seed.get("issued_node_ids",()),issued_context_sequence_keys=terminal_seed.get("issued_context_sequence_keys",()))
    result=execute_tier_neutral_resumable_search_wave(trees=trees,encode_leaf=encode_leaf,infer_batch=infer_batch,
        ledger=cumulative_ledger,target_id=str(authority["target_id"]),cycle_id=str(cycle_authority["cycle_id"]),
        run_id=run_id,wave_index=a.wave_index,search_workplan_sha256=str(wave["wave_fingerprint"]),
        checkpoint_sha256=Path(a.checkpoint).stem,inference_batch_size=32,maximum_candidates_per_root=None,
        simulations_per_root=int(cycle_authority["simulations_per_root"]))
    # Immutable ledger identity was validated before compute by PRECOMPUTE_GUARD.
    result={**result,**packing.statistics(),"authority_fingerprint":Path(a.authority).stem,"cycle_id":cycle_authority["cycle_id"],"cycle_wave_index":a.wave_index,"coverage_ledger_fingerprint":ledger_identity,
            "formal_production_wave":True,"complete_terminal_inventory_required":True,"next_stage":"FULL_WAVE_TERMINAL_TRANSACTION"}
    from capture_search_result import persist_capture
    result = persist_capture(capture_ledger, result, Path(a.output))
    from capture_value_states import persist_value_states
    result = persist_value_states(trees, initial_samples, result, Path(a.output), str(cycle_authority['cycle_id']), sha256_file(Path(a.checkpoint)))
    payload=canonical(result); artifact_sha=hashlib.sha256(payload).hexdigest(); cache=Path(capture_work).resolve()/"cache/generation4_formal_wave_search_runs"/(artifact_sha+".json")
    cache.parent.mkdir(parents=True,exist_ok=True); cache.write_bytes(payload)
    Path(a.output).write_text(json.dumps({**result,"artifact_sha256":artifact_sha,"cache_path":str(cache)},sort_keys=True)+"\n",encoding="utf-8")
    packing.close()

if __name__=="__main__": main()
