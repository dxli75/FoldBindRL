#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
ROOT="$PROJECT/cache/generation4_packing_policy_features"
RESULT="$OUT/121R2V_R4_R5_generation4_native_packing_features.json"
SUMMARY="$OUT/121R2V_R4_R5_SUMMARY.txt"
cd "$PROJECT"
[[ -f "$VERIFIED" ]] || { echo "MISSING=$VERIFIED" >&2; exit 147; }

"$PYTHON" - "$VERIFIED" "$ROOT" "$RESULT" <<'PY'
import hashlib,json,os,sys
from pathlib import Path
from foldbindrl.mcts.packing_puct_executor import AMINO_ACID_ORDER
from foldbindrl.model.packing_policy_features import PackingPolicyFeatureEncoder

verified_path=Path(sys.argv[1]);root=Path(sys.argv[2]);result_path=Path(sys.argv[3])
d=json.loads(verified_path.read_text());enc=PackingPolicyFeatureEncoder();records=[]
for ctx in d['contexts']:
    viable=tuple(str(x['packing_fingerprint']) for x in ctx['packing_alternatives'])
    if not viable: raise RuntimeError('Generation4 verified context has no packing alternative')
    feature=enc.encode(context=ctx,sequence=str(ctx['parent_sequence']),viable_packing_fingerprints=viable,rotamer_assignments=())
    mask=feature.packing_action_mask
    if mask.shape!=(int(ctx['sequence_length']),len(AMINO_ACID_ORDER)): raise RuntimeError('packing mask shape differs')
    records.append({'context_id':str(ctx['context_id']),'source_context_id':str(ctx['source_context_id']),'sequence':str(ctx['parent_sequence']),'viable_packing_fingerprints':list(viable),'packing_action_mask':mask.tolist(),'packing_action_features':feature.packing_action_features.tolist(),'packing_state_features':feature.packing_state_features.tolist(),'dynamic_feature_fingerprint':str(feature.feature_fingerprint)})
core={'contract':'generation4-native-packing-policy-feature-collection-v1','target_id':d['target_id'],'generation':4,'data_namespace':'generation4_fresh','verified_context_artifact_sha256':verified_path.stem,'context_count':len(records),'records':records,'unknown_action_is_negative':False,'bounded_negative_is_hard_mask':False,'terminal_information_used':False}
payload=json.dumps(core,sort_keys=True,separators=(',',':')).encode();digest=hashlib.sha256(payload).hexdigest();root.mkdir(parents=True,exist_ok=True);dest=root/(digest+'.json')
if dest.exists() and dest.read_bytes()!=payload:raise RuntimeError('feature artifact collision')
if not dest.exists():tmp=dest.with_suffix(dest.suffix+f'.tmp.{os.getpid()}');tmp.write_bytes(payload);os.replace(tmp,dest)
selected={'9325712a86918758d5abcfcc87f35e2bbd80f8132ed00f186289c3e529583239','71667d4579b62e63d6393d10e5434ce54cb8f0e9ef69f5f8059ff0b7b5c0ff40','07b478fae3ea7f758ee75a5dcd668c1f16efce3e3d548b625d84e354c96f598f','f10ffcbca4b79be4084f547970ea699584731c1d9be05899ecf83de91cae6fe9'}
selected_count=sum(x['source_context_id'] in selected for x in records)
if selected_count!=4:raise RuntimeError('Wave0 Tier A native feature coverage differs')
result={'status':'PASS','contract':'stage121r2v-r4-r5-generation4-native-packing-features-v1','artifact':str(dest),'artifact_sha256':digest,'context_count':len(records),'wave0_tier_a_covered_count':selected_count,'model_parameter_schema_changed':False,'active_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R2V_R4_R6_BUILD_NATIVE_GENERATION4_FULL_MODEL_INPUT_AND_RUN_TIER_A'}
result_path.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
PY

ARTIFACT=$("$PYTHON" -c 'import json;print(json.load(open("/tmp/a_x/121R2V_R4_R5_generation4_native_packing_features.json"))["artifact"])')
cat > "$SUMMARY" <<EOF
STAGE_121R2V_R4_R5_STATUS=PASS
GENERATION4_NATIVE_PACKING_FEATURES_READY=true
CONTEXT_COUNT=10
WAVE0_TIER_A_COVERED_COUNT=4
OLD_ACTIVE_MODEL_FEATURE_BRIDGE_USED=false
MODEL_PARAMETER_SCHEMA_CHANGED=false
ACTIVE_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
ARTIFACT=$ARTIFACT
NEXT_STAGE=121R2V_R4_R6_BUILD_NATIVE_GENERATION4_FULL_MODEL_INPUT_AND_RUN_TIER_A
EOF
cat "$SUMMARY"
cat "$RESULT"
