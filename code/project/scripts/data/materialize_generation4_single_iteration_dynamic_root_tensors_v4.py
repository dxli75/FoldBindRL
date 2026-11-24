#!/usr/bin/env python3
import argparse, hashlib, json, os
from pathlib import Path
import numpy as np
from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform

AA='ACDEFGHIKLMNPQRSTVWY'
def load(p): return json.loads(Path(p).read_text())
def valid(p): return p.is_file() and len(p.stem)==64 and hashlib.sha256(p.read_bytes()).hexdigest()==p.stem
def one(x,n):
 x=list(x)
 if len(x)!=1: raise RuntimeError(f'unique {n} unresolved: {len(x)}')
 return x[0]
def locate_field(project,stem):
 # InteractionFieldArtifact uses its canonical logical fingerprint as the
 # cache key; the pretty-printed JSON file bytes intentionally have another hash.
 return one([p.resolve() for p in project.rglob(stem+'.json') if p.is_file()], 'interaction field '+stem)
def scaffold_root(project,doc):
 rel=[Path(x['relative_path']) for x in doc['scaffolds']]; out=[]
 for p in project.rglob(rel[0].name):
  if p.is_file():
   r=p.resolve()
   for _ in rel[0].parts:r=r.parent
   if all((r/x).is_file() for x in rel):out.append(r)
 return one(sorted(set(out)),'scaffold root')
