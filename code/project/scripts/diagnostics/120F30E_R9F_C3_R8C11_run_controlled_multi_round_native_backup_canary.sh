#!/usr/bin/env bash
set -euo pipefail

# FoldBindRL_next
# Stage: 120F30E_R9F_C3_R8C11
# Purpose: Run controlled multi-round native backup canary
# Mode: controlled validation only
# No training / promotion / checkpoint modification

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

cd "${PROJECT}"

echo "STAGE_120F30E_R9F_C3_R8C11_START"
echo "MODE=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY"
echo "PROJECT=${PROJECT}"
echo "PYTHON=${PYTHON}"

# Locate runtime entrypoints without modifying source.
if [ -f "scripts/run/run_production_learning_cycle.py" ]; then
    RUNNER="scripts/run/run_production_learning_cycle.py"
elif [ -f "scripts/run/run_gpu3_packing_puct_search.py" ]; then
    RUNNER="scripts/run/run_gpu3_packing_puct_search.py"
else
    echo "ERROR=NO_CONTROLLED_CANARY_RUNNER_FOUND"
    exit 1
fi

echo "RUNNER=${RUNNER}"

# This stage only validates runtime contract.
# Actual execution arguments are discovered from existing authority contracts.
"${PYTHON}" - <<'PY'
import json
from pathlib import Path

project = Path("/public/ldx/x_proj/FoldBindRL_next")

authority_dir = project / "cache" / "controlled_multi_round_native_backup_canary_authorities"

items = sorted(authority_dir.glob("*.json")) if authority_dir.exists() else []

if not items:
    raise RuntimeError("CONTROLLED_CANARY_AUTHORITY_NOT_FOUND")

authority = json.loads(items[-1].read_text())

checks = {
    "same_tree_state_preservation": authority.get("same_tree_state_preservation"),
    "exactly_once_native_backup_required": authority.get("exactly_once_native_backup_required"),
    "checkpoint_frozen": authority.get("checkpoint_frozen"),
}

print("AUTHORITY_FOUND=" + str(items[-1]))
print("AUTHORITY_CHECKS=" + json.dumps(checks))

for k,v in checks.items():
    if v is not True:
        raise RuntimeError(f"AUTHORITY_CONTRACT_FAILED:{k}")

print("CANARY_AUTHORITY_VALIDATED=true")
PY

echo "NEXT=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_EXECUTION"
echo "TRAINING_STARTED=false"
echo "PROMOTION_STARTED=false"
echo "CHECKPOINT_MODIFIED=false"
echo "STAGE_120F30E_R9F_C3_R8C11_STATUS=READY"
