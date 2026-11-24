#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R3
# Resume Explore02 after Root Dirichlet Variable-length Adapter Fix
#
# 目的
# ----
# Stage 117E-R2 已修复 Root Dirichlet Noise（根节点狄利克雷噪声）
# 在 variable-length batch（可变长度批处理）中的 shape adapter（形状适配器）。
#
# 当前 Explore02 状态应为：
#
#   01_active_provider_audit = PASS
#   02_mcts_workplan         = PASS
#   03_gpu3_mcts_search      = FAIL
#
# 本脚本对同一个 cycle 使用 --resume：
#
#   g0002_c7d7164ba9d4_explore02
#
# 预期：
#
#   01 -> SKIP_PASS
#   02 -> SKIP_PASS
#   03 -> 重新执行
#   03B -> 执行 Cross-generation Portfolio Exclusion Index
#   04 -> 执行 Novel Terminal Portfolio
#   ...
#
# 本脚本不会：
# - 新建 Explore03；
# - 删除 Explore02 state；
# - 修改 model source；
# - 修改 terminal reward；
# - 修改 exactly-once backup；
# - 修改 training loss；
# - 修改 promotion threshold；
# - 修改 active checkpoint pointer。
#
# Quiet mode（精简模式）：
# 终端只打印关键 preflight、PID、日志路径和状态。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02

CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"

CYCLE_ROOT="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"
STATE="$CYCLE_ROOT/state.json"

PID_FILE=/tmp/a_x/pdl1_generation3_explore02_resume.pid
LOG_FILE=/tmp/a_x/pdl1_generation3_explore02_resume.nohup

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r3_explore02_resume_${STAMP}

mkdir -p "$REPORT" /tmp/a_x

STATUS=PASS
STATE_VERIFY_RC=-1
CLI_VERIFY_RC=-1
PROCESS_ALIVE=false
PID=""


# ============================================================================
# 1. Preflight
# ============================================================================

for REQUIRED in \
  "$PROJECT" \
  "$PYTHON" \
  "$CONFIG" \
  "$RUNNER" \
  "$STATE" \
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py" \
  "$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py" \
  "$PROJECT/src/foldbindrl/mcts/exploration/cross_generation_portfolio.py"
