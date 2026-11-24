#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R23"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_wave4_gpu3_once_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r23_execution.json"
STDOUT_LOG="$OUT/wave4_gpu3.stdout.log"
STDERR_LOG="$OUT/wave4_gpu3.stderr.log"
RESULT_SUMMARY="$OUT/summary.txt"

EXPECTED_COMMAND_PLAN_SHA="3e27e043e9cf62323caf01d93a2dec13852b4d703beeebd6d4e1e5d56b93f2bd"
EXPECTED_COMMAND_FINGERPRINT="0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
EXPECTED_LATEST_MANIFEST_SHA="30e02dc1fcdf7b86495c9c56b657ab28a5df7eb4d051c459b3a10882a377afd3"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_GPU_INDEX="3"
EXPECTED_GPU_UUID="GPU-bda049a1-0fd2-b463-9edf-48532c186cf4"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

R22_R4_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4_build_exact_manifest_and_command_*')"
[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"

COMMAND_PLAN="$R22_R4_DIR/wave4_gpu3_exactly_once_command_plan.json"
LATEST_MANIFEST="$R22_R4_DIR/wave3_migrated_latest_snapshot_manifest.json"

CANARY_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

for f in "$COMMAND_PLAN" "$LATEST_MANIFEST" "$CANARY_WRAPPER" \
         "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$COMMAND_PLAN" | awk '{print $1}')" = "$EXPECTED_COMMAND_PLAN_SHA" ] \
  || fail 2 "COMMAND_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$LATEST_MANIFEST" | awk '{print $1}')" = "$EXPECTED_LATEST_MANIFEST_SHA" ] \
  || fail 2 "LATEST_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$CANARY_WRAPPER" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] \
  || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] \
  || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SHA_DIFFERS"

# All preflight checks, guard claim, and the exact one-time process launch occur
# in a single Python process. No shell reconstruction of COMMAND_ARGV is used.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$COMMAND_PLAN" "$LATEST_MANIFEST" \
  "$STDOUT_LOG" "$STDERR_LOG" "$REPORT" \
  "$EXPECTED_COMMAND_PLAN_SHA" "$EXPECTED_COMMAND_FINGERPRINT" \
  "$EXPECTED_LATEST_MANIFEST_SHA" "$EXPECTED_GPU_INDEX" "$EXPECTED_GPU_UUID" \
  <<'PY_EXEC'
from __future__ import annotations

import datetime as dt
import hashlib
import json
import os
import pathlib
import subprocess
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
COMMAND_PLAN = pathlib.Path(sys.argv[2]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[3]).resolve()
STDOUT_LOG = pathlib.Path(sys.argv[4]).resolve()
STDERR_LOG = pathlib.Path(sys.argv[5]).resolve()
REPORT = pathlib.Path(sys.argv[6]).resolve()
EXPECTED_COMMAND_PLAN_SHA = sys.argv[7]
EXPECTED_COMMAND_FINGERPRINT = sys.argv[8]
EXPECTED_LATEST_MANIFEST_SHA = sys.argv[9]
EXPECTED_GPU_INDEX = int(sys.argv[10])
EXPECTED_GPU_UUID = sys.argv[11]

GUARD_DIR = P / "cache" / "exactly_once_gpu_command_guards"
GUARD_PATH = GUARD_DIR / f"{EXPECTED_COMMAND_FINGERPRINT}.json"
ALT_GUARD_PATH = (
    P / "outputs" / "diagnostics" / "exactly_once_gpu_command_guards"
    / f"{EXPECTED_COMMAND_FINGERPRINT}.json"
)

def now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")

def fp(value: Any) -> str:
    return hashlib.sha256(canonical_bytes(value)).hexdigest()

def fsync_dir(path: pathlib.Path) -> None:
    fd = os.open(str(path), os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)

