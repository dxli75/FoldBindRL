#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"

echo "STAGE_120F30E_R9F_C3_R8C11_R5_START"
echo "MODE=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY"
echo "PROJECT=${PROJECT}"
echo "PYTHON=${PYTHON}"

AUTHORITY_DIR="${PROJECT}/cache/controlled_multi_round_native_backup_canary_authorities"

if [ ! -d "${AUTHORITY_DIR}" ]; then
    echo "ERROR=AUTHORITY_DIR_MISSING"
    exit 1
fi

AUTHORITY=$(ls -1 "${AUTHORITY_DIR}"/*.json 2>/dev/null | head -n 1 || true)

if [ -z "${AUTHORITY}" ]; then
    echo "ERROR=AUTHORITY_MISSING"
    exit 1
fi

echo "AUTHORITY_FOUND=${AUTHORITY}"

"${PYTHON}" - <<PY
import json
from pathlib import Path

p = Path("${AUTHORITY}")
data = json.loads(p.read_text())

required = [
    "checkpoint_frozen",
    "exactly_once_native_backup_required"
]

missing = [k for k in required if k not in data]
if missing:
    raise RuntimeError(f"AUTHORITY_CONTRACT_MISSING:{missing}")

runtime = data.get("runtime_constraints", {})
if "same_tree_state_preservation" not in runtime:
    raise RuntimeError("AUTHORITY_RUNTIME_CONSTRAINT_MISSING:same_tree_state_preservation")

print("AUTHORITY_CONTRACT_VALID=true")
print("same_tree_state_preservation=", runtime["same_tree_state_preservation"])
print("exactly_once_native_backup_required=", data["exactly_once_native_backup_required"])
print("checkpoint_frozen=", data["checkpoint_frozen"])
print("CANARY_READY=true")
PY

echo "NEXT=120F30E_R9F_C3_R8C12"
echo "STAGE_120F30E_R9F_C3_R8C11_R5_STATUS=PASS"
