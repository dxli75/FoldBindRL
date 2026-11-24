#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
SOURCE="$OUT/121R2V_R4_R7_native_tier_a_gpu_canary.json"
STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots"
RECEIPT_STORE="$PROJECT/cache/generation4_mixed_tier_snapshot_receipts"
RESULT="$OUT/121R2V_R4_R8_native_tier_a_snapshot_receipts.json"
SUMMARY="$OUT/121R2V_R4_R8_SUMMARY.txt"

cd "$PROJECT"
mkdir -p "$STORE" "$RECEIPT_STORE"

"$PYTHON" - "$SOURCE" "$STORE" "$RECEIPT_STORE" "$RESULT" <<'PY'
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical

source_path = Path(sys.argv[1])
snapshot_store = Path(sys.argv[2])
receipt_store = Path(sys.argv[3])
result_path = Path(sys.argv[4])

if not source_path.is_file():
    raise RuntimeError(f"R7 result absent: {source_path}")
source = json.loads(source_path.read_text(encoding="utf-8"))
if source.get("status") != "PASS":
    raise RuntimeError("R7 result is not PASS")
snapshots = source.get("snapshots")
if not isinstance(snapshots, list) or len(snapshots) != 4:
    raise RuntimeError("R7 Tier A snapshot inventory differs")

def digest(value):
    return hashlib.sha256(canonical(value)).hexdigest()

def atomic_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(value, handle, sort_keys=True, separators=(",", ":"))
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)

rows = []
root_ids = set()
for snapshot in snapshots:
    fingerprint = str(snapshot.get("snapshot_fingerprint", ""))
    core = {key: value for key, value in snapshot.items() if key != "snapshot_fingerprint"}
    if digest(core) != fingerprint:
        raise RuntimeError(f"snapshot fingerprint differs: {fingerprint}")
    root_id = str(snapshot["root_id"])
    if root_id in root_ids:
        raise RuntimeError(f"duplicate Tier A root: {root_id}")
    root_ids.add(root_id)
    if int(snapshot["counters"]["total_leaf_backup_count"]) != 1:
        raise RuntimeError(f"R7 initial snapshot is not exactly one simulation: {root_id}")
    path = snapshot_store / f"{fingerprint}.json"
    atomic_json(path, snapshot)
    rows.append({
        "root_id": root_id,
        "context_id": str(snapshot["context_id"]),
        "snapshot_fingerprint": fingerprint,
        "snapshot_path": str(path),
        "completed_simulation_count": 1,
        "required_simulation_count": 4,
        "remaining_simulation_count": 3,
        "source_run_id": str(snapshot["run_id"]),
        "source_search_workplan_sha256": str(snapshot["search_workplan_sha256"]),
        "identity_rebinding_required_before_continuation": True,
    })

receipt_core = {
    "contract": "stage121r2v-r4-r8-native-tier-a-initial-snapshot-receipts-v1",
    "status": "PASS",
    "wave_index": 0,
    "tier_a_tree_count": len(rows),
    "persisted_snapshot_count": len(rows),
    "completed_simulation_count_per_tree": 1,
    "required_simulation_count_per_tree": 4,
    "remaining_simulation_count_per_tree": 3,
    "legacy_r2s_runtime_identity_detected": any(
        row["source_run_id"] == "121R2S" for row in rows
    ),
    "zero_workplan_binding_detected": any(
        row["source_search_workplan_sha256"] == "0" * 64 for row in rows
    ),
    "identity_rebinding_required_before_continuation": True,
    "terminal_evaluation_executed": False,
    "native_backup_executed": False,
    "replay_built": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "snapshots": rows,
    "next_stage": "121R2V_R4_R9_REBIND_AND_RESUME_TIER_A_TO_FOUR_SIMULATIONS",
}
receipt = {**receipt_core, "receipt_fingerprint": digest(receipt_core)}
receipt_path = receipt_store / f"{receipt['receipt_fingerprint']}.json"
atomic_json(receipt_path, receipt)
result = {**receipt, "receipt_path": str(receipt_path)}
atomic_json(result_path, result)
print(json.dumps(result, sort_keys=True))
PY

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json
import sys
from pathlib import Path

result = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
Path(sys.argv[2]).write_text(
    "STAGE_121R2V_R4_R8_STATUS=PASS\n"
    "NATIVE_TIER_A_INITIAL_SNAPSHOTS_PERSISTED=true\n"
    f"PERSISTED_SNAPSHOT_COUNT={result['persisted_snapshot_count']}\n"
    "COMPLETED_SIMULATIONS_PER_TREE=1\n"
    "REQUIRED_SIMULATIONS_PER_TREE=4\n"
    "REMAINING_SIMULATIONS_PER_TREE=3\n"
    f"LEGACY_R2S_RUNTIME_IDENTITY_DETECTED={str(result['legacy_r2s_runtime_identity_detected']).lower()}\n"
    f"ZERO_WORKPLAN_BINDING_DETECTED={str(result['zero_workplan_binding_detected']).lower()}\n"
    "IDENTITY_REBINDING_REQUIRED_BEFORE_CONTINUATION=true\n"
    "TERMINAL_EVALUATION_EXECUTED=false\n"
    "NATIVE_BACKUP_EXECUTED=false\n"
    "REPLAY_BUILT=false\n"
    "MODEL_AND_CHECKPOINT_CHANGED=false\n"
    "TRAINING_RESUMED=false\n"
    f"RECEIPT={result['receipt_path']}\n"
    "NEXT_STAGE=121R2V_R4_R9_REBIND_AND_RESUME_TIER_A_TO_FOUR_SIMULATIONS\n",
    encoding="utf-8",
)
PY

cat "$SUMMARY"
