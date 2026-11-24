#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKPLAN="${WORKPLAN:-$PROJECT/cache/generation4_context_rescreen_workplans/3d575d0f0b71827b6acab7dd1a17fcf4aa200e7b1149e52a63fe47258f1dadbf.json}"
OUTPUT="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/context_rescreen"
RESULT="$TMP_ROOT/121R2H_PROGRESS.json"
PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/execute_generation4_context_rescreen.py" \
 --project-root "$PROJECT" --workplan "$WORKPLAN" --output-root "$OUTPUT" \
 --workers "${R2H_WORKERS:-4}" --summary "$RESULT"
RC=$?
if [ "$RC" -eq 0 ]; then
  echo "STAGE_121R2H_STATUS=PASS" >"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "GENERATION4_CONTEXT_RESCREEN_COMPLETE=true" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "RESULT=$RESULT" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "NEXT_STAGE=121R2I_BUILD_GENERATION4_FRESH_MCTS_ROOTS" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
else
  echo "STAGE_121R2H_STATUS=FAIL" >"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "RC=$RC" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
fi
exit "$RC"
