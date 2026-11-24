#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"

echo "STAGE_120F30E_R9F_C3_R8C12_START"
echo "MODE=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY_BOUNDARY_VERIFY"

AUTHORITY_DIR="${PROJECT}/cache/controlled_multi_round_native_backup_canary_authorities"

"${PYTHON}" - <<PY
import json
from pathlib import Path

root = Path("${AUTHORITY_DIR}")
files = list(root.glob("*.json"))

if not files:
    raise RuntimeError("CONTROLLED_CANARY_AUTHORITY_MISSING")

p = files[0]
data = json.loads(p.read_text())

runtime = data.get("runtime_constraints", {})

checks = {
    "same_tree_state_preservation": runtime.get("same_tree_state_preservation"),
    "exactly_once_native_backup_required": data.get("exactly_once_native_backup_required"),
    "checkpoint_frozen": data.get("checkpoint_frozen"),
}

print("AUTHORITY=", p)
print("BOUNDARY_CHECKS=", checks)

for k,v in checks.items():
    if v is not True:
        raise RuntimeError(f"CONTROLLED_CANARY_BOUNDARY_FAILED:{k}")

print("CONTROLLED_CANARY_BOUNDARY_READY=true")
print("NEXT=120F30E_R9F_C3_R8C13_RUN_CONTROLLED_NATIVE_BACKUP_EXECUTION")
PY

echo "SOURCE_MODIFIED=false"
echo "CHECKPOINT_MODIFIED=false"
echo "REPLAY_MODIFIED=false"
echo "LEDGER_MODIFIED=false"
echo "TRAINING_STARTED=false"
echo "PROMOTION_STARTED=false"
echo "STAGE_120F30E_R9F_C3_R8C12_STATUS=PASS"