do
  if [ ! -e "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" \
      >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_EXECUTABLE=$PYTHON" \
    >> "$REPORT/preflight_errors.txt"
fi


# ============================================================================
# 2. Verify Explore02 failed exactly at Stage 03
#
# 不允许误 resume：
# - 其他 cycle；
# - 已经 PASS 的 cycle；
# - 失败在其他阶段的 cycle。
# ============================================================================

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$STATE" \
  "$CONFIG" \
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py" \
  "$REPORT/state_verification.json" <<'PY_STATE' \
  > "$REPORT/state_verification_stdout.log" \
  2> "$REPORT/state_verification_error.log"

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

state_path = Path(sys.argv[1])
config_path = Path(sys.argv[2])
gpu_search_path = Path(sys.argv[3])
report_path = Path(sys.argv[4])

state = json.loads(
    state_path.read_text(
        encoding="utf-8",
    )
)

config_sha = hashlib.sha256(
    config_path.read_bytes()
).hexdigest()

gpu_search_text = gpu_search_path.read_text(
    encoding="utf-8",
)

steps = state.get(
    "steps",
    {},
)

checks = {
    "cycle_id":
        state.get("cycle_id")
        == "g0002_c7d7164ba9d4_explore02",

    "target_id":
        state.get("target_id")
        == "pdl1_generic_v1",

    "cycle_failed":
        state.get("status")
        == "FAIL",

    "current_step_stage03":
        state.get("current_step")
        == "03_gpu3_mcts_search",

    "stage01_pass":
        steps.get(
            "01_active_provider_audit",
            {},
        ).get("status")
        == "PASS",

    "stage02_pass":
        steps.get(
            "02_mcts_workplan",
            {},
        ).get("status")
        == "PASS",

    "stage03_fail":
        steps.get(
            "03_gpu3_mcts_search",
            {},
        ).get("status")
        == "FAIL",

    "expected_shape_failure":
        "prior and legal_mask must have the same shape"
        in str(
            steps.get(
                "03_gpu3_mcts_search",
                {},
            ).get(
                "reason",
                "",
            )
        ),

    "config_hash_matches_state":
        state.get("config_sha256")
        == config_sha,

    "shape_adapter_present":
        "def _align_root_policy_and_effective_mask"
        in gpu_search_text,

    "effective_mask_includes_binder_valid":
        "binder_valid[:, None]"
        in gpu_search_text,

    "root_dirichlet_wiring_present":
        "mix_root_prior_with_dirichlet"
        in gpu_search_text,
}

ok = all(
    checks.values()
)

document = {
    "status":
        "PASS"
        if ok
        else "FAIL",
    "checks":
        checks,
    "starting_generation":
        state.get("starting_generation"),
    "starting_checkpoint_sha256":
        state.get(
            "starting_checkpoint_sha256"
        ),
    "config_sha256":
        config_sha,
}

report_path.write_text(
    json.dumps(
        document,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
    + "\n",
    encoding="utf-8",
)

print(
    json.dumps(
        {
            "status":
                document["status"],
            "failed_checks": [
                key
                for key, value
                in checks.items()
                if not value
            ],
        },
        ensure_ascii=False,
        sort_keys=True,
    )
)

raise SystemExit(
    0 if ok else 1
)
PY_STATE

  STATE_VERIFY_RC=$?

  if [ "$STATE_VERIFY_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi


# ============================================================================
# 3. Verify runner supports --resume
# ============================================================================

if [ "$STATUS" = PASS ]; then

  "$PYTHON" \
    "$RUNNER" \
    --help \
    > "$REPORT/runner_help.txt" \
    2> "$REPORT/runner_help_error.txt"

  HELP_RC=$?

  if [ "$HELP_RC" -ne 0 ]; then
    CLI_VERIFY_RC=1
    STATUS=FAIL
  elif grep -q -- "--resume" \
      "$REPORT/runner_help.txt"; then
    CLI_VERIFY_RC=0
  else
    CLI_VERIFY_RC=1
    STATUS=FAIL
    echo "RUNNER_DOES_NOT_DECLARE_RESUME=true" \
      >> "$REPORT/preflight_errors.txt"
  fi
fi


# ============================================================================
# 4. Ensure no stale Explore02 process is still alive
# ============================================================================

OLD_PID_FILE=/tmp/a_x/pdl1_generation3_explore02.pid

if [ "$STATUS" = PASS ] \
    && [ -s "$OLD_PID_FILE" ]; then

  OLD_PID=$(
    cat "$OLD_PID_FILE" \
      2>/dev/null
  )

  if [ -n "$OLD_PID" ] \
      && kill -0 "$OLD_PID" \
      2>/dev/null; then

    STATUS=FAIL

    echo "OLD_EXPLORE02_PROCESS_STILL_ALIVE=$OLD_PID" \
      >> "$REPORT/preflight_errors.txt"
  fi
fi


# ============================================================================
# 5. Record GPU3 state before resume
# ============================================================================

if command -v nvidia-smi \
    >/dev/null 2>&1; then

  nvidia-smi \
    -i 3 \
    --query-gpu=index,name,memory.used,memory.total,utilization.gpu \
    --format=csv,noheader \
    > "$REPORT/gpu3_before_resume.txt" \
    2> "$REPORT/gpu3_before_resume_error.txt" \
    || true
fi


# ============================================================================
# 6. Resume the SAME Explore02 cycle
#
# 关键：
# - 使用 --resume
# - cycle-id 不变
# - config 不变
# - 不删除 state
# ============================================================================

if [ "$STATUS" = PASS ]; then

  rm -f \
    "$PID_FILE" \
    "$LOG_FILE"

  (
    cd "$PROJECT" \
      2>/dev/null || true

    nohup env \
      CUDA_VISIBLE_DEVICES=3 \
      PYTHONPATH="$PROJECT/src" \
      "$PYTHON" \
      "$RUNNER" \
        --project-root "$PROJECT" \
        --config "$CONFIG" \
        --cycle-id "$CYCLE_ID" \
        --resume \
      > "$LOG_FILE" \
      2>&1 &

    echo $! \
      > "$PID_FILE"
  )

  if [ -s "$PID_FILE" ]; then
    PID=$(
      cat "$PID_FILE"
    )
  fi

  sleep 4

  if [ -n "$PID" ] \
      && kill -0 "$PID" \
      2>/dev/null; then

    PROCESS_ALIVE=true

  else

    PROCESS_ALIVE=false

    # 如果进程短时间内退出，检查是否立即 FAIL。
    if grep -q '"status": "FAIL"' \
        "$LOG_FILE" \
        2>/dev/null; then

      STATUS=FAIL
    fi
  fi
fi


# ============================================================================
# 7. Resume manifest
# ============================================================================

{
  echo "stage=117E-R3"
  echo "target_id=$TARGET_ID"
  echo "cycle_id=$CYCLE_ID"
  echo "resume_used=true"
  echo "new_cycle=false"
  echo "config=$CONFIG"
  echo "state=$STATE"
  echo "pid=${PID:-UNKNOWN}"
  echo "pid_file=$PID_FILE"
  echo "nohup_log=$LOG_FILE"
  echo "root_dirichlet_variable_length_adapter=true"
  echo "cross_generation_portfolio_exclusion=true"
} > "$REPORT/resume_manifest.txt"


# ============================================================================
# 8. Quiet summary
# ============================================================================

if [ "$STATUS" = PASS ]; then
  RESUME_STATUS=STARTED
else
  RESUME_STATUS=FAILED_TO_START
fi

{
  echo "STAGE_117E_R3_STATUS=$STATUS"
  echo "EXPLORE02_RESUME_STATUS=$RESUME_STATUS"
  echo "TARGET_ID=$TARGET_ID"
  echo "CYCLE_ID=$CYCLE_ID"
  echo "NEW_CYCLE=false"
  echo "RESUME_USED=true"
  echo "EXPECTED_RESUME_POINT=03_gpu3_mcts_search"
  echo "ROOT_DIRICHLET_VARIABLE_LENGTH_ADAPTER=true"
  echo "CROSS_GENERATION_PORTFOLIO_EXCLUSION_ENABLED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "ACTIVE_CHECKPOINT_POINTER_MODIFIED=false"
  echo "STATE_VERIFY_RC=$STATE_VERIFY_RC"
  echo "CLI_VERIFY_RC=$CLI_VERIFY_RC"
  echo "PID=${PID:-UNKNOWN}"
  echo "PROCESS_ALIVE=$PROCESS_ALIVE"
  echo "PID_FILE=$PID_FILE"
  echo "LOG_FILE=$LOG_FILE"
  echo "STATE=$STATE"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
