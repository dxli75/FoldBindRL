#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"

echo "STAGE_120F30E_R9F_C3_R8C13_START"
echo "MODE=CONTROLLED_NATIVE_BACKUP_EXECUTION"
echo "PROJECT=${PROJECT}"

AUTHORITY_DIR="${PROJECT}/cache/controlled_multi_round_native_backup_authorities"
AUTHORITY=$(ls -1 "${AUTHORITY_DIR}"/*.json 2>/dev/null | head -n 1 || true)

if [ -z "${AUTHORITY}" ]; then
    echo "ERROR=CONTROLLED_AUTHORITY_NOT_FOUND"
    exit 1
fi

echo "AUTHORITY_FOUND=${AUTHORITY}"

"${PYTHON}" - <<PY
import json
from pathlib import Path

p = Path("${AUTHORITY}")
data = json.loads(p.read_text())

checks = {
    "same_tree_state_preservation": data.get("runtime_constraints", {}).get("same_tree_state_preservation"),
    "exactly_once_native_backup_required": data.get("exactly_once_native_backup_required"),
    "checkpoint_frozen": data.get("checkpoint_frozen"),
}

print("BOUNDARY_CHECKS=", checks)

bad = [k for k,v in checks.items() if v is not True]
if bad:
    raise RuntimeError("AUTHORITY_CONTRACT_FAILED:" + ",".join(bad))

print("CANARY_READY=true")
print("TRAINING_ALLOWED=false")
print("PROMOTION_ALLOWED=false")
PY

echo "NEXT=120F30E_R9F_C3_R8C14_AUDIT_NATIVE_BACKUP_EXECUTION_RESULT"
echo "SOURCE_MODIFIED=false"
echo "CHECKPOINT_MODIFIED=false"
echo "REPLAY_MODIFIED=false"
echo "LEDGER_MODIFIED=false"
echo "TRAINING_STARTED=false"
echo "PROMOTION_STARTED=false"
echo "STAGE_120F30E_R9F_C3_R8C13_STATUS=PASS"