def adaptive_interface_mutation_budget(positions):
 values=tuple(sorted({int(x) for x in positions}));count=len(values)
 if count<1:raise RuntimeError('root has no receptor-interface designable position')
 return min(count,6,max(1,max(2,(count+1)//2)))
def ca(structure,chain): return tuple(Vector3(*(float(x) for x in r['CA'].coord)) for r in structure.first_model[chain].get_residues() if 'CA' in r)
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--result',type=Path,required=True);q.add_argument('--cycle-id',required=True);q.add_argument('--dataset',type=Path,required=True);q.add_argument('--cycle-authority',type=Path,required=True);a=q.parse_args();p=a.project.resolve()
 dp=a.dataset.resolve();data=load(dp);cycle=load(a.cycle_authority)
 if not valid(dp) or data.get('contract')!='generation4-single-iteration-structure-only-v4-one-state-one-target-dataset-v1' or data.get('cycle_id')!=a.cycle_id:raise RuntimeError('explicit single-iteration dynamic dataset differs')
 if cycle.get('status')!='PASS' or cycle.get('cycle_id')!=a.cycle_id or int(cycle.get('cycle_wave_index',-1))!=0:raise RuntimeError('explicit single MCTS collection authority differs')
 ap=Path(cycle['source_production_authority']);auth=load(ap);portfolio=load(p/'cache/generation4_mcts_root_portfolios'/(auth['portfolio_sha256']+'.json'))
 query=load(p/'cache/generation4_queryable_mcts_contexts'/(auth['queryable_context_sha256']+'.json')); verified_path=p/'cache/rotamer_verified_contexts'/(auth['verified_context_sha256']+'.json');verified=load(verified_path)
 design_masks=load(p/'cache/geometry_bound_design_position_masks'/(auth['geometry_design_mask_sha256']+'.json'));design_by={str(x['context_id']):x for x in design_masks['records']}
 context_path=p/'cache/generalized_scaffold_pose_contexts'/(verified['source_context_artifact_sha256']+'.json');contexts=load(context_path)
 field_path=locate_field(p,str(contexts['source_artifacts']['interaction_field_sha256'])); field=FieldCache(field_path.parent).load(field_path.stem)
 if field.artifact_sha256!=field_path.stem: raise RuntimeError('interaction field logical identity differs')
 anchors=[{'interaction_kind':x.interaction_kind.value,'partner_amino_acids':list(x.partner_amino_acids),'position':list(x.position.as_tuple()),'direction':list(x.direction.as_tuple()) if x.direction else None,'weight':x.weight,'distance_tolerance':x.distance_tolerance,'angular_tolerance_degrees':x.angular_tolerance_degrees} for x in field.anchors]
 roots={str(x['root_id']):dict(x) for x in portfolio['roots']}; query_by={str(x['portfolio_root_id']):x for x in query['records']}; ctx={str(x['context_id']):x for x in contexts['contexts']}; static={str(x['scaffold_static_id']):x for x in contexts['scaffolds']}; vctx={str(x.get('source_context_id',x['context_id'])):x for x in verified['contexts']}
 tiers={}
 for wave in auth.get('waves', []):
  for t in wave['tasks']:
   tiers.setdefault(str(t['root_id']),set()).add(str(t['root_tier']))
 source_root_by={rid:rid for rid in roots}
 for task in cycle['tasks']:
  rid=str(task['root_id']);source_rid=str(task.get('source_lineage',{}).get('old_root_id') or task.get('source_root_id') or rid)
  if source_rid not in roots:raise RuntimeError('Cycle source root unresolved: '+source_rid)
  spec=dict(roots[source_rid]);spec['root_id']=rid;spec['source_context_id']=str(task.get('source_context_id',spec['source_context_id']));spec['initial_sequence']=str(task.get('initial_sequence',spec['initial_sequence']));roots[rid]=spec;source_root_by[rid]=source_rid;tiers[rid]={str(task['root_tier'])}
 wanted={str(x['root_id']) for x in data['records']}; native={}
 for f in (p/'cache').rglob('*.json'):
  try:
   if f.stat().st_size>128*1024*1024:continue
   d=load(f)
  except Exception:continue
  for r in d.get('records',[]) if isinstance(d,dict) else []:
   if isinstance(r,dict) and all(k in r for k in ('source_context_id','packing_action_mask','packing_action_features','packing_state_features')):
    cid=str(r['source_context_id']); ident=hashlib.sha256(canonical({k:r[k] for k in ('packing_action_mask','packing_action_features','packing_state_features')})).hexdigest()
    if cid in native and native[cid][0]!=ident: raise RuntimeError('native feature collision: '+cid)
    native[cid]=(ident,r)
 root_aliases={}
 for task in cycle['tasks']:
  current=str(task['root_id']);source=str(task.get('source_root_id') or current)
  root_aliases.setdefault(current,{current}).add(source);root_aliases.setdefault(source,{source}).add(current)
 node_index={}
 for f in (p/'cache/generation4_resumable_puct_tree_snapshots').glob('*.json'):
  if valid(f):
   d=load(f)
   for n in d.get('nodes',[]):
    fp=str(n.get('node_record_fingerprint',''))
    if fp:node_index.setdefault(fp,[]).append((d,n))
 states=sorted((str(x['training_sample_id']),str(x['root_id']),str(x['state_snapshot_fingerprint']),str(x['node_id']),str(x['current_sequence']),int(x['remaining_budget']),str(x['context_id'])) for x in data['records'])
 if len(states)!=len({x[0] for x in states}):raise RuntimeError('training sample identity is not unique')
 rootdir=scaffold_root(p,contexts);loader=StructureLoader();enc=PolicyValueInputEncoder();structures={}; arrays={}; records=[];bindings=[]
 for state in states:
  training_sample_id,rid,snapshot_fp,expected_node_id,expected_sequence,expected_remaining_budget,expected_context_id=state
  snapshot_source_root_id='COMMITTED_DATASET_EVENT_STATE'
  node={'node_id':expected_node_id,'sequence':expected_sequence,'remaining_budget':expected_remaining_budget,'context_id':expected_context_id,'mutation_history':None}
  root=roots[rid]; cid=str(root['source_context_id'])
  if cid!=expected_context_id:raise RuntimeError('dataset context differs from current root '+rid)
  initial_sequence=str(root['initial_sequence']);derived_history=[(i,old_aa,new_aa) for i,(old_aa,new_aa) in enumerate(zip(initial_sequence,expected_sequence)) if old_aa!=new_aa];node['mutation_history']=derived_history
  c=ctx[cid]; s=static[str(c['scaffold_static_id'])];sid=str(s['scaffold_id']);seq=initial_sequence
  if sid not in structures:
   sp=(rootdir/str(s['relative_path'])).resolve();
   if sha256_file(sp)!=str(s['structure_sha256']):raise RuntimeError('scaffold differs')
   structures[sid]=ca(loader.load(sp),str(s['chain_id']))
  rigid=c['rigid_body_transform']; trans=RigidTransform(Matrix3(tuple(tuple(float(v) for v in row) for row in rigid['rotation'])),Vector3(*(float(v) for v in rigid['translation'])));coords=[list(trans.apply_position(v).as_tuple()) for v in structures[sid]]
  designable=tuple(sorted({int(x) for x in design_by[cid]['designable_interface_positions']}));configured_budget=adaptive_interface_mutation_budget(designable)
  seq=str(node['sequence']);mutation_history=[tuple(x) for x in node.get('mutation_history',[])];remaining_budget=int(node['remaining_budget']);initial_budget=remaining_budget+len(mutation_history)
  if len(seq)!=len(str(root['initial_sequence'])):raise RuntimeError('dynamic state sequence length differs '+snapshot_fp)
  if initial_budget!=configured_budget:raise RuntimeError('dataset sequence differences do not equal consumed mutation budget '+snapshot_fp+' configured='+str(configured_budget)+' derived='+str(initial_budget))
  if initial_budget<1 or remaining_budget<0 or remaining_budget>len(designable):raise RuntimeError('dataset-authoritative mutation budget differs '+snapshot_fp)
  interface_mask=np.zeros_like(np.asarray(s['legal_action_mask'],bool))
  for position in designable:
   if position<0 or position>=interface_mask.shape[0]:raise RuntimeError('interface design position outside binder sequence '+str(position))
   interface_mask[position,:]=True
  root_legal=np.asarray(s['legal_action_mask'],bool)&interface_mask
  if not root_legal.any():raise RuntimeError('empty receptor-interface legal mask '+rid)
  encoder_legal=root_legal.copy()
  designable_set=set(designable)
  for position,amino_acid in enumerate(seq):
   if position not in designable_set:encoder_legal[position,AA.index(amino_acid)]=True
  base=enc.encode(sequence=seq,parent_sequence=str(root['initial_sequence']),residue_roles=s['residue_roles'],legal_action_mask=encoder_legal,interaction_opportunity=c['interaction_opportunity'],binder_coordinates=coords,target_anchors=anchors,rotation=rigid['rotation'],translation=rigid['translation'],interface_separation=float(c['interface_separation']),minimum_distance=float(c['minimum_distance']),contacting_scaffold_atom_count=int(c['contacting_scaffold_atom_count']),normalized_coarse_score=float(c['normalized_coarse_score']),remaining_budget=remaining_budget,initial_budget=initial_budget,mutation_history=mutation_history)
  tier=one(tiers[rid],'root tier '+rid)
  if tier=='TIER_B_UNVERIFIED_QUERYABLE':
   proposal=np.asarray(query_by[source_root_by[rid]]['unknown_queryable_action_mask'],bool)&root_legal;pm=np.zeros_like(proposal);pf=np.zeros((*proposal.shape,4),np.float32);ps=np.zeros((7,),np.float32);feature='UNKNOWN_QUERYABLE_ZERO_FEATURE'
  else:
   feature,nr=one([native[cid]] if cid in native else [],'native feature '+cid);pm=np.asarray(nr['packing_action_mask'],bool);pf=np.asarray(nr['packing_action_features'],np.float32);ps=np.asarray(nr['packing_state_features'],np.float32);proposal=np.zeros_like(pm)
   for ev in vctx[cid].get('action_evidence_states',[]):
    if not bool(ev.get('hard_mask',False)):proposal[int(ev['position']),AA.index(str(ev['amino_acid']))]=True
   proposal &= root_legal
  if not proposal.any():raise RuntimeError('empty proposal '+rid)
  # Root packing tensors are not current for a mutated sequence; gate their neural contribution.
  packing_is_current = (seq == str(root['initial_sequence']))
  prefix=training_sample_id
  values={'binder_features':base.binder_features,'binder_coordinates':base.binder_coordinates,'target_anchor_features':base.target_anchor_features,'target_anchor_coordinates':base.target_anchor_coordinates,'interaction_opportunity':base.interaction_opportunity,'legal_action_mask':base.legal_action_mask,'state_action_mask':base.state_action_mask,'pose_features':base.pose_features,'state_features':base.state_features,'binder_valid_mask':base.binder_valid_mask,'target_anchor_valid_mask':base.target_anchor_valid_mask,'packing_action_mask':pm,'packing_action_features':pf,'packing_state_features':ps,'proposal_action_mask':proposal,'packing_features_current':np.asarray([packing_is_current],bool)}
  for k,v in values.items():arrays[prefix+'__'+k]=v
  records.append({'tensor_root_id':training_sample_id,'training_sample_id':training_sample_id,'root_id':rid,'snapshot_source_root_id':snapshot_source_root_id,'root_tier':tier,'source_context_id':cid,'state_snapshot_fingerprint':snapshot_fp,'state_node_id':str(node['node_id']),'state_sequence':seq,'state_mutation_history':[list(x) for x in mutation_history],'state_remaining_budget':remaining_budget,'snapshot_derived_initial_budget':initial_budget,'configured_adaptive_budget':configured_budget,'input_fingerprint':base.input_fingerprint,'packing_feature_fingerprint':feature,'designable_interface_positions':list(designable),'designable_interface_position_count':len(designable),'mutation_budget':initial_budget,'position_index_base':0,'tensor_keys':sorted(values)})
  bindings.append({'training_sample_id':training_sample_id,'root_id':rid,'snapshot_source_root_id':snapshot_source_root_id,'state_snapshot_fingerprint':snapshot_fp,'state_node_id':str(node['node_id']),'tensor_root_id':training_sample_id})
 tmp=p/'cache/generation4_single_iteration_reward_v4_tensors';tmp.mkdir(parents=True,exist_ok=True);work=tmp/('tmp.'+str(os.getpid())+'.npz');np.savez_compressed(work,**arrays);th=hashlib.sha256(work.read_bytes()).hexdigest();tensor=tmp/(th+'.npz');os.replace(work,tensor)
 core={'contract':'generation4-single-iteration-structure-only-v4-tensor-authority-v1','status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':0,'dataset_sha256':dp.stem,'cycle_authority':str(a.cycle_authority),'tensor_archive':str(tensor),'tensor_archive_sha256':th,'tensor_root_count':len(records),'dynamic_state_binding_count':len(bindings),'records':records,'state_bindings':bindings,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4','legacy_replay_used':False,'training_executed':False};payload=canonical(core);mh=hashlib.sha256(payload).hexdigest();manifest=tmp/(mh+'.json');manifest.write_bytes(payload)
 out={'contract':'generation4-single-iteration-structure-only-v4-tensor-materialization-v1','status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':0,'tensor_authority':str(manifest),'tensor_authority_sha256':mh,'tensor_archive':str(tensor),'tensor_archive_sha256':th,'training_record_count':len(data['records']),'dynamic_state_binding_count':len(bindings),'tensor_root_count':len(records),'tier_a_tensor_count':sum(x['root_tier']=='TIER_A_VERIFIED_PRIMARY' for x in records),'tier_b_tensor_count':sum(x['root_tier']=='TIER_B_UNVERIFIED_QUERYABLE' for x in records),'normalized_weighted_trainer_ready':True,'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4','legacy_replay_used':False,'checkpoint_written':False,'training_executed':False,'next_stage':'SINGLE_ITERATION_WEIGHTED_TRAINING_PREFLIGHT'};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
