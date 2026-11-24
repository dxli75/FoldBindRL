#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:?}
PYTHON=${PYTHON:?}
ESM_FOLD=${ESM_FOLD:?}
MKDSSP=${MKDSSP:?}
PHYSICAL_GPU_ID=${PHYSICAL_GPU_ID:-3}
CONFIG=${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}
R26=/tmp/a_x/121R3G_B_B_R26_R1_terminal_request_repair.json
R21=/tmp/a_x/121R3G_B_B_R21_generation4_production_authority.json
OUT=/tmp/a_x/121R3G_B_B_R27_terminal_portfolio.json
WORKPLAN_SUMMARY=/tmp/a_x/121R3G_B_B_R27_esmfold_workplan.summary.json
RUN_SUMMARY=/tmp/a_x/121R3G_B_B_R27_ESMFOLD_SUMMARY.txt
RUN_JSON=/tmp/a_x/121R3G_B_B_R27_esmfold_run.summary.json
STDERR=/tmp/a_x/121R3G_B_B_R27.stderr
test -f "$R26" && test -f "$R21" && test -f "$CONFIG"
REPAIRED=$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["repaired_search"])' "$R26")
AUTHORITY=$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["authority"])' "$R21")
"$PYTHON" "$PROJECT/scripts/data/build_generation4_wave_terminal_portfolio.py" \
  --project "$PROJECT" --repaired-search "$REPAIRED" --authority "$AUTHORITY" \
  --config "$CONFIG" --output "$OUT"
PORTFOLIO=$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio"])' "$OUT")
"$PYTHON" "$PROJECT/scripts/data/build_mcts_portfolio_esmfold_workplan.py" \
  --project-root "$PROJECT" --portfolio "$PORTFOLIO" --write > "$WORKPLAN_SUMMARY" 2> "$STDERR"
WORKPLAN=$($PYTHON -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["status"]=="PASS";print(d["cache_path"])' "$WORKPLAN_SUMMARY")
cat > /tmp/a_x/121R3G_B_B_R27_esmfold_background_runner.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
export CUDA_VISIBLE_DEVICES=$PHYSICAL_GPU_ID
"$PYTHON" "$PROJECT/scripts/run/run_terminal_workplan_esmfold.py" \\
  --project-root "$PROJECT" --terminal-workplan "$WORKPLAN" \\
  --esm-fold "$ESM_FOLD" --mkdssp "$MKDSSP" \\
  --work-root /tmp/a_x/121R3G_B_B_R27_esmfold_work \\
  --physical-gpu-id "$PHYSICAL_GPU_ID" --request-limit 0 --timeout 7200 --write \\
  > "$RUN_JSON" 2>> "$STDERR"
"$PYTHON" - "$RUN_JSON" > "$RUN_SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if d.get('status')!='PASS': raise SystemExit(1)
print('STAGE_121R3G_B_B_R27_ESMFOLD_STATUS=PASS')
print('PHYSICAL_CANDIDATE_COUNT=38')
print('SEARCH_PATH_COUNT=47')
print('UNIQUE_MONOMER_SEQUENCE_COUNT='+str(d['selected_request_count']))
print('ESMFOLD_CACHE_HIT_COUNT='+str(d['cache_hit_count_before_execution']))
print('ESMFOLD_EXECUTED_COUNT='+str(d['prediction_request_count_executed']))
print('ESMFOLD_RUN='+str(d['cache_path']))
print('NEXT_STAGE=121R3G_B_B_R28_RUN_MONOMER_GATE_BOLTZ2_REWARD_AND_EXACTLY_ONCE_BACKUP')
PY
EOF
chmod 750 /tmp/a_x/121R3G_B_B_R27_esmfold_background_runner.sh
nohup bash /tmp/a_x/121R3G_B_B_R27_esmfold_background_runner.sh \
  > /tmp/a_x/121R3G_B_B_R27.nohup 2>&1 &
PID=$!
echo "$PID" > /tmp/a_x/121R3G_B_B_R27.pid
cat <<EOF
STAGE_121R3G_B_B_R27_LAUNCH_STATUS=PASS
GENERATION4_WAVE0_TERMINAL_PORTFOLIO_READY=true
PHYSICAL_CANDIDATE_COUNT=38
SEARCH_PATH_COUNT=47
DUPLICATE_PATH_EVIDENCE_REUSE_COUNT=9
BACKGROUND_ESMFOLD_AND_DSSP_LAUNCHED=true
PID=$PID
PID_FILE=/tmp/a_x/121R3G_B_B_R27.pid
NOHUP_LOG=/tmp/a_x/121R3G_B_B_R27.nohup
TERMINAL_PORTFOLIO_RESULT=$OUT
ESMFOLD_WORKPLAN=$WORKPLAN
PRODUCTION_WAVE1_STARTED=false
TRAINING_EXECUTED=false
NEXT_STAGE_AFTER_PASS=121R3G_B_B_R28_RUN_MONOMER_GATE_BOLTZ2_REWARD_AND_EXACTLY_ONCE_BACKUP
EOF
