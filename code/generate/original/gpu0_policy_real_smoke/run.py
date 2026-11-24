"""Non-test, single-path real packing smoke. Never launches formal generation."""
import os
os.environ['CUDA_VISIBLE_DEVICES']='1'
os.environ['PYTHONDONTWRITEBYTECODE']='1'
os.environ['OMP_NUM_THREADS']='1'
os.environ['MKL_NUM_THREADS']='1'
import dataclasses
import hashlib
import importlib.util
import json
from pathlib import Path
import random
import sys
import tempfile
import traceback
import time

M=Path('/public/ldx/x_proj/FoldBindRL_next')
P=M/'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
B=M/'scripts/experimental/pdl1_policy_only_evaluation/49349c8157ef9c690f8f34dd09b869965a685ad597603f0825d51b9ad92030b9/budget8/ff8f31976ef794b048b9ce4a418aa32f9826f2f07f5970861058327026f84272'
T=B/'trajectory/a4610d0fc561b6697e9918f267b6915cdc2a45c8dcc89dbad976bb1773983c4e'
ROOT='3642e6404b415ee023d113278ddaeee0460225ef2f84ab69a8e07e51d2dcac0c'
AA='ACDEFGHIKLMNPQRSTVWY'

def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for b in iter(lambda:f.read(4194304),b''):h.update(b)
    return h.hexdigest()

def load(p):return json.loads(Path(p).read_text())

def module(p,name):
    s=importlib.util.spec_from_file_location(name,p)
    m=importlib.util.module_from_spec(s);sys.modules[name]=m;s.loader.exec_module(m);return m

def asset(relative):
    # Static input reuse only. No output is written into either project.
    candidates=[p for p in (P/relative,M/relative) if p.is_file() or p.is_dir()]
    if not candidates:raise FileNotFoundError(relative)
    return candidates[0]

def packing_asset_root(index_path,audit_path):
    """Check ownership without relocating or rewriting content-addressed inputs."""
    index_path=Path(index_path).resolve();audit_path=Path(audit_path).resolve()
    for owner in (M,P):
        owner=owner.resolve()
        if (index_path.is_relative_to((owner/'cache/rotamer_index_manifests').resolve())
                and audit_path.is_relative_to((owner/'cache/sidechain_geometry_source_audits').resolve())):
            if not index_path.is_file() or not audit_path.is_file():raise FileNotFoundError('Packing assets missing')
            return owner
    raise ValueError('Packing index and geometry audit do not share an approved asset root')

