#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
DRIVER="$PROJECT/scripts/diagnostics/run_r2v_r4_wave0_tier_a_gpu_search.py"
PID_FILE="$OUT/121R2V_R4_wave0_tier_a.pid"
NOHUP_LOG="$OUT/121R2V_R4_wave0_tier_a.nohup"
cd "$PROJECT"
[[ -f "$DRIVER" ]] || { echo "MISSING=$DRIVER" >&2; exit 145; }

"$PYTHON" - "$DRIVER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
old="""root_by={str(x['root_id']):x for x in roots['roots']};context_by={str(x['context_id']):x for x in verified['contexts']}
 samples=load_real_packing_policy_value_samples(context_artifact=context_path,verified_context_artifact=verified_path,packing_seed_root_artifact=roots_path,packing_feature_artifact=features_path,field_artifact=field_path,scaffold_root=scaffold)
 sample_by={str(x.base.root_id):x for x in samples};wanted=[str(x['root_id']) for x in rows]
 if any(x not in root_by or x not in sample_by for x in wanted):raise RuntimeError('Tier A activation is not bound to packing roots/model inputs')"""
new="""root_by_context={str(x['context_id']):x for x in roots['roots']};context_by={str(x['context_id']):x for x in verified['contexts']}
 samples=load_real_packing_policy_value_samples(context_artifact=context_path,verified_context_artifact=verified_path,packing_seed_root_artifact=roots_path,packing_feature_artifact=features_path,field_artifact=field_path,scaffold_root=scaffold)
 sample_by_context={str(x.base.context_id):x for x in samples};wanted=[str(x['root_id']) for x in rows]
 if any(str(x['context_id']) not in root_by_context or str(x['context_id']) not in sample_by_context for x in rows):raise RuntimeError('Tier A verified context is not bound to packing root/model input')"""
if old not in s:raise RuntimeError('Tier A identity anchor absent')
s=s.replace(old,new)
old2="""rid=str(row['root_id']);root=root_by[rid];cid=str(root['context_id']);ctx=context_by[cid];source=str(ctx['source_context_id'])
  state=root['initial_mcts_state'];task={'task_id':'generation4-wave0-'+rid,'root_id':rid,'context_id':cid,'scaffold_id':str(root['scaffold_id']),'pose_id':source,'initial_state':state,'known_root_value_target':0.0}
  trees.append(PackingPUCTTree(task=task,root_record=root,verified_context=ctx"""
new2="""rid=str(row['root_id']);cid=str(row['context_id']);packing_root=root_by_context[cid];ctx=context_by[cid];source=str(ctx['source_context_id'])
  state=packing_root['initial_mcts_state'];root={**packing_root,'root_id':rid};task={'task_id':'generation4-wave0-'+rid,'root_id':rid,'context_id':cid,'scaffold_id':str(packing_root['scaffold_id']),'pose_id':source,'initial_state':state,'known_root_value_target':0.0}
  trees.append(PackingPUCTTree(task=task,root_record=root,verified_context=ctx"""
if old2 not in s:raise RuntimeError('Tier A tree construction anchor absent')
s=s.replace(old2,new2)
old3="sample_by[str(tree.task['root_id'])]"
new3="sample_by_context[str(tree.task['context_id'])]"
if old3 not in s:raise RuntimeError('Tier A model sample lookup anchor absent')
s=s.replace(old3,new3)
p.write_text(s)
PY

"$PYTHON" -m py_compile "$DRIVER"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 &
PID=$!;printf '%s\n' "$PID" >"$PID_FILE"
cat > "$OUT/121R2V_R4_R1_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_R1_LAUNCH_STATUS=PASS
TIER_A_IDENTITY_REBOUND_BY_VERIFIED_CONTEXT=true
PORTFOLIO_ROOT_ID_PRESERVED_AS_TREE_IDENTITY=true
BACKGROUND_WAVE0_TIER_A_GPU_SEARCH_RELAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R4_R1_LAUNCH_SUMMARY.txt"
