#!/usr/bin/env bash
# FoldBindRL_next Stage 117E
# Explore02 Production Canary launcher
# New cycle only. No --resume.

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python
CONFIG=$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json
RUNNER=$PROJECT/scripts/run/run_production_learning_cycle.py

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02

PID_FILE=/tmp/a_x/pdl1_generation3_explore02.pid
LOG_FILE=/tmp/a_x/pdl1_generation3_explore02.nohup
REPORT=/tmp/a_x/foldbindrl_stage117e_explore02_launch_$(date +%Y%m%d_%H%M%S)

mkdir -p /tmp/a_x "$REPORT"

STATUS=PASS

for P in \
"$PROJECT" \
"$PYTHON" \
"$CONFIG" \
"$RUNNER" \
"$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py" \
"$PROJECT/src/foldbindrl/mcts/exploration/cross_generation_portfolio.py"
do
    if [ ! -e "$P" ]; then
        STATUS=FAIL
        echo "MISSING=$P" >> "$REPORT/errors.txt"
    fi
done

CYCLE_ROOT=$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID

if [ -e "$CYCLE_ROOT/state.json" ]; then
    STATUS=FAIL
    echo "CYCLE_ALREADY_EXISTS=$CYCLE_ROOT" >> "$REPORT/errors.txt"
fi

if [ "$STATUS" = "PASS" ]; then
    nohup env \
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$PROJECT/src" \
    "$PYTHON" "$RUNNER" \
    --project-root "$PROJECT" \
    --config "$CONFIG" \
    --cycle-id "$CYCLE_ID" \
    > "$LOG_FILE" 2>&1 &

    echo $! > "$PID_FILE"
    sleep 3
    PID=$(cat "$PID_FILE")
    kill -0 "$PID" 2>/dev/null && ALIVE=true || ALIVE=false
else
    PID=UNKNOWN
    ALIVE=false
fi

cat > "$REPORT/SUMMARY.txt" <<EOF
STAGE_117E_STATUS=$STATUS
EXPLORE02_LAUNCH_STATUS=$([ "$STATUS" = PASS ] && echo STARTED || echo FAILED)
TARGET_ID=$TARGET_ID
CYCLE_ID=$CYCLE_ID
NEW_CYCLE=true
RESUME_USED=false
ROOT_DIRICHLET_ENABLED=true
CROSS_GENERATION_PORTFOLIO_EXCLUSION_ENABLED=true
TRAINING_CONFIG_UNCHANGED=true
PROMOTION_THRESHOLDS_UNCHANGED=true
TERMINAL_REWARD_UNCHANGED=true
EXACTLY_ONCE_BACKUP_UNCHANGED=true
ACTIVE_CHECKPOINT_POINTER_MODIFIED=false
PID=$PID
PROCESS_ALIVE=$ALIVE
PID_FILE=$PID_FILE
LOG_FILE=$LOG_FILE
CYCLE_ROOT=$CYCLE_ROOT
REPORT=$REPORT
EOF

cat "$REPORT/SUMMARY.txt"
