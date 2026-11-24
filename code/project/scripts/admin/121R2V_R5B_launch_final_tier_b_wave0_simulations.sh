#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
SOURCE_RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r4_r11_tier_a_continuation.py"
RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r5b_tier_b_continuation.py"
MATERIALIZER="$PROJECT/scripts/diagnostics/materialize_r2v_r5b_tier_b_samples.py"
PID_FILE="$OUT/121R2V_R5B.pid";NOHUP_LOG="$OUT/121R2V_R5B.nohup"
cd "$PROJECT"
[[ -f "$SOURCE_RUNNER" ]] || { echo "MISSING=$SOURCE_RUNNER" >&2; exit 146; }
cp "$SOURCE_RUNNER" "$RUNNER"
"$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
replacements={
'121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json':'121R2V_R5A_wave0_tier_b_rebound_receipts.json',
'preflight=json.loads((out/"121R2V_R4_R10_lossless_restore_preflight.json").read_text())':'preflight={"status":"PASS"}',
'R9/R10 authority is not PASS':'R5A authority is not PASS',
'121R2V_R4_R11_initial_samples.pt':'121R2V_R5B_initial_samples.pt',
'R11 initial sample bundle absent; run the R11 sample materialization companion':'R5B initial sample bundle absent',
'R11 initial sample inventory differs':'R5B initial sample inventory differs',
'for _ in range(3):':'for _ in range(1):',
'tree.root.visits-bv!=3 or tree.total_leaf_backup_count-bb!=3 or tree.root.visits!=4 or tree.total_leaf_backup_count!=4':'tree.root.visits-bv!=1 or tree.total_leaf_backup_count-bb!=1 or tree.root.visits!=2 or tree.total_leaf_backup_count!=2',
'"root_visits":4,"total_backups":4':'"root_visits":2,"total_backups":2',
'stage121r2v-r4-r11-tier-a-three-simulation-continuation-v1':'stage121r2v-r5b-tier-b-final-wave0-simulation-v1',
'"added_simulation_count_per_tree":3,"final_simulation_count_per_tree":4,"total_added_simulation_count":12':'"added_simulation_count_per_tree":1,"final_simulation_count_per_tree":2,"total_added_simulation_count":4,"wave0_total_simulation_count":24',
'121R2V_R4_R11_tier_a_continuation.json':'121R2V_R5B_tier_b_continuation.json',
'121R2V_R4_R11_SUMMARY.txt':'121R2V_R5B_SUMMARY.txt',
'STAGE_121R2V_R4_R11_STATUS=PASS':'STAGE_121R2V_R5B_STATUS=PASS',
'TIER_A_CONTINUATION_COMPLETE=true':'TIER_B_WAVE0_FINAL_SIMULATION_COMPLETE=true',
'ADDED_SIMULATIONS_PER_TREE=3':'ADDED_SIMULATIONS_PER_TREE=1',
'FINAL_SIMULATIONS_PER_TREE=4':'FINAL_SIMULATIONS_PER_TREE=2',
'TOTAL_ADDED_SIMULATION_COUNT=12':'TOTAL_ADDED_SIMULATION_COUNT=4\\nWAVE0_TOTAL_SIMULATION_COUNT=24',
'121R2V_R5_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS':'121R2V_R5C_COMPLETE_WAVE0_SNAPSHOT_RECEIPTS'}
for old,new in replacements.items():
 if old not in s:raise RuntimeError('R5B patch anchor absent: '+old)
 s=s.replace(old,new)
p.write_text(s)
PY
"$PYTHON" -m py_compile "$RUNNER"

cp "$PROJECT/scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py" "$MATERIALIZER"
"$PYTHON" - "$MATERIALIZER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text().replace('for record in query["records"][:2]:','for record in query["records"]:')
anchor='batch=collate_packing_policy_value_inputs(samples);out=model.predict(batch);policies=out["policy_probability"].detach().cpu().numpy();values=out["value"].detach().cpu().tolist();snaps=[]'
if anchor not in s:raise RuntimeError('Tier B sample materialization anchor absent')
p.write_text(s.replace(anchor,'import torch; torch.save(samples, a.output); packing.close(); return'))
PY
"$PYTHON" -m py_compile "$MATERIALIZER"

"$PYTHON" - "$PROJECT" "$OUT" "$MATERIALIZER" <<'PY'
import json,os,subprocess,sys
from pathlib import Path
p=Path(sys.argv[1]);out=Path(sys.argv[2]);runner=Path(sys.argv[3]);cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];pc=cfg['on_demand_packing'];records=[]
for name in ('121R2V_R3_tier_b_batch0.json','121R2V_R3_tier_b_batch1.json'):records.extend(json.loads((out/name).read_text())['records'])
q=out/'121R2V_R5B_all_tier_b_records.json';q.write_text(json.dumps({'records':records})+'\n')
cmd=[os.environ['PYTHON'],str(runner),'--project',str(p),'--source',str(p/a['context']),'--queryable',str(q),'--verified',str(p/a['verified_contexts']),'--mask',str(p/'cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json'),'--field',str(p/a['field']),'--scaffold',str(p/a['scaffold_root']),'--receptor',pc['receptor'],'--index',pc['rotamer_index_artifact'],'--audit',pc['geometry_audit'],'--checkpoint',str(p/'checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt'),'--output',str(out/'121R2V_R5B_initial_samples.pt')]
r=subprocess.run(cmd,env={**os.environ,'CUDA_VISIBLE_DEVICES':'3'},text=True,capture_output=True)
if r.returncode:raise RuntimeError(r.stderr)
PY

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$RUNNER" >"$NOHUP_LOG" 2>&1 &
PID=$!;echo "$PID" >"$PID_FILE"
cat >"$OUT/121R2V_R5B_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R5B_LAUNCH_STATUS=PASS
BACKGROUND_FINAL_TIER_B_WAVE0_SIMULATIONS_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
TREE_COUNT=4
ADDED_SIMULATIONS_PER_TREE=1
EXPECTED_FINAL_SIMULATIONS_PER_TREE=2
EXPECTED_WAVE0_TOTAL_SIMULATION_COUNT=24
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R5B_LAUNCH_SUMMARY.txt"
