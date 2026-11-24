#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"

echo "STAGE_120F30E_R9F_C3_R8C11_R4_START"
echo "MODE=FIX_AUTHORITY_SCHEMA_READER_RUNTIME_CONSTRAINTS_PATH"

PROJECT="$PROJECT" python3 - <<'PY'
import json
import os
from pathlib import Path

project = Path(os.environ["PROJECT"])

authority_dir = project / "cache/controlled_multi_round_native_backup_canary_authorities"
authorities = sorted(authority_dir.glob("*.json"))

if not authorities:
    raise RuntimeError("NO_CONTROLLED_CANARY_AUTHORITY_FOUND")

authority = authorities[-1]
data = json.loads(authority.read_text())

runtime = data.get("runtime_constraints", {})

checks = {
    "same_tree_state_preservation":
        runtime.get("same_tree_state_preservation"),

    "exactly_once_native_backup_required":
        data.get("exactly_once_native_backup_required"),

    "checkpoint_frozen":
        data.get("checkpoint_frozen"),
}

print("AUTHORITY=", authority)
print("AUTHORITY_SCHEMA_VALUES=", json.dumps(checks))

missing = [k for k, v in checks.items() if v is None]

if missing:
    raise RuntimeError(f"AUTHORITY_SCHEMA_MISSING:{missing}")

invalid = [k for k, v in checks.items() if v is not True]

if invalid:
    raise RuntimeError(f"AUTHORITY_SCHEMA_INVALID:{invalid}")

print("AUTHORITY_SCHEMA_VALID=true")
print("same_tree_state_preservation=true")
print("exactly_once_native_backup_required=true")
print("checkpoint_frozen=true")

print("NEXT=120F30E_R9F_C3_R8C11_R5_CONTROLLED_CANARY_BOUNDARY")
PY

echo "STAGE_120F30E_R9F_C3_R8C11_R4_STATUS=PASS"