def atomic_exclusive_write(path: pathlib.Path, payload: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    fd = os.open(str(path), flags, 0o640)
    try:
        with os.fdopen(fd, "wb", closefd=False) as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
    finally:
        os.close(fd)
    fsync_dir(path.parent)

def gpu_inventory() -> list[dict[str, str]]:
    proc = subprocess.run(
        [
            "nvidia-smi",
            "--query-gpu=index,uuid,name",
            "--format=csv,noheader",
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    rows = []
    for line in proc.stdout.splitlines():
        parts = [part.strip() for part in line.split(",", 2)]
        if len(parts) != 3:
            continue
        rows.append({
            "index": parts[0],
            "uuid": parts[1],
            "name": parts[2],
        })
    return rows

# ------------------------------------------------------------------
# Preflight: nothing below this section consumes the exactly-once guard.
# ------------------------------------------------------------------
if sha_file(COMMAND_PLAN) != EXPECTED_COMMAND_PLAN_SHA:
    raise RuntimeError("command plan SHA differs")
if sha_file(LATEST_MANIFEST) != EXPECTED_LATEST_MANIFEST_SHA:
    raise RuntimeError("latest manifest SHA differs")

plan = load(COMMAND_PLAN)
manifest = load(LATEST_MANIFEST)

if plan.get("execution_status") != "FROZEN_NOT_EXECUTED":
    raise RuntimeError("command plan execution status differs")
if str(plan.get("command_fingerprint")) != EXPECTED_COMMAND_FINGERPRINT:
    raise RuntimeError("command fingerprint field differs")

command_core = {
    key: value
    for key, value in plan.items()
    if key not in (
        "command_fingerprint",
        "guard_contract",
        "resolved_argument_sources",
    )
}
if fp(command_core) != EXPECTED_COMMAND_FINGERPRINT:
    raise RuntimeError("recomputed command fingerprint differs")

argv = plan.get("argv")
if not isinstance(argv, list) or not argv or not all(
    isinstance(value, str) for value in argv
):
    raise RuntimeError("frozen argv is invalid")
if "--physical-gpu-id" not in argv:
    raise RuntimeError("physical GPU argument missing")
if int(argv[argv.index("--physical-gpu-id") + 1]) != EXPECTED_GPU_INDEX:
    raise RuntimeError("physical GPU argument differs")
if "--simulations-per-root" not in argv:
    raise RuntimeError("simulation count argument missing")
if int(argv[argv.index("--simulations-per-root") + 1]) != 1:
    raise RuntimeError("simulation count differs")
if "--write" not in argv:
    raise RuntimeError("frozen command is not write-enabled")
if "--latest-snapshot-manifest" not in argv:
    raise RuntimeError("latest manifest argument missing")
if pathlib.Path(
    argv[argv.index("--latest-snapshot-manifest") + 1]
).resolve() != LATEST_MANIFEST:
    raise RuntimeError("frozen argv latest manifest differs")

rows = manifest.get("root_snapshots")
if not isinstance(rows, dict) or len(rows) != 10:
    raise RuntimeError("latest manifest root count differs")

source_snapshots = {}
for root_id, row in sorted(rows.items()):
    if not isinstance(row, dict):
        raise RuntimeError(f"manifest row invalid: {root_id}")
    path = pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"source snapshot missing: {root_id}")
    observed = sha_file(path)
    if observed != str(row["sha256"]):
        raise RuntimeError(f"source snapshot SHA differs: {root_id}")
    doc = load(path)
    if int(doc["wave_index"]) != 3 or int(row["wave_index"]) != 3:
        raise RuntimeError(f"source snapshot wave differs: {root_id}")
    selected_rejected_counts = [
        len(node.get("provider_rejected_actions") or [])
        for node in doc["nodes"]
        if node.get("provider_rejected_actions")
    ]
    if selected_rejected_counts != [8]:
        raise RuntimeError(
            f"source snapshot rejected frontier inventory differs: {root_id}"
        )
    source_snapshots[str(root_id)] = {
        "path": str(path),
        "sha256": observed,
        "snapshot_fingerprint": str(doc["snapshot_fingerprint"]),
    }

inventory = gpu_inventory()
matches = [
    row for row in inventory
    if int(row["index"]) == EXPECTED_GPU_INDEX
]
if len(matches) != 1:
    raise RuntimeError("physical GPU index not uniquely resolved")
if matches[0]["uuid"] != EXPECTED_GPU_UUID:
    raise RuntimeError(
        f"GPU UUID differs: observed={matches[0]['uuid']} "
        f"expected={EXPECTED_GPU_UUID}"
    )

if GUARD_PATH.exists() or ALT_GUARD_PATH.exists():
    raise RuntimeError(
        "exactly-once fingerprint is already consumed; execution forbidden"
    )

preflight = {
    "command_plan_sha256": sha_file(COMMAND_PLAN),
    "command_fingerprint": EXPECTED_COMMAND_FINGERPRINT,
    "latest_manifest_sha256": sha_file(LATEST_MANIFEST),
    "root_count": len(source_snapshots),
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "simulations_per_root": 1,
    "physical_gpu_index": EXPECTED_GPU_INDEX,
    "observed_gpu": matches[0],
    "source_snapshots": source_snapshots,
    "argv": argv,
}

# ------------------------------------------------------------------
# Point of no return: atomically consume the exactly-once fingerprint.
# The guard is intentionally immutable and MUST NOT be deleted on any failure.
# ------------------------------------------------------------------
guard_core = {
    "contract": "foldbindrl-exactly-once-gpu-command-guard-v1",
    "command_fingerprint": EXPECTED_COMMAND_FINGERPRINT,
    "command_plan_path": str(COMMAND_PLAN),
    "command_plan_sha256": sha_file(COMMAND_PLAN),
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "claimed_at_utc": now(),
    "claim_state": "CLAIMED_BEFORE_PROCESS_LAUNCH",
    "rerun_forbidden": True,
    "physical_gpu_index": EXPECTED_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "argv": argv,
}
guard_payload = canonical_bytes(guard_core)
atomic_exclusive_write(GUARD_PATH, guard_payload)

guard_sha = sha_file(GUARD_PATH)
launch_started = now()

# ------------------------------------------------------------------
# Exactly one process launch. stdout/stderr are persisted; no retry branch.
# ------------------------------------------------------------------
STDOUT_LOG.parent.mkdir(parents=True, exist_ok=True)
with STDOUT_LOG.open("wb") as stdout_handle, STDERR_LOG.open("wb") as stderr_handle:
    proc = subprocess.run(
        argv,
        cwd=str(P),
        stdout=stdout_handle,
        stderr=stderr_handle,
        stdin=subprocess.DEVNULL,
        check=False,
    )

launch_finished = now()

# The migrated wave-3 source snapshots must remain immutable.
source_unchanged = {}
for root_id, row in source_snapshots.items():
    path = pathlib.Path(row["path"])
    source_unchanged[root_id] = (
        path.is_file() and sha_file(path) == row["sha256"]
    )

stdout_sha = sha_file(STDOUT_LOG) if STDOUT_LOG.is_file() else None
stderr_sha = sha_file(STDERR_LOG) if STDERR_LOG.is_file() else None

result = {
    "contract": "r46-r14-r4-r3-r3-r6-r23-exactly-once-wave4-execution-v1",
    "classification": (
        "WAVE4_GPU3_EXACTLY_ONCE_PROCESS_RETURNED_RC0"
        if proc.returncode == 0
        else "WAVE4_GPU3_EXACTLY_ONCE_PROCESS_RETURNED_NONZERO"
    ),
    "command_fingerprint": EXPECTED_COMMAND_FINGERPRINT,
    "guard_consumed": True,
    "guard_path": str(GUARD_PATH),
    "guard_sha256": guard_sha,
    "guard_rerun_forbidden": True,
    "preflight": preflight,
    "process": {
        "returncode": int(proc.returncode),
        "started_at_utc": launch_started,
        "finished_at_utc": launch_finished,
        "stdout_path": str(STDOUT_LOG),
        "stdout_sha256": stdout_sha,
        "stderr_path": str(STDERR_LOG),
        "stderr_sha256": stderr_sha,
    },
    "checks": {
        "command_plan_sha_exact": True,
        "command_fingerprint_recomputed_exact": True,
        "latest_manifest_sha_exact": True,
        "source_snapshot_count_10": len(source_snapshots) == 10,
        "source_wave_index_3_all_10": True,
        "source_frontier_exact_8_all_10": True,
        "physical_gpu_index_exact_3": True,
        "physical_gpu_uuid_exact": matches[0]["uuid"] == EXPECTED_GPU_UUID,
        "guard_created_atomically_before_launch": True,
        "guard_consumed": True,
        "source_snapshots_unchanged_all_10": all(source_unchanged.values()),
        "single_process_launch_completed": True,
        "process_returncode_zero": proc.returncode == 0,
    },
    "source_snapshot_unchanged": source_unchanged,
    "gpu_used": True,
    "search_executed": True,
    "formal_runner_modified": False,
    "replay_modified": False,
    "training_started": False,
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R24_AUDIT_WAVE4_NONREPEATING_FRONTIER_RESULT"
    ),
}
REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True),
    encoding="utf-8",
)

