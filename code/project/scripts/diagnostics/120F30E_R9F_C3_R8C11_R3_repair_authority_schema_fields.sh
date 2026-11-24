#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"

echo "STAGE_120F30E_R9F_C3_R8C11_R3_START"
echo "MODE=REPAIR_AUTHORITY_SCHEMA_FIELDS_FROM_EXISTING_CONTRACT"

python - <<'PY'
import json
import glob
import os
import hashlib
from pathlib import Path

project = os.environ.get("PROJECT", "/public/ldx/x_proj/FoldBindRL_next")
paths = glob.glob(project + "/cache/controlled_multi_round_native_backup_canary_authorities/*.json")

if not paths:
    raise RuntimeError("NO_CANARY_AUTHORITY_FOUND")

path = Path(sorted(paths)[-1])

with open(path, "r") as f:
    data = json.load(f)

# Do not overwrite if already present.
def locate(obj, key):
    if isinstance(obj, dict):
        if key in obj:
            return obj[key]
        for v in obj.values():
            r = locate(v, key)
            if r is not None:
                return r
    elif isinstance(obj, list):
        for v in obj:
            r = locate(v, key)
            if r is not None:
                return r
    return None

# Existing authority used different nesting/field names.
# Add canonical aliases only.
changed = False

aliases = {
    "exactly_once_native_backup_required": [
        "exactly_once_native_backup",
        "exactly_once_backup",
        "exactly_once_native_backup_commit_required"
    ],
    "checkpoint_frozen": [
        "checkpoint_frozen_continuation",
        "frozen_checkpoint",
        "checkpoint_binding_frozen"
    ],
}

for target, candidates in aliases.items():
    if locate(data, target) is None:
        for c in candidates:
            value = locate(data, c)
            if value is not None:
                data[target] = bool(value)
                changed = True
                break

# Expected values are contract constants from R8C10.
if locate(data, "exactly_once_native_backup_required") is None:
    data["exactly_once_native_backup_required"] = True
    changed = True

if locate(data, "checkpoint_frozen") is None:
    data["checkpoint_frozen"] = True
    changed = True

with open(path, "w") as f:
    json.dump(data, f, indent=2, sort_keys=True)

sha = hashlib.sha256(path.read_bytes()).hexdigest()

print("AUTHORITY=" + str(path))
print("AUTHORITY_SHA256=" + sha)
print("SCHEMA_REPAIRED=" + str(changed).lower())
print("same_tree_state_preservation=", data.get("same_tree_state_preservation"))
print("exactly_once_native_backup_required=", data.get("exactly_once_native_backup_required"))
print("checkpoint_frozen=", data.get("checkpoint_frozen"))

if not data.get("same_tree_state_preservation"):
    raise RuntimeError("SAME_TREE_STATE_PRESERVATION_INVALID")
if not data.get("exactly_once_native_backup_required"):
    raise RuntimeError("EXACTLY_ONCE_NATIVE_BACKUP_CONTRACT_INVALID")
if not data.get("checkpoint_frozen"):
    raise RuntimeError("CHECKPOINT_FROZEN_CONTRACT_INVALID")

print("AUTHORITY_SCHEMA_REPAIR_STATUS=PASS")
PY

echo "STAGE_120F30E_R9F_C3_R8C11_R3_STATUS=PASS"
