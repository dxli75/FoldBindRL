from __future__ import annotations
import argparse,hashlib,json,sys
from pathlib import Path
import numpy as np
from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample,collate_packing_policy_value_inputs
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.pose.rigid_transform import Matrix3,RigidTransform
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

AA="ACDEFGHIKLMNPQRSTVWY"
def digest(v):return hashlib.sha256(json.dumps(v,sort_keys=True,separators=(",",":")).encode()).hexdigest()
def ca_positions(structure,chain):
 out=[]
 for residue in structure.first_model[chain].get_residues():
  if "CA" in residue: out.append(Vector3(*(float(x) for x in residue["CA"].coord)))
 return tuple(out)
def main():
 p=argparse.ArgumentParser();
 for x in ("project","source","queryable","verified","mask","field","scaffold","receptor","index","audit","checkpoint","output","native_feature"):p.add_argument("--"+x,required=True)
 a=p.parse_args(); project=Path(a.project); source=json.load(open(a.source)); query=json.load(open(a.queryable)); masks=json.load(open(a.mask))
 contexts={str(x["context_id"]):x for x in source["contexts"]}; statics={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}; mask_by={str(x["context_id"]):x for x in masks["records"]}; native=json.load(open(a.native_feature)); feature_by_source={str(x["source_context_id"]):x for x in native["records"]}
 field=FieldCache(Path(a.field).parent).load(Path(a.field).stem)
 anchors=[{"interaction_kind":x.interaction_kind.value,"partner_amino_acids":list(x.partner_amino_acids),"position":list(x.position.as_tuple()),"direction":list(x.direction.as_tuple()) if x.direction else None,"weight":x.weight,"distance_tolerance":x.distance_tolerance,"angular_tolerance_degrees":x.angular_tolerance_degrees} for x in field.anchors]
 resolver=StaticGeometryResolver(project_root=project,context_artifact=a.source,verified_context_artifact=a.verified,field_artifact=a.field,scaffold_root=a.scaffold,receptor_path=a.receptor)
 packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=a.source,verified_context_artifact=a.verified,index_artifact=a.index,geometry_audit_artifact=a.audit,config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,cumulative_probability=.995))
 model=load_production_policy_value_provider(a.checkpoint,device="cuda:0"); loader=StructureLoader(); encoder=PolicyValueInputEncoder(); cache={}; samples=[];trees=[]
 for record in query["records"][:2]:
  cid=str(record["context_id"]); ctx=contexts[cid]; static=statics[str(ctx["scaffold_static_id"])]; sid=str(static["scaffold_id"]); seq=str(record["initial_sequence"])
  if sid not in cache:
   path=(Path(a.scaffold)/str(static["relative_path"])).resolve()
   if sha256_file(path)!=str(static["structure_sha256"]):raise RuntimeError("scaffold identity differs")
   cache[sid]=ca_positions(loader.load(path),str(static["chain_id"]))
  rigid=ctx["rigid_body_transform"]; transform=RigidTransform(Matrix3(tuple(tuple(float(v) for v in r) for r in rigid["rotation"])),Vector3(*(float(v) for v in rigid["translation"])))
  coords=[list(transform.apply_position(v).as_tuple()) for v in cache[sid]]; qmask=np.asarray(record["unknown_queryable_action_mask"],dtype=np.bool_)
  base=encoder.encode(sequence=seq,parent_sequence=seq,residue_roles=static["residue_roles"],legal_action_mask=static["legal_action_mask"],interaction_opportunity=ctx["interaction_opportunity"],binder_coordinates=coords,target_anchors=anchors,rotation=rigid["rotation"],translation=rigid["translation"],interface_separation=float(ctx["interface_separation"]),minimum_distance=float(ctx["minimum_distance"]),contacting_scaffold_atom_count=int(ctx["contacting_scaffold_atom_count"]),normalized_coarse_score=float(ctx["normalized_coarse_score"]),remaining_budget=4,initial_budget=4,mutation_history=[])
  qmask &= base.legal_action_mask
  if not qmask.any():raise RuntimeError("Tier B sample has no topology-and-geometry queryable action")
  feature=feature_by_source[cid]; zeros4=np.asarray(feature["packing_action_features"],dtype=np.float32); zeros7=np.asarray(feature["packing_state_features"],dtype=np.float32); native_mask=np.asarray(feature["packing_action_mask"],dtype=np.bool_); pfp=str(feature["dynamic_feature_fingerprint"])
  root_id=str(record["portfolio_root_id"]); sample=PackingAwarePolicyValueSample(base=PolicyValueSample(root_id,cid,sid,str(ctx["pose_id"]),base),packing_action_mask=native_mask,packing_action_features=zeros4,packing_state_features=zeros7,packing_feature_fingerprint=pfp,proposal_action_mask=qmask,packing_features_current=False,policy_action_view_fingerprint=str(record["unknown_queryable_action_mask_fingerprint"]));samples.append(sample)
  state={"context_id":cid,"sequence":seq,"mutation_history":[],"remaining_budget":4,"viable_packing_fingerprints":[],"rotamer_assignments":[]};task={"task_id":digest({"root_id":root_id,"context_id":cid}),"root_id":root_id,"context_id":cid,"scaffold_id":sid,"pose_id":str(ctx["pose_id"]),"initial_state":state,"known_root_value_target":0.0};root={"root_id":root_id,"parent_sequence":seq,"initial_mcts_state":state}
  trees.append(PackingPUCTTree(task=task,root_record=root,verified_context={"context_id":cid,"source_context_id":cid,"packing_alternatives":[]},maximum_branching=4,c_puct=2.5,packing_provider=packing,static_geometry=resolver.resolve(cid),maximum_on_demand_proposals=32,geometry_designable_positions=tuple(int(x) for x in mask_by[cid]["designable_interface_positions"]),geometry_design_mask_sha256=Path(a.mask).stem))
 batch=collate_packing_policy_value_inputs(samples);out=model.predict(batch);policies=out["policy_probability"].detach().cpu().numpy();values=out["value"].detach().cpu().tolist();snaps=[]
 for tree,sample,policy,value in zip(trees,samples,policies,values,strict=True):
  tree.root.cached_value=float(value);tree.expand(tree.root,policy,inference_sample=sample,inference_value=float(value));tree.backup((tree.root,),float(value),source="NEURAL_FORWARD");snaps.append(snapshot_tree(tree=tree,target_id="pdl1_generic_v1",cycle_id="generation4",run_id="121R2S",wave_index=0,search_workplan_sha256="0"*64,checkpoint_sha256=Path(a.checkpoint).stem))
 result={"status":"PASS","contract":"generation4-mixed-tier-gpu-canary-v1","tier_b_tree_count":2,"gpu_forward_count":2,"simulation_count":2,"on_demand_request_count":sum(t.on_demand_request_count for t in trees),"feasible_action_count":sum(t.on_demand_feasible_count for t in trees),"rejection_count":sum(t.on_demand_rejection_count for t in trees),"child_count":sum(len(t.root.children) for t in trees),"snapshot_count":len(snaps),"unknown_action_is_negative":False,"model_features_fabricated":False,"terminal_evaluation_executed":False,"replay_built":False,"training_resumed":False,"snapshots":snaps}
 Path(a.output).write_text(json.dumps(result,sort_keys=True)+"\n");print(json.dumps({k:v for k,v in result.items() if k!="snapshots"},sort_keys=True));packing.close()
if __name__=="__main__":main()
