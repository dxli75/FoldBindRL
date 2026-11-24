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
anchor="""activation=json.loads((project/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text())
 rows=[x for x in activation['activations'] if x['root_tier']=='TIER_A_VERIFIED_PRIMARY']"""
replacement="""activation=json.loads((project/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text())
 portfolio=json.loads((project/'cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json').read_text())
 portfolio_by_root={str(x['root_id']):x for x in portfolio['roots']}
 rows=[x for x in activation['activations'] if x['root_tier']=='TIER_A_VERIFIED_PRIMARY']"""
if anchor not in s:raise RuntimeError('portfolio insertion anchor absent')
s=s.replace(anchor,replacement)
old="""if any(str(x['context_id']) not in root_by_context or str(x['context_id']) not in sample_by_context for x in rows):raise RuntimeError('Tier A verified context is not bound to packing root/model input')"""
new="""if any(str(portfolio_by_root[str(x['root_id'])]['verified_context_id']) not in root_by_context or str(portfolio_by_root[str(x['root_id'])]['verified_context_id']) not in sample_by_context for x in rows):raise RuntimeError('Portfolio verified context is not bound to packing root/model input')"""
if old not in s:raise RuntimeError('verified context validation anchor absent')
s=s.replace(old,new)
old2="""rid=str(row['root_id']);cid=str(row['context_id']);packing_root=root_by_context[cid];ctx=context_by[cid];source=str(ctx['source_context_id'])"""
new2="""rid=str(row['root_id']);portfolio_root=portfolio_by_root[rid];cid=str(portfolio_root['verified_context_id']);packing_root=root_by_context[cid];ctx=context_by[cid];source=str(portfolio_root['source_context_id'])
  if str(ctx['source_context_id'])!=source or str(row['context_id'])!=source:raise RuntimeError('Portfolio/source/verified context binding differs')"""
if old2 not in s:raise RuntimeError('tree verified context anchor absent')
s=s.replace(old2,new2)
p.write_text(s)
PY

"$PYTHON" -m py_compile "$DRIVER"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 &
PID=$!;printf '%s\n' "$PID" >"$PID_FILE"
cat > "$OUT/121R2V_R4_R2_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_R2_LAUNCH_STATUS=PASS
AUTHORITATIVE_PORTFOLIO_VERIFIED_CONTEXT_BINDING=true
ACTIVATION_CONTEXT_ROLE=SOURCE_CONTEXT_ID
PACKING_CONTEXT_ROLE=VERIFIED_CONTEXT_ID
PORTFOLIO_ROOT_ID_PRESERVED_AS_TREE_IDENTITY=true
BACKGROUND_WAVE0_TIER_A_GPU_SEARCH_RELAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R4_R2_LAUNCH_SUMMARY.txt"
