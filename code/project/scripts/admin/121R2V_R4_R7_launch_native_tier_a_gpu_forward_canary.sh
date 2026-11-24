#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
BASE="$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"
RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r4_r7_native_tier_a_gpu_canary.py"
DRIVER="$PROJECT/scripts/diagnostics/launch_r2v_r4_r7_native_tier_a_gpu_canary.py"
PID_FILE="$OUT/121R2V_R4_R7.pid";NOHUP_LOG="$OUT/121R2V_R4_R7.nohup"
cd "$PROJECT"
cp "$BASE" "$RUNNER"

"$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
s=s.replace('for x in ("project","source","queryable","verified","mask","field","scaffold","receptor","index","audit","checkpoint","output"):p.add_argument("--"+x,required=True)', 'for x in ("project","source","queryable","verified","mask","field","scaffold","receptor","index","audit","checkpoint","output","native_feature"):p.add_argument("--"+x,required=True)')
old='contexts={str(x["context_id"]):x for x in source["contexts"]}; statics={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}; mask_by={str(x["context_id"]):x for x in masks["records"]}'
new=old+'; native=json.load(open(a.native_feature)); feature_by_source={str(x["source_context_id"]):x for x in native["records"]}'
if old not in s:raise RuntimeError('native feature load anchor absent')
s=s.replace(old,new)
old2='zeros4=np.zeros((*qmask.shape,4),dtype=np.float32); zeros7=np.zeros((7,),dtype=np.float32); pfp=digest({"contract":"unknown-queryable-packing-feature-v1","context_id":cid,"sequence":seq})'
new2='feature=feature_by_source[cid]; zeros4=np.asarray(feature["packing_action_features"],dtype=np.float32); zeros7=np.asarray(feature["packing_state_features"],dtype=np.float32); native_mask=np.asarray(feature["packing_action_mask"],dtype=np.bool_); pfp=str(feature["dynamic_feature_fingerprint"])'
if old2 not in s:raise RuntimeError('native feature tensor anchor absent')
s=s.replace(old2,new2)
old3='packing_action_mask=np.zeros_like(qmask),packing_action_features=zeros4'
new3='packing_action_mask=native_mask,packing_action_features=zeros4'
if old3 not in s:raise RuntimeError('native feature sample anchor absent')
s=s.replace(old3,new3)
p.write_text(s)
PY
"$PYTHON" -m py_compile "$RUNNER"

"$PYTHON" - "$DRIVER" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(r'''import json,os,subprocess
from pathlib import Path
def main():
 p=Path(os.environ['PROJECT']);out=Path('/tmp/a_x');cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];pack=cfg['on_demand_packing'];source=json.loads((p/a['context']).read_text());verified_path=p/'cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json';verified=json.loads(verified_path.read_text());portfolio=json.loads((p/'cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json').read_text());act=json.loads((p/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text());vby={x['context_id']:x for x in verified['contexts']};pby={x['root_id']:x for x in portfolio['roots']};rows=[x for x in act['activations'] if x['root_tier']=='TIER_A_VERIFIED_PRIMARY'];records=[]
 for row in rows:
  pr=pby[row['root_id']];v=vby[pr['verified_context_id']];records.append({'context_id':v['source_context_id'],'initial_sequence':v['parent_sequence'],'portfolio_root_id':row['root_id'],'unknown_queryable_action_mask':v['mcts_queryable_action_mask'],'unknown_queryable_action_mask_fingerprint':v['mcts_queryable_action_mask_fingerprint']})
 snaps=[]
 for i,start in enumerate((0,2)):
  q=out/f'121R2V_R4_R7_batch{i}.json';q.write_text(json.dumps({'records':records[start:start+2]})+'\n');r=out/f'121R2V_R4_R7_batch{i}_result.json';cmd=[os.environ['PYTHON'],str(p/'scripts/diagnostics/run_r2v_r4_r7_native_tier_a_gpu_canary.py'),'--project',str(p),'--source',str(p/a['context']),'--queryable',str(q),'--verified',str(verified_path),'--mask',str(p/'cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json'),'--field',str(p/a['field']),'--scaffold',str(p/a['scaffold_root']),'--receptor',pack['receptor'],'--index',pack['rotamer_index_artifact'],'--audit',pack['geometry_audit'],'--checkpoint',str(p/'checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt'),'--native_feature',str(p/'cache/generation4_packing_policy_features/2ae785166f6660bd3d8af3c3654fed71de8b06e608ce3c08e44d62d47a40faf4.json'),'--output',str(r)];run=subprocess.run(cmd,env={**os.environ,'CUDA_VISIBLE_DEVICES':'3'},capture_output=True,text=True);(out/f'121R2V_R4_R7_batch{i}.stderr').write_text(run.stderr)
  if run.returncode:raise RuntimeError(f'native Tier A batch {i} failed rc={run.returncode}')
  snaps.extend(json.loads(r.read_text())['snapshots'])
 if len(snaps)!=4:raise RuntimeError('native Tier A snapshot count differs')
 result={'status':'PASS','contract':'stage121r2v-r4-r7-native-tier-a-gpu-forward-v1','tier_a_tree_count':4,'gpu_forward_count':4,'initial_snapshot_count':4,'native_generation4_packing_features_used':True,'terminal_evaluation_executed':False,'native_backup_executed':False,'model_and_checkpoint_changed':False,'training_resumed':False,'snapshots':snaps,'next_stage':'121R2V_R4_R8_RESUME_TIER_A_TO_FOUR_SIMULATIONS'};(out/'121R2V_R4_R7_native_tier_a_gpu_canary.json').write_text(json.dumps(result,sort_keys=True)+'\n');(out/'121R2V_R4_R7_SUMMARY.txt').write_text('STAGE_121R2V_R4_R7_STATUS=PASS\nNATIVE_GENERATION4_TIER_A_GPU_FORWARD_COMPLETE=true\nTIER_A_TREE_COUNT=4\nGPU_FORWARD_COUNT=4\nINITIAL_SNAPSHOT_COUNT=4\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R2V_R4_R8_RESUME_TIER_A_TO_FOUR_SIMULATIONS\n')
if __name__=='__main__':main()
''')
PY
"$PYTHON" -m py_compile "$DRIVER"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 & PID=$!;echo "$PID" >"$PID_FILE"
cat > "$OUT/121R2V_R4_R7_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_R7_LAUNCH_STATUS=PASS
BACKGROUND_NATIVE_TIER_A_GPU_FORWARD_CANARY_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R4_R7_LAUNCH_SUMMARY.txt"