# Always print a compact completion record. The process return code is recorded
# but is NOT propagated as the shell RC, because the fingerprint is consumed
# and the next legal action is always post-execution audit, never rerun.
print("R23_PROCESS_RETURNED=true")
print(f"EXECUTION_RC={proc.returncode}")
print(f"COMMAND_FINGERPRINT={EXPECTED_COMMAND_FINGERPRINT}")
print(f"GUARD_CONSUMED=true")
print(f"GUARD_PATH={GUARD_PATH}")
print(f"GUARD_SHA256={guard_sha}")
print(f"STDOUT_LOG={STDOUT_LOG}")
print(f"STDOUT_SHA256={stdout_sha}")
print(f"STDERR_LOG={STDERR_LOG}")
print(f"STDERR_SHA256={stderr_sha}")
print(f"SOURCE_SNAPSHOTS_UNCHANGED_ALL_10={str(all(source_unchanged.values())).lower()}")
print(f"REPORT={REPORT}")
print("NEXT_ACTION=R46_R14_R4_R3_R3_R6_R24_AUDIT_WAVE4_NONREPEATING_FRONTIER_RESULT")
PY_EXEC

# Read the report if the guarded process returned and R23 persisted one.
if [ -s "$REPORT" ]; then
  CLASSIFICATION="$("$PYTHON" - "$REPORT" <<'PY_SUM'
