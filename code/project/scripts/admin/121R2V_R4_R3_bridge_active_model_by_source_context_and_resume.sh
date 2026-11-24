#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
DRIVER="$PROJECT/scripts/diagnostics/run_r2v_r4_wave0_tier_a_gpu_search.py"
PID_FILE="$OUT/121R2V_R4_wave0_tier_a.pid"
NOHUP_LOG="$OUT/121R2V_R4_wave0_tier_a.nohup"
cd "$PROJECT"

"$PYTHON" - "$DRIVER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
old="""root_by_context={str(x['context_id']):x for x in roots['roots']};context_by={str(x['context_id']):x for x in verified['contexts']}
 samples=load_real_packing_policy_value_samples(context_artifact=context_path,verified_context_artifact=verified_path,packing_seed_root_artifact=roots_path,packing_feature_artifact=features_path,field_artifact=field_path,scaffold_root=scaffold)
 sample_by_context={str(x.base.context_id):x for x in samples};wanted=[str(x['root_id']) for x in rows]
 if any(str(portfolio_by_root[str(x['root_id'])]['verified_context_id']) not in root_by_context or str(portfolio_by_root[str(x['root_id'])]['verified_context_id']) not in sample_by_context for x in rows):raise RuntimeError('Portfolio verified context is not bound to packing root/model input')"""
new="""context_by={str(x['context_id']):x for x in verified['contexts']}
 root_by_source={str(context_by[str(x['context_id'])]['source_context_id']):x for x in roots['roots']}
 samples=load_real_packing_policy_value_samples(context_artifact=context_path,verified_context_artifact=verified_path,packing_seed_root_artifact=roots_path,packing_feature_artifact=features_path,field_artifact=field_path,scaffold_root=scaffold)
 sample_by_source={str(context_by[str(x.base.context_id)]['source_context_id']):x for x in samples};wanted=[str(x['root_id']) for x in rows]
 if any(str(portfolio_by_root[str(x['root_id'])]['source_context_id']) not in root_by_source or str(portfolio_by_root[str(x['root_id'])]['source_context_id']) not in sample_by_source for x in rows):raise RuntimeError('Portfolio source context is not bound to active-model packing input')"""
if old not in s:raise RuntimeError('active model mapping anchor absent')
s=s.replace(old,new)
old2="""rid=str(row['root_id']);portfolio_root=portfolio_by_root[rid];cid=str(portfolio_root['verified_context_id']);packing_root=root_by_context[cid];ctx=context_by[cid];source=str(portfolio_root['source_context_id'])
  if str(ctx['source_context_id'])!=source or str(row['context_id'])!=source:raise RuntimeError('Portfolio/source/verified context binding differs')"""
new2="""rid=str(row['root_id']);portfolio_root=portfolio_by_root[rid];source=str(portfolio_root['source_context_id']);packing_root=root_by_source[source];cid=str(packing_root['context_id']);ctx=context_by[cid]
  if str(ctx['source_context_id'])!=source or str(row['context_id'])!=source:raise RuntimeError('Portfolio/activation/active-model source context binding differs')"""
if old2 not in s:raise RuntimeError('source bridge tree anchor absent')
s=s.replace(old2,new2)
old3="sample_by_context[str(tree.task['context_id'])]"
new3="sample_by_source[str(tree.context['source_context_id'])]"
if old3 not in s:raise RuntimeError('source bridge sample anchor absent')
s=s.replace(old3,new3)
p.write_text(s)
PY

"$PYTHON" -m py_compile "$DRIVER"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 &
PID=$!;printf '%s\n' "$PID" >"$PID_FILE"
cat > "$OUT/121R2V_R4_R3_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_R3_LAUNCH_STATUS=PASS
GENERATION4_VERIFIED_SHA256=9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89
ACTIVE_MODEL_VERIFIED_SHA256=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
SOURCE_CONTEXT_COMPATIBILITY_BRIDGE=true
PORTFOLIO_ROOT_ID_PRESERVED_AS_TREE_IDENTITY=true
BACKGROUND_WAVE0_TIER_A_GPU_SEARCH_RELAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R4_R3_LAUNCH_SUMMARY.txt"
