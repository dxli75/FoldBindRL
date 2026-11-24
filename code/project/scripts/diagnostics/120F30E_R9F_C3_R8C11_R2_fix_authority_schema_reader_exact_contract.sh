#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"

echo "STAGE_120F30E_R9F_C3_R8C11_R2_START"
echo "MODE=FIX_AUTHORITY_SCHEMA_READER_EXACT_CONTRACT"
echo "PROJECT=${PROJECT}"

AUTH_DIR="${PROJECT}/cache/controlled_multi_round_native_backup_canary_authorities"

python - <<'PY'
import json
import glob
import os

project=os.environ.get("PROJECT","/public/ldx/x_proj/FoldBindRL_next")
paths=glob.glob(project+"/cache/controlled_multi_round_native_backup_canary_authorities/*.json")

if not paths:
    raise RuntimeError("NO_CONTROLLED_CANARY_AUTHORITY_FOUND")

path=sorted(paths)[-1]

with open(path,"r") as f:
    data=json.load(f)

def find_value(obj, key):
    if isinstance(obj, dict):
        if key in obj:
            return obj[key]
        for v in obj.values():
            r=find_value(v,key)
            if r is not None:
                return r
    elif isinstance(obj,list):
        for v in obj:
            r=find_value(v,key)
            if r is not None:
                return r
    return None

required=[
    "same_tree_state_preservation",
    "exactly_once_native_backup_required",
    "checkpoint_frozen",
]

result={k:find_value(data,k) for k in required}

missing=[k for k,v in result.items() if v is None]

print("AUTHORITY="+path)
print("AUTHORITY_SCHEMA_VALUES="+json.dumps(result))

if missing:
    raise RuntimeError("AUTHORITY_SCHEMA_STILL_MISSING:"+str(missing))

if not all(bool(v) for v in result.values()):
    raise RuntimeError("AUTHORITY_CONTRACT_VALUE_INVALID:"+str(result))

print("SAME_TREE_STATE_PRESERVATION=true")
print("EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true")
print("CHECKPOINT_FROZEN=true")
print("AUTHORITY_SCHEMA_READER_STATUS=PASS")
PY

echo "STAGE_120F30E_R9F_C3_R8C11_R2_STATUS=PASS"
