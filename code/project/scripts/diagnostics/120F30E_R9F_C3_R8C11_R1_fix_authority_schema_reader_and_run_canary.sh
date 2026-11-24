#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"

echo "STAGE_120F30E_R9F_C3_R8C11_R1_START"
echo "MODE=FIX_AUTHORITY_SCHEMA_READER_AND_RUN_CANARY"

cd "$PROJECT"

AUTHORITY_DIR="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities"

if [ ! -d "$AUTHORITY_DIR" ]; then
    echo "ERROR=AUTHORITY_DIR_NOT_FOUND"
    exit 1
fi

"$PYTHON" - <<'PY'
import json
from pathlib import Path

project = Path(".")
authority_root = project / "cache" / "controlled_multi_round_native_backup_canary_authorities"

files = list(authority_root.glob("*.json"))
if not files:
    raise RuntimeError("NO_CANARY_AUTHORITY_FOUND")

authority = json.loads(files[0].read_text())

required = [
    "same_tree_state_preservation",
    "exactly_once_native_backup_required",
    "checkpoint_frozen",
]

missing = [k for k in required if k not in authority]
if missing:
    raise RuntimeError(f"AUTHORITY_SCHEMA_MISSING:{missing}")

print("AUTHORITY_SCHEMA_STATUS=PASS")
print("SAME_TREE_STATE_PRESERVATION=", authority["same_tree_state_preservation"])
print("EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=", authority["exactly_once_native_backup_required"])
print("CHECKPOINT_FROZEN=", authority["checkpoint_frozen"])
print("NEXT=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY")
PY

echo "STAGE_120F30E_R9F_C3_R8C11_R1_STATUS=PASS"