import json, sys
d=json.load(open(sys.argv[1]))
print(d["classification"])
PY_SUM
)"
  EXECUTION_RC="$("$PYTHON" - "$REPORT" <<'PY_RC'
import json, sys
d=json.load(open(sys.argv[1]))
print(d["process"]["returncode"])
PY_RC
)"
  GUARD_PATH="$("$PYTHON" - "$REPORT" <<'PY_GP'
import json, sys
d=json.load(open(sys.argv[1]))
print(d["guard_path"])
PY_GP
)"
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R23_${CLASSIFICATION}"
    echo "AUDIT_MODE=EXACTLY_ONCE_GPU3_WAVE4_EXECUTION"
    echo "GPU_USED=true"
    echo "SEARCH_EXECUTED=true"
    echo "GUARD_CONSUMED=true"
    echo "RERUN_FORBIDDEN=true"
    echo "EXECUTION_RC=${EXECUTION_RC}"
    echo "COMMAND_FINGERPRINT=${EXPECTED_COMMAND_FINGERPRINT}"
    echo "GUARD_PATH=${GUARD_PATH}"
    echo "STDOUT_LOG=${STDOUT_LOG}"
    echo "STDERR_LOG=${STDERR_LOG}"
    echo "REPORT=${REPORT}"
    echo "NEXT_ACTION=R46_R14_R4_R3_R3_R6_R24_AUDIT_WAVE4_NONREPEATING_FRONTIER_RESULT"
  } | tee "$RESULT_SUMMARY"
else
  # If this branch occurs after the guard was claimed, DO NOT rerun R23.
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R23_GUARD_OR_LAUNCH_STATE_REQUIRES_FORENSIC_AUDIT"
  echo "RERUN_FORBIDDEN_IF_GUARD_EXISTS=true"
  echo "EXPECTED_COMMAND_FINGERPRINT=${EXPECTED_COMMAND_FINGERPRINT}"
  echo "REPORT_MISSING=true"
  echo "NEXT_ACTION=FORENSIC_CHECK_GUARD_THEN_R24_AUDIT"
fi