def execute(out,attempt_index=0,root_id=None,formal=False):
    ROOT=root_id or globals()['ROOT']
    if type(attempt_index) is not int or not 8<=attempt_index<64:raise ValueError('Attempt index outside fixed8')
    os.environ['FOLDBINDRL_RAW_PACKING_EVIDENCE_ROOT']=str(out/'raw_packing_evidence')
    sys.path.insert(0,str(P/'src'))
    import numpy as np
    import torch
    from foldbindrl.input.structure_loader import StructureLoader
    from foldbindrl.interaction_field.field_cache import FieldCache
    from foldbindrl.interaction_field.geometry import Vector3
    from foldbindrl.pose.rigid_transform import Matrix3,RigidTransform
    from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
    from foldbindrl.model.policy_value_batch import PolicyValueSample
    from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample,collate_packing_policy_value_inputs
    from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
    from foldbindrl.training.joint_policy_value_v3_checkpoint import model_from_parent
    from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder,SearchNode
    from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
    from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
    from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
    from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance
    torch.set_num_threads(1)
    encoder_source=Path(sys.modules['foldbindrl.mcts.packing_puct_executor'].__file__)
    if sha(encoder_source)!='3b939e083f04bbd0e00c2d9d02605cf3fd62db327960d12eb27b87f134ea710e':
        raise ValueError('Live state encoder differs from audited GPU0 version')
    if not torch.cuda.is_available():raise RuntimeError('GPU1 CUDA unavailable')
    if sha(B/'sampling_protocol.json')!=B.name or sha(T/'trajectory_protocol.json')!=T.name:
        raise ValueError('Installed protocol changed')
    protocol=load(B/'sampling_protocol.json')
    for name,h in protocol['sampling_source_sha256'].items():
        if sha(B/name)!=h:raise ValueError('Sampler changed: '+name)
    sampler=module(B/'policy_sampling.py','real_smoke_sampler')
    sampler.paired_seed=lambda r,i:int.from_bytes(hashlib.sha256(('PDL1_POLICY64_V1|'+r+'|'+str(i)).encode()).digest()[:8],'big')
    split=asset('configs/training/generation4_reward_v4_no_anchor_static_seed_split_1c047169ff790affbed2dfd025db3af14d2ff10f6887c8de8e3dc8b4aa62d3c9.json')
    if sha(split)!='3f0bf42382396300099d88ff56fd934b832bfdf7ede5c609cc74fbf9a0f5d0ac':raise ValueError('Split drift')
    memberships=[r for r in load(split)['roots'] if r['root_id']==ROOT]
    if formal:
        cohort=load(Path(protocol['cohort']))
        if sha(Path(protocol['cohort']))!=protocol['cohort_sha256'] or protocol['cohort_sha256']!='79a45dcda53647eb0e48ab7e89155b77709c04ba73e4dadb5219b76603db9fe4':
            raise ValueError('Formal cohort drift')
        if len(memberships)!=1 or memberships[0]['split']!='LOCKED_TEST' or ROOT not in protocol['generation_root_ids']:
            raise ValueError('Formal membership not proven')
        if json.loads(Path(os.environ['EXPANSION_ROOT'],'RUN.json').read_text())['paired_seeds'][ROOT][str(attempt_index)]!=sampler.paired_seed(ROOT,attempt_index):
            raise ValueError('Formal seed mismatch')
    elif len(memberships)!=1 or memberships[0]['split']!='TRAIN' or ROOT in protocol['generation_root_ids']:
        raise ValueError('Non-test smoke membership not proven')
    portfolio=asset('cache/generation4_mcts_root_portfolios/b0fa01856c0693ff40959c2d5b64a87f6acad742145f0bcd2dd6fb10ee2f0311.json')
    verified=asset('cache/rotamer_verified_contexts/aa53212c7d5be447a3f05b0c557516031b92acafe56ead041ad213e7b80948d4.json')
    for path in (portfolio,verified):
        if sha(path)!=path.stem:raise ValueError('Static identity differs')
    roots=[r for r in load(portfolio)['roots'] if r['root_id']==ROOT]
    if len(roots)!=1:raise ValueError('Nonunique root')
    root=roots[0]
    if root['root_tier']!='TIER_B_UNVERIFIED_QUERYABLE':raise ValueError('Smoke expects queryable root')
    config_path=asset('configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json')
    if sha(config_path)!='f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15':
        raise ValueError('Packing configuration changed; review required')
    config=load(config_path);od=config['on_demand_packing']
    packing_project=packing_asset_root(od['rotamer_index_artifact'],od['geometry_audit'])
    context=asset(config['artifacts']['context']);field=asset(config['artifacts']['field'])
    scaffold_root=asset(config['artifacts']['scaffold_root'])
    masks=asset('cache/geometry_bound_design_position_masks/'+root['geometry_design_mask_sha256']+'.json')
    source=load(context);cid=root['source_context_id'];seq=root['initial_sequence']
    ctx=next(x for x in source['contexts'] if x['context_id']==cid)
    static=next(x for x in source['scaffolds'] if x['scaffold_static_id']==ctx['scaffold_static_id'])
    positions=sorted(set(int(x) for x in next(x for x in load(masks)['records'] if x['context_id']==cid)['designable_interface_positions']))
    if not positions:raise ValueError('No designable sites')
    budget=min(len(positions),6,max(1,max(2,(len(positions)+1)//2)))
    structure_path=scaffold_root/static['relative_path']
    if sha(structure_path)!=static['structure_sha256']:raise ValueError('Scaffold drift')
    structure=StructureLoader().load(structure_path)
    rigid=ctx['rigid_body_transform']
    transform=RigidTransform(Matrix3(tuple(tuple(float(v) for v in row) for row in rigid['rotation'])),Vector3(*rigid['translation']))
    coords=[list(transform.apply_position(Vector3(*(float(v) for v in r['CA'].coord))).as_tuple()) for r in structure.first_model[static['chain_id']].get_residues() if 'CA' in r]
    f=FieldCache(field.parent).load(field.stem)
    anchors=[{'interaction_kind':a.interaction_kind.value,'partner_amino_acids':list(a.partner_amino_acids),'position':list(a.position.as_tuple()),'direction':list(a.direction.as_tuple()) if a.direction else None,'weight':a.weight,'distance_tolerance':a.distance_tolerance,'angular_tolerance_degrees':a.angular_tolerance_degrees} for a in f.anchors]
    legal=np.asarray(static['legal_action_mask'],dtype=np.bool_).copy()
    for i in range(len(seq)):
        if i not in positions:legal[i,:]=False;legal[i,AA.index(seq[i])]=True
    encoded=PolicyValueInputEncoder().encode(sequence=seq,parent_sequence=seq,residue_roles=static['residue_roles'],legal_action_mask=legal,interaction_opportunity=ctx['interaction_opportunity'],binder_coordinates=coords,target_anchors=anchors,rotation=rigid['rotation'],translation=rigid['translation'],interface_separation=float(ctx['interface_separation']),minimum_distance=float(ctx['minimum_distance']),contacting_scaffold_atom_count=int(ctx['contacting_scaffold_atom_count']),normalized_coarse_score=float(ctx['normalized_coarse_score']),remaining_budget=budget,initial_budget=budget,mutation_history=[])
    zeros=np.zeros_like(legal)
    initial=PackingAwarePolicyValueSample(base=PolicyValueSample(ROOT,cid,static['scaffold_id'],ctx['pose_id'],encoded),packing_action_mask=zeros,packing_action_features=np.zeros((*legal.shape,4),dtype=np.float32),packing_state_features=np.zeros(7,dtype=np.float32),packing_feature_fingerprint=hashlib.sha256(('smoke-unknown:'+cid+seq).encode()).hexdigest(),proposal_action_mask=legal.copy(),packing_features_current=False,policy_action_view_fingerprint=hashlib.sha256(legal.tobytes()).hexdigest())
    resolver=StaticGeometryResolver(project_root=P,context_artifact=context,verified_context_artifact=verified,field_artifact=field,scaffold_root=scaffold_root,receptor_path=Path(od['receptor']))
    geometry=resolver.resolve(cid)
    encoder=DynamicPackingSampleEncoder(on_demand_mode=True)
    selection=module(Path(__file__).resolve().parent.parent/'selection.py','pv_selection')
    successor_encoder=selection.value_encoder(DynamicPackingSampleEncoder)
    inputs={str(p):sha(p) for p in (config_path,context,field,masks,portfolio,verified,split,structure_path,Path(od['receptor']),Path(od['rotamer_index_artifact']),Path(od['geometry_audit']))}
    if (out/'inputs.json').exists() and load(out/'inputs.json')!=inputs:
        raise ValueError('Resume input inventory changed')
    (out/'inputs.json').write_text(json.dumps(inputs,indent=2))
    results=[]
    print('PACKING_ASSET_ROOT='+str(packing_project),flush=True)
    with BBDepOnDemandPackingProvider(project_root=packing_project,resolver=resolver,context_artifact=context,verified_context_artifact=verified,index_artifact=Path(od['rotamer_index_artifact']),geometry_audit_artifact=Path(od['geometry_audit']),config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=int(od['candidate_limit']),cumulative_probability=float(od['cumulative_probability']))) as packing:
        for label,entry in protocol['models'].items():
            cp=Path(entry['path'])
            if sha(cp)!=entry['sha256']:raise ValueError('Checkpoint drift')
            completed=out/(label+'.json')
            if formal and completed.exists():
                saved=load(completed)
                if (saved.get('root_id')!=ROOT or saved['seed']!=sampler.paired_seed(ROOT,attempt_index)
                        or saved['checkpoint_sha256']!=entry['sha256'] or saved['model']!=label
                        or saved['attempt_index']!=attempt_index):raise ValueError('Resume attempt binding differs')
                for name,h in saved['raw_evidence_sha256'].items():
                    if Path(name).name!=name or sha(out/'raw_packing_evidence'/name)!=h:raise ValueError('Resume evidence changed')
                results.append(saved);continue
            model_load_start=time.perf_counter()
            torch.manual_seed(20260901)
            provider=load_production_policy_value_provider(cp,device='cuda:0')
            model,migration=model_from_parent(provider.model);model=model.to('cuda:0').eval()
            for param in model.parameters():param.requires_grad_(False)
            state=SearchNode(cid,seq,(),budget,(),());output=None
            started=time.perf_counter()
            costs=dict(policy_forwards=0,migration_check_forwards=0,value_forwards=0,packing_calls=0,selection_steps=0,tied_best_steps=0,model_load_seconds=started-model_load_start)
            rng=random.Random(sampler.paired_seed(ROOT,attempt_index));records=[];status='BUDGET_REACHED'
            for step in range(budget):
                sample=encoder.encode(initial_sample=initial,parent_sequence=seq,context={'context_id':cid,'source_context_id':cid,'packing_alternatives':[]},node=state,initial_budget=budget)
                if sample is None:status='NO_LEGAL_ACTION';break
                batch=collate_packing_policy_value_inputs([sample]).to('cuda:0')
                with torch.inference_mode():
                    output=model(batch)
                    costs['policy_forwards']+=1
                    if step==0:
                        original=provider.model.eval()(batch)
                        costs['migration_check_forwards']+=1
                        if not torch.allclose(original['policy_logits'],output['policy_logits'],atol=1e-6,rtol=1e-6):
                            raise ValueError('Checkpoint migration altered Policy logits')
                        del original
                mask=output['effective_action_mask'];logits=output['policy_logits']
                expected=batch.base.state_action_mask & batch.proposal_action_mask & batch.base.binder_valid_mask.unsqueeze(-1)
                if not torch.equal(mask,expected):raise ValueError('Effective mask differs')
                indices=selection.proposals(sampler.choose,logits[0].detach().cpu().flatten().tolist(),mask[0].detach().cpu().flatten().tolist(),rng)
                if not indices:status='NO_LEGAL_ACTION';break
                candidates=[];successors={}
                for rank,index in enumerate(indices):
                    pos,ai=divmod(index,20);aa=AA[ai]
                    if pos not in positions or pos in dict(state.rotamer_assignments):raise ValueError('Illegal/repeated mutation')
                    request=OnDemandPackingRequest.create(context_id=cid,scaffold_id=static['scaffold_id'],pose_id=ctx['pose_id'],current_sequence=state.sequence,position=pos,target_amino_acid=aa,remaining_budget=state.remaining_budget,mutation_history=state.mutation_history)
                    with bind_search_action_provenance(context_id=cid,root_id=ROOT,node_id=state.node_id,current_sequence=state.sequence,position=pos,target_amino_acid=aa,mutation_depth=len(state.mutation_history),input_fingerprint=sample.base.encoded.input_fingerprint,packing_feature_fingerprint=sample.packing_feature_fingerprint,policy_action_view_fingerprint=sample.policy_action_view_fingerprint,packing_features_current=bool(sample.packing_features_current)):
                        decision=packing.evaluate(request,geometry)
                    costs['packing_calls']+=1
                    if decision.request_fingerprint!=request.request_fingerprint:raise ValueError('Packing request mismatch')
                    candidate={'proposal_rank':rank,'action_index':index,'request':dataclasses.asdict(request),'decision':dataclasses.asdict(decision),'value':None}
                    if decision.feasible:
                        old=state.sequence[pos];new=state.sequence[:pos]+aa+state.sequence[pos+1:]
                        assignments=dict(state.rotamer_assignments);assignments[pos]=aa
                        successor=SearchNode(cid,new,state.mutation_history+((pos,old,aa),),state.remaining_budget-1,tuple(decision.packing_fingerprints),tuple(sorted(assignments.items())))
                        successor_sample=successor_encoder.encode(initial_sample=initial,parent_sequence=seq,context={'context_id':cid,'source_context_id':cid,'packing_alternatives':[]},node=successor,initial_budget=budget)
                        if successor_sample is None:raise ValueError('Missing successor Value input')
                        successor_batch=collate_packing_policy_value_inputs([successor_sample]).to('cuda:0')
                        with torch.inference_mode():
                            value=model(successor_batch)['value']
                            if value.numel()!=1 or not torch.isfinite(value).all():raise ValueError('Invalid official Value output')
                            candidate['value']=float(value.detach().cpu().item())
                        costs['value_forwards']+=1
                        candidate['successor_input_fingerprint']=successor_sample.base.encoded.input_fingerprint
                        candidate['successor_remaining_budget']=successor.remaining_budget
                        successors[rank]=successor
                    candidates.append(candidate)
                selected,tie=selection.winner(candidates)
                costs['selection_steps']+=1;costs['tied_best_steps']+=int(tie)
                chosen=candidates[selected if selected is not None else 0]
                records.append({'step':step,'sequence_before':state.sequence,'input_fingerprint':sample.base.encoded.input_fingerprint,'legal_actions':int(mask.sum()),'request':chosen['request'],'decision':chosen['decision'],'proposals':candidates,'selected_proposal_rank':selected,'best_value_tied':tie})
                print(label,'STEP',step,'PROPOSALS',len(candidates),'SELECTED',selected,'TIE',tie,flush=True)
                if selected is None:status='PACKING_REJECTED';break
                state=successors[selected]
            torch.cuda.synchronize()
            costs['generation_seconds']=time.perf_counter()-started
            result={'model':label,'attempt_index':attempt_index,'seed':sampler.paired_seed(ROOT,attempt_index),'checkpoint_sha256':entry['sha256'],'migration':migration,'status':status,'sequence':state.sequence,'accepted_mutations':len(state.mutation_history),'budget':budget,'trajectory':records,'costs':costs,'strategy':'POLICY_VALUE4_GPU1_V1','value_guidance':True,'physical_gpu_id':1}
            if formal:
                result.update(root_id=ROOT,source_context_id=cid,scaffold_static_id=static['scaffold_static_id'],initial_sequence=seq,
                    sampling_protocol_sha256=B.name,raw_evidence_sha256={p.name:sha(p) for p in sorted((out/'raw_packing_evidence').glob('*.json'))})
            results.append(result)
            temporary=out/(label+'.json.tmp');temporary.write_text(json.dumps(result,indent=2));os.replace(temporary,completed)
            del model,provider,output;torch.cuda.empty_cache()
    for p,h in inputs.items():
        if sha(p)!=h:raise ValueError('Input modified during smoke: '+p)
    return {'status':'REAL_NON_TEST_TRAJECTORIES_MEASURED_NOT_FORMAL_READY','root_id':ROOT,'results':[{k:v for k,v in r.items() if k!='trajectory'} for r in results],'multi_step_observed':any(r['accepted_mutations']>=2 for r in results),'gpu_used':True,'physical_gpu_id':1,'training_started':False,'test_generation_started':False,'mcts_executed':False,'value_guidance':True,'attempts_per_model':1,'limitations':['One TRAIN root, not formal evaluation','Packing rejection is an outcome, not a request to resample','Terminal evaluation evidence adapter not validated','Structural similarity and historical test-use review still required']}

if __name__=='__main__':raise SystemExit('Use top-level start.py only')
