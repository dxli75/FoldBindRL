#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:?}; PYTHON=${PYTHON:?}; MKDSSP=${MKDSSP:?}
BOLTZ_PY=${BOLTZ_PY:?}; BOLTZ=${BOLTZ:?}; BOLTZ_CACHE=${BOLTZ_CACHE:?}
VERIFIED=${VERIFIED_CONTEXT_OVERRIDE:?}
PHYSICAL_GPU_ID=${PHYSICAL_GPU_ID:-3}; MIN_FREE_MIB=${BOLTZ2_MIN_FREE_MIB:-11000}
CONFIG=${CONFIG:-$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json}
R27=/tmp/a_x/121R3G_B_B_R27_terminal_portfolio.json
ESM_WP_SUM=/tmp/a_x/121R3G_B_B_R27_esmfold_workplan.summary.json
ESM_RUN_SUM=/tmp/a_x/121R3G_B_B_R27_esmfold_run.summary.json
STDERR=/tmp/a_x/121R3G_B_B_R28_R1.stderr
MONOMER_SUM=/tmp/a_x/121R3G_B_B_R28_R1_monomer_gate.summary.json
BOLTZ_WP_SUM=/tmp/a_x/121R3G_B_B_R28_R1_boltz_workplan.summary.json
test -f "$R27" && test -f "$ESM_WP_SUM" && test -f "$ESM_RUN_SUM" && test -f "$CONFIG" && test -f "$VERIFIED"
readcfg(){ "$PYTHON" - "$CONFIG" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split('.'): d=d[k]
print(d)
PY
}
PORTFOLIO=$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio"])' "$R27")
ESM_WP=$($PYTHON -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["status"]=="PASS";print(d["cache_path"])' "$ESM_WP_SUM")
ESM_RUN=$($PYTHON -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["status"]=="PASS";print(d["cache_path"])' "$ESM_RUN_SUM")
CONTEXT="$PROJECT/$(readcfg artifacts.context)"
METRIC="$PROJECT/$(readcfg artifacts.metric_source_workplan)"
SCAFFOLD="$PROJECT/$(readcfg artifacts.scaffold_root)"
TARGET_MANIFEST="$PROJECT/$(readcfg artifacts.target_manifest)"
"$PYTHON" "$PROJECT/scripts/data/evaluate_mcts_portfolio_monomer_gate.py" \
 --project-root "$PROJECT" --portfolio "$PORTFOLIO" --esmfold-workplan "$ESM_WP" \
 --esmfold-run "$ESM_RUN" --context-artifact "$CONTEXT" \
 --verified-context-artifact "$VERIFIED" --metric-source-workplan "$METRIC" \
 --scaffold-root "$SCAFFOLD" --mkdssp "$MKDSSP" --expected-candidate-count 38 --write \
 > "$MONOMER_SUM" 2> "$STDERR"
MONOMER=$($PYTHON -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["status"]=="PASS";assert d["candidate_count"]==38;assert d["monomer_gate_pass_count"]>0;print(d["cache_path"])' "$MONOMER_SUM")
PASS_COUNT=$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$MONOMER_SUM")
"$PYTHON" "$PROJECT/scripts/data/build_mcts_portfolio_boltz2_workplan.py" \
 --project-root "$PROJECT" --monomer-gate-artifact "$MONOMER" \
 --metric-source-workplan "$METRIC" --target-manifest "$TARGET_MANIFEST" \
 --expected-candidate-count "$PASS_COUNT" --write > "$BOLTZ_WP_SUM" 2>> "$STDERR"
BOLTZ_WP=$($PYTHON -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d["status"]=="PASS";print(d["cache_path"])' "$BOLTZ_WP_SUM")
FREE_MIB=$(nvidia-smi -i "$PHYSICAL_GPU_ID" --query-gpu=memory.free --format=csv,noheader,nounits | tr -d ' ')
if test "$FREE_MIB" -lt "$MIN_FREE_MIB"; then echo "GPU free memory $FREE_MIB MiB is below $MIN_FREE_MIB MiB" >&2; exit 145; fi
cat > /tmp/a_x/121R3G_B_B_R28_R1_boltz2_background_runner.sh <<EOF
#!/usr/bin/env bash
set -euo pipefail
export CUDA_VISIBLE_DEVICES=$PHYSICAL_GPU_ID
"$PYTHON" "$PROJECT/scripts/run/run_boltz2_complex_workplan.py" \\
 --project-root "$PROJECT" --workplan "$BOLTZ_WP" --boltz-python "$BOLTZ_PY" \\
 --boltz-executable "$BOLTZ" --boltz-cache "$BOLTZ_CACHE" \\
 --work-root /tmp/a_x/121R3G_B_B_R28_R1_boltz2_work --physical-gpu-id "$PHYSICAL_GPU_ID" \\
 --task-limit 0 --timeout 43200 --write \\
 > /tmp/a_x/121R3G_B_B_R28_R1_boltz2_run.summary.json 2>> "$STDERR"
"$PYTHON" - /tmp/a_x/121R3G_B_B_R28_R1_boltz2_run.summary.json > /tmp/a_x/121R3G_B_B_R28_R1_BOLTZ2_SUMMARY.txt <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if d.get('status')!='PASS': raise SystemExit(1)
print('STAGE_121R3G_B_B_R28_R1_BOLTZ2_STATUS=PASS')
print('BOLTZ2_TASK_COUNT='+str(d.get('selected_task_count',d.get('total_workplan_task_count'))))
print('BOLTZ2_EXECUTED_COUNT='+str(d.get('prediction_request_count_executed')))
print('BOLTZ2_RUN='+str(d['cache_path']))
print('NEXT_STAGE=121R3G_B_B_R29_BUILD_INTERFACE_REWARD_AND_FANOUT_BACKUP')
PY
EOF
chmod 750 /tmp/a_x/121R3G_B_B_R28_R1_boltz2_background_runner.sh
nohup bash /tmp/a_x/121R3G_B_B_R28_R1_boltz2_background_runner.sh > /tmp/a_x/121R3G_B_B_R28_R1.nohup 2>&1 &
PID=$!; echo "$PID" > /tmp/a_x/121R3G_B_B_R28_R1.pid
cat <<EOF
STAGE_121R3G_B_B_R28_R1_LAUNCH_STATUS=PASS
MONOMER_REFERENCE_BINDING_SCOPE=MONOMER_REFERENCE_ONLY_NOT_PACKING_VERIFICATION
PHYSICAL_PACKING_LABELS_FABRICATED=false
MONOMER_GATE_COMPLETE=true
MONOMER_CANDIDATE_COUNT=38
MONOMER_GATE_PASS_COUNT=$PASS_COUNT
BACKGROUND_BOLTZ2_LAUNCHED=true
PID=$PID
PID_FILE=/tmp/a_x/121R3G_B_B_R28_R1.pid
NOHUP_LOG=/tmp/a_x/121R3G_B_B_R28_R1.nohup
MONOMER_GATE=$MONOMER
BOLTZ2_WORKPLAN=$BOLTZ_WP
FREE_MIB_AT_LAUNCH=$FREE_MIB
MINIMUM_FREE_MIB=$MIN_FREE_MIB
PRODUCTION_WAVE1_STARTED=false
TRAINING_EXECUTED=false
NEXT_STAGE_AFTER_PASS=121R3G_B_B_R29_BUILD_INTERFACE_REWARD_AND_FANOUT_BACKUP
EOF
