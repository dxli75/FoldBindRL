#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-$(pwd)}"
PYTHON="${PYTHON:-python}"

STAGE="120F30E_R9F_C3_R8C10"

echo "STAGE_${STAGE}_START"

cd "${PROJECT}"

"${PYTHON}" - <<'PY'
import json
import hashlib
from pathlib import Path
from datetime import datetime

project = Path.cwd()

authority_dirs = [
    project / "cache" / "validated_search_only_behavioral_closure_authorities",
    project / "cache" / "search_only_candidate_mcts_workplans",
    project / "cache" / "fresh_corrected_canary_authorities",
]

def latest_json(d):
    if not d.exists():
        return None
    xs = sorted(d.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    return xs[0] if xs else None

closure = latest_json(authority_dirs[0])
workplan = latest_json(authority_dirs[1])
fresh = latest_json(authority_dirs[2])

if closure is None:
    raise RuntimeError("BEHAVIORAL_CLOSURE_AUTHORITY_NOT_FOUND")
if workplan is None:
    raise RuntimeError("WORKPLAN_AUTHORITY_NOT_FOUND")

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

payload = {
    "authority_contract":
        "controlled-multi-round-native-backup-canary-v1",

    "created_at":
        datetime.utcnow().isoformat() + "Z",

    "behavioral_closure_authority": {
        "path": str(closure),
        "sha256": sha(closure),
    },

    "workplan_authority": {
        "path": str(workplan),
        "sha256": sha(workplan),
    },

    "fresh_source_authority": (
        {
            "path": str(fresh),
            "sha256": sha(fresh),
        }
        if fresh else None
    ),

    "runtime_constraints": {
        "same_tree_state_preservation": True,
        "exactly_once_native_backup_commit": True,
        "terminal_event_identity_binding": True,
        "checkpoint_frozen_continuation": True,
        "post_backup_continuation_to_next_round": True,
        "training_enabled": False,
        "promotion_enabled": False,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    },

    "round_contract": {
        "max_rounds": 2,
        "round_1": "search_terminal_backup",
        "round_2": "same_tree_continuation_search",
    }
}

raw = json.dumps(payload, indent=2, sort_keys=True).encode()
artifact_sha = hashlib.sha256(raw).hexdigest()

outdir = project / "cache" / "controlled_multi_round_native_backup_canary_authorities"
outdir.mkdir(parents=True, exist_ok=True)

out = outdir / f"{artifact_sha}.json"
out.write_bytes(raw)

print("CLASSIFICATION=CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY_AUTHORITY_BUILT")
print("AUTHORITY_CONTRACT=controlled-multi-round-native-backup-canary-v1")
print(f"AUTHORITY_SHA256={artifact_sha}")
print(f"AUTHORITY={out}")
print("SAME_TREE_STATE_PRESERVATION=true")
print("EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true")
print("CHECKPOINT_FROZEN=true")
print("TRAINING_ALLOWED=false")
print("PROMOTION_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("GPU_USED=false")
print("MCTS_USED=false")
print("NEXT=120F30E_R9F_C3_R8C11_RUN_CONTROLLED_MULTI_ROUND_NATIVE_BACKUP_CANARY")
PY

echo "STAGE_${STAGE}_STATUS=PASS"
