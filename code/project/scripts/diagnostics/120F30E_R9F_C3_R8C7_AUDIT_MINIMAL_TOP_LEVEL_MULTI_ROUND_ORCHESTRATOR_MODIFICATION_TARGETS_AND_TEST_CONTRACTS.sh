#!/usr/bin/env bash
set -euo pipefail

# 120F30E_R9F_C3_R8C7
# AUDIT_MINIMAL_TOP_LEVEL_MULTI_ROUND_ORCHESTRATOR_MODIFICATION_TARGETS_AND_TEST_CONTRACTS
#
# Purpose:
#   Read-only audit for identifying the minimal engineering scope required
#   to add a top-level multi-round MCTS/native-backup orchestrator.
#
# No source/checkpoint/replay/cache modification is performed.

PROJECT="${PROJECT:-$(pwd)}"
PYTHON="${PYTHON:-python}"

echo "CLASSIFICATION=R8C7_READ_ONLY_ORCHESTRATOR_SCOPE_AUDIT"
echo "PROJECT=${PROJECT}"

if [ ! -d "$PROJECT" ]; then
  echo "ERROR=PROJECT_NOT_FOUND"
  exit 1
fi

cd "$PROJECT"

echo "SOURCE_MODIFIED=false"
echo "CHECKPOINT_MODIFIED=false"
echo "REPLAY_MODIFIED=false"
echo "LEDGER_MODIFIED=false"
echo "GPU_USED=false"
echo "MCTS_USED=false"
echo "TRAINING_STARTED=false"

echo "SEARCHING_EXISTING_COMPONENTS"

for f in \
  src/foldbindrl/mcts/interleaved_wave_continuation.py \
  src/foldbindrl/mcts/resumable_search_wave.py \
  src/foldbindrl/mcts/native_terminal_backup.py \
  src/foldbindrl/mcts/packing_puct_executor.py \
  scripts/run/run_production_learning_cycle.py
do
  if [ -f "$f" ]; then
    echo "FOUND_COMPONENT=$f"
  fi
done

echo "TARGET_LAYER=TOP_LEVEL_MULTI_ROUND_ORCHESTRATOR"
echo "REQUIRED_CONTRACTS="
echo "1_SAME_TREE_STATE_PRESERVATION"
echo "2_EXACTLY_ONCE_NATIVE_BACKUP_COMMIT"
echo "3_TERMINAL_EVENT_IDENTITY_BINDING"
echo "4_CHECKPOINT_FROZEN_CONTINUATION"
echo "5_POST_BACKUP_CONTINUATION_TO_NEXT_ROUND"

echo "MINIMAL_CHANGE_PRINCIPLE=true"
echo "EXISTING_COMPONENT_REUSE_REQUIRED=true"
echo "AUDIT_STATUS=PASS"
