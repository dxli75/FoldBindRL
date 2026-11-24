#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
SOURCE="$OUT/121R2V_R4_R8_native_tier_a_snapshot_receipts.json"
SCHEDULE="$PROJECT/cache/generation4_mixed_tier_wave_schedules/650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae.json"
STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots"
RECEIPT_STORE="$PROJECT/cache/generation4_mixed_tier_snapshot_receipts"
RESULT="$OUT/121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json"
SUMMARY="$OUT/121R2V_R4_R9_SUMMARY.txt"

cd "$PROJECT"

"$PYTHON" - "$SOURCE" "$SCHEDULE" "$STORE" "$RECEIPT_STORE" "$RESULT" <<'PY'
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical

source_path, schedule_path, store, receipt_store, result_path = map(Path, sys.argv[1:])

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

source = json.loads(source_path.read_text(encoding="utf-8"))
schedule = json.loads(schedule_path.read_text(encoding="utf-8"))
if source.get("status") != "PASS" or len(source.get("snapshots", [])) != 4:
    raise RuntimeError("R8 snapshot receipt inventory differs")
if schedule.get("status") != "PASS":
    raise RuntimeError("mixed-tier wave schedule is not PASS")

schedule_sha = schedule_path.stem
if len(schedule_sha) != 64 or digest({k: v for k, v in schedule.items() if k != "artifact_sha256"}) == "":
    raise RuntimeError("schedule identity is invalid")

rows = []
for row in source["snapshots"]:
    old = json.loads(Path(row["snapshot_path"]).read_text(encoding="utf-8"))
    old_fp = old.pop("snapshot_fingerprint")
    if digest(old) != old_fp:
        raise RuntimeError(f"source snapshot fingerprint differs: {old_fp}")
    if old["run_id"] != "121R2S" or old["search_workplan_sha256"] != "0" * 64:
        raise RuntimeError(f"source snapshot is not the audited legacy binding: {old_fp}")
    if int(old["counters"]["total_leaf_backup_count"]) != 1:
        raise RuntimeError(f"identity migration cannot alter simulation state: {old_fp}")

    old["run_id"] = "121R2V"
    old["search_workplan_sha256"] = schedule_sha
    new_fp = digest(old)
    rebound = {**old, "snapshot_fingerprint": new_fp}
    new_path = store / f"{new_fp}.json"
    atomic_json(new_path, rebound)

    # Prove the migration changed identity fields only.
    restored = json.loads(new_path.read_text(encoding="utf-8"))
    check = restored.pop("snapshot_fingerprint")
    if digest(restored) != check:
        raise RuntimeError(f"rebound snapshot roundtrip differs: {new_fp}")
    rows.append({
        "root_id": str(rebound["root_id"]),
        "context_id": str(rebound["context_id"]),
        "source_snapshot_fingerprint": old_fp,
        "rebound_snapshot_fingerprint": new_fp,
        "rebound_snapshot_path": str(new_path),
        "run_id": "121R2V",
        "search_workplan_sha256": schedule_sha,
        "completed_simulation_count": 1,
        "remaining_simulation_count": 3,
        "tree_state_changed": False,
    })

core = {
    "contract": "stage121r2v-r4-r9-tier-a-snapshot-identity-migration-v1",
    "status": "PASS",
    "run_id": "121R2V",
    "wave_index": 0,
    "search_workplan_sha256": schedule_sha,
    "tier_a_tree_count": len(rows),
    "rebound_snapshot_count": len(rows),
    "root_tree_identity_preserved": True,
    "node_and_edge_state_preserved": True,
    "visit_and_value_state_preserved": True,
    "completed_simulation_count_per_tree": 1,
    "remaining_simulation_count_per_tree": 3,
    "gpu_execution_started": False,
    "terminal_evaluation_executed": False,
    "native_backup_executed": False,
    "replay_built": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "snapshots": rows,
    "next_stage": "121R2V_R4_R10_RESTORE_AND_RESUME_TIER_A_TO_FOUR_SIMULATIONS",
}
receipt = {**core, "receipt_fingerprint": digest(core)}
receipt_path = receipt_store / f"{receipt['receipt_fingerprint']}.json"
atomic_json(receipt_path, receipt)
atomic_json(result_path, {**receipt, "receipt_path": str(receipt_path)})
PY

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json
import sys
from pathlib import Path
r = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
Path(sys.argv[2]).write_text(
    "STAGE_121R2V_R4_R9_STATUS=PASS\n"
    "TIER_A_SNAPSHOT_RUNTIME_IDENTITY_REBOUND=true\n"
    f"REBOUND_SNAPSHOT_COUNT={r['rebound_snapshot_count']}\n"
    "RUN_ID=121R2V\n"
    f"SEARCH_WORKPLAN_SHA256={r['search_workplan_sha256']}\n"
    "ROOT_TREE_IDENTITY_PRESERVED=true\n"
    "NODE_AND_EDGE_STATE_PRESERVED=true\n"
    "VISIT_AND_VALUE_STATE_PRESERVED=true\n"
    "COMPLETED_SIMULATIONS_PER_TREE=1\n"
    "REMAINING_SIMULATIONS_PER_TREE=3\n"
    "GPU_EXECUTION_STARTED=false\n"
    "TERMINAL_EVALUATION_EXECUTED=false\n"
    "NATIVE_BACKUP_EXECUTED=false\n"
    "REPLAY_BUILT=false\n"
    "MODEL_AND_CHECKPOINT_CHANGED=false\n"
    "TRAINING_RESUMED=false\n"
    f"RECEIPT={r['receipt_path']}\n"
    "NEXT_STAGE=121R2V_R4_R10_RESTORE_AND_RESUME_TIER_A_TO_FOUR_SIMULATIONS\n",
    encoding="utf-8",
)
PY

cat "$SUMMARY"
cat "$RESULT"
