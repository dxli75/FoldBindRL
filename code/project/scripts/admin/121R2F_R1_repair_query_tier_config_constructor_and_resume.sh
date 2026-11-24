#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
RUNNER="$PROJECT/scripts/run/run_r2f_effective_adaptive_geometry_puct_canary.py"
LAUNCHER="$PROJECT/scripts/run/launch_r2f_effective_adaptive_geometry_puct_canary.sh"
SUMMARY="$TMP_ROOT/121R2F_R1_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2F_R1_repair_query_tier_config_constructor_and_resume.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2F_R1_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$RUNNER" || fail 127 "R2F_RUNNER_MISSING"
test -f "$LAUNCHER" || fail 127 "R2F_LAUNCHER_MISSING"

PATCH_RC=0
"$PYTHON" - "$RUNNER" >>"$LOG" 2>&1 <<'PY' || PATCH_RC=$?
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text(encoding="utf-8")
old='''        first_config = QueryTierConfig.create(
            tier="INITIAL",
            maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
            cumulative_probability=args.on_demand_cumulative_probability,
            maximum_active_positions=16,
        )
        second_config = QueryTierConfig.create(
            tier="BROADER", maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995, maximum_active_positions=16,
        )
'''
new='''        first_config = QueryTierConfig(
            maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
            cumulative_probability=args.on_demand_cumulative_probability,
            maximum_active_positions=16,
        )
        second_config = QueryTierConfig(
            maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995,
            maximum_active_positions=16,
        )
'''
if text.count(old)!=1:
    raise RuntimeError(f"QueryTierConfig.create block differs: observed={text.count(old)}")
text=text.replace(old,new,1)
compile(text,str(path),"exec")
path.write_text(text,encoding="utf-8")
print("R2F_QUERY_TIER_CONFIG_CONSTRUCTOR_PATCH=PASS")
PY
test "$PATCH_RC" -eq 0 || fail 127 "RUNNER_PATCH_FAILED"

chmod 750 "$RUNNER" "$LAUNCHER"
"$PYTHON" -m py_compile "$RUNNER" || fail 127 "RUNNER_SYNTAX_FAILED"

NOHUP="$TMP_ROOT/121R2F_effective_adaptive_geometry_puct_canary.nohup"
PID_FILE="$TMP_ROOT/121R2F_effective_adaptive_geometry_puct_canary.pid"
rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2F_SUMMARY.txt" \
  "$TMP_ROOT/121R2F_fresh_gpu_geometry_mask_canary.json" \
  "$TMP_ROOT/121R2F_fresh_gpu_geometry_mask_canary.stderr"

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" \
  bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!
printf '%s\n' "$PID" >"$PID_FILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2F_SUMMARY.txt"; then
  fail 127 "BACKGROUND_CANARY_DID_NOT_START"
fi

{
  echo "STAGE_121R2F_R1_LAUNCH_STATUS=PASS"
  echo "QUERY_TIER_CONFIG_CONSTRUCTOR_REPAIRED=true"
  echo "BACKGROUND_R2F_CANARY_RELAUNCHED=true"
  echo "FIRST_TIER_CONFIG=16_BY_0.99"
  echo "SECOND_TIER_CONFIG=32_BY_0.995"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "RUN_SUMMARY=$TMP_ROOT/121R2F_SUMMARY.txt"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2G_RESCREEN_ALL_INITIAL_POSE_CONTEXTS"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
