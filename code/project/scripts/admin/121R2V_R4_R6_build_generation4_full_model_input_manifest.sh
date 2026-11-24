#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
RESULT="$OUT/121R2V_R4_R6_generation4_full_model_inputs.json"
cd "$PROJECT"

"$PYTHON" - "$PROJECT" "$RESULT" <<'PY'
import hashlib,json,sys
from pathlib import Path
import numpy as np
from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder
from foldbindrl.pose.rigid_transform import Matrix3,RigidTransform

project=Path(sys.argv[1]);result_path=Path(sys.argv[2])
cfg=json.loads((project/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts']
source=json.loads((project/a['context']).read_text());verified_path=project/'cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json';verified=json.loads(verified_path.read_text())
feature_path=project/'cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json';features=json.loads(feature_path.read_text())
portfolio=json.loads((project/'cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json').read_text());activation=json.loads((project/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text())
field_path=project/a['field'];field=FieldCache(field_path.parent).load(field_path.stem);anchors=[{'interaction_kind':x.interaction_kind.value,'partner_amino_acids':list(x.partner_amino_acids),'position':list(x.position.as_tuple()),'direction':list(x.direction.as_tuple()) if x.direction else None,'weight':x.weight,'distance_tolerance':x.distance_tolerance,'angular_tolerance_degrees':x.angular_tolerance_degrees} for x in field.anchors]
contexts={str(x['context_id']):x for x in source['contexts']};statics={str(x['scaffold_static_id']):x for x in source['scaffolds']};vby={str(x['context_id']):x for x in verified['contexts']};fby={str(x['context_id']):x for x in features['records']};pby={str(x['root_id']):x for x in portfolio['roots']}
loader=StructureLoader();encoder=PolicyValueInputEncoder();cache={};records=[];scaffold_root=project/a['scaffold_root']
for v in verified['contexts']:
 cid=str(v['context_id']);sid0=str(v['source_context_id']);ctx=contexts[sid0];static=statics[str(ctx['scaffold_static_id'])];sid=str(static['scaffold_id']);seq=str(v['parent_sequence'])
 if sid not in cache:
  path=(scaffold_root/str(static['relative_path'])).resolve()
  if sha256_file(path)!=str(static['structure_sha256']):raise RuntimeError('scaffold identity differs')
  cache[sid]=tuple(Vector3(*(float(z) for z in r['CA'].coord)) for r in loader.load(path).first_model[str(static['chain_id'])].get_residues() if 'CA' in r)
 rigid=ctx['rigid_body_transform'];transform=RigidTransform(Matrix3(tuple(tuple(float(z) for z in row) for row in rigid['rotation'])),Vector3(*(float(z) for z in rigid['translation'])));coords=[list(transform.apply_position(z).as_tuple()) for z in cache[sid]]
 base=encoder.encode(sequence=seq,parent_sequence=seq,residue_roles=static['residue_roles'],legal_action_mask=static['legal_action_mask'],interaction_opportunity=ctx['interaction_opportunity'],binder_coordinates=coords,target_anchors=anchors,rotation=rigid['rotation'],translation=rigid['translation'],interface_separation=float(ctx['interface_separation']),minimum_distance=float(ctx['minimum_distance']),contacting_scaffold_atom_count=int(ctx['contacting_scaffold_atom_count']),normalized_coarse_score=float(ctx['normalized_coarse_score']),remaining_budget=4,initial_budget=4,mutation_history=[])
 f=fby[cid];proposal=np.asarray(v['mcts_queryable_action_mask'],dtype=np.bool_)&base.legal_action_mask;packing=np.asarray(f['packing_action_mask'],dtype=np.bool_)
 if proposal.shape!=(len(seq),20) or packing.shape!=(len(seq),20) or not proposal.any():raise RuntimeError('Generation4 action view differs')
 records.append({'context_id':cid,'source_context_id':sid0,'scaffold_id':sid,'sequence_length':len(seq),'input_fingerprint':str(base.input_fingerprint),'packing_feature_fingerprint':str(f['dynamic_feature_fingerprint']),'policy_action_view_fingerprint':str(v['mcts_queryable_action_mask_fingerprint']),'proposal_action_count':int(proposal.sum()),'packing_supported_action_count':int(packing.sum()),'packing_features_current':True})
wave=[x for x in activation['activations'] if x['root_tier']=='TIER_A_VERIFIED_PRIMARY'];selected=[]
for x in wave:
 p=pby[str(x['root_id'])];selected.append(str(p['verified_context_id']))
if len(selected)!=4 or any(x not in {r['context_id'] for r in records} for x in selected):raise RuntimeError('Wave0 Tier A full-input coverage differs')
core={'contract':'generation4-full-policy-value-model-input-manifest-v1','generation':4,'verified_context_artifact_sha256':verified_path.stem,'packing_feature_artifact_sha256':feature_path.stem,'context_count':len(records),'wave0_tier_a_context_ids':selected,'wave0_tier_a_covered_count':4,'records':records,'terminal_information_used':False};payload=json.dumps(core,sort_keys=True,separators=(',',':')).encode();digest=hashlib.sha256(payload).hexdigest();root=project/'cache/generation4_policy_value_model_inputs';root.mkdir(parents=True,exist_ok=True);dest=root/(digest+'.json');dest.write_bytes(payload) if not dest.exists() else None
result={'status':'PASS','contract':'stage121r2v-r4-r6-full-model-input-manifest-v1','artifact':str(dest),'artifact_sha256':digest,'context_count':len(records),'wave0_tier_a_covered_count':4,'gpu_search_executed':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R2V_R4_R7_EXECUTE_NATIVE_GENERATION4_TIER_A_GPU_SEARCH'};result_path.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
PY

cat > "$OUT/121R2V_R4_R6_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_R6_STATUS=PASS
GENERATION4_FULL_MODEL_INPUT_MANIFEST_READY=true
CONTEXT_COUNT=10
WAVE0_TIER_A_COVERED_COUNT=4
TERMINAL_INFORMATION_USED=false
GPU_SEARCH_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R2V_R4_R7_EXECUTE_NATIVE_GENERATION4_TIER_A_GPU_SEARCH
EOF
cat "$OUT/121R2V_R4_R6_SUMMARY.txt"
cat "$RESULT"
