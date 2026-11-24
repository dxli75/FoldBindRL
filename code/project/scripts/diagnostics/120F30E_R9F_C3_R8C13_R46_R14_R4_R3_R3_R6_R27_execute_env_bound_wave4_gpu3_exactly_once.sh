#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R27"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_env_bound_wave4_gpu3_once_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r27_execution.json"
STDOUT_LOG="$OUT/wave4_gpu3.stdout.log"
STDERR_LOG="$OUT/wave4_gpu3.stderr.log"
SUMMARY="$OUT/summary.txt"

EXPECTED_PLAN_SHA="f10766d72ce0a92ee2c30a5a0f02419d2552fab31b73b75cd3cb506fedd0e388"
EXPECTED_FINGERPRINT="ab4c18884298623e9b7064df662215649b8df09398704c2282a112ae7b949c35"
EXPECTED_LATEST_MANIFEST_SHA="30e02dc1fcdf7b86495c9c56b657ab28a5df7eb4d051c459b3a10882a377afd3"
EXPECTED_ENV_PLAN_SHA="3bf62e2df2be664acc0ef62b46113ff625bfa06e92aab3b86e73b39185fe40a0"
EXPECTED_ENV_PLAN_FP="e7adbb00c466a01c4ef989e81f8ed9087b131aa8ee685f1aadd58d927e0e8d99"

OLD_CONSUMED_FINGERPRINT="0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
OLD_GUARD_SHA="35ca96d10cf1d0fd736ad0b869407ba36a8fcf6b8cee5de68466ed7b3ffdace3"

EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"
EXPECTED_GPU_INDEX="3"
EXPECTED_GPU_UUID="GPU-bda049a1-0fd2-b463-9edf-48532c186cf4"

CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
OLD_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${OLD_CONSUMED_FINGERPRINT}.json"
NEW_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${EXPECTED_FINGERPRINT}.json"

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

R26_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R26_freeze_env_bound_wave4_command_*')"
R25_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R25_audit_gpu_visibility_binding_*')"
R22_R4_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4_build_exact_manifest_and_command_*')"

[ -n "$R26_DIR" ] && [ -d "$R26_DIR" ] || fail 2 "R26_DIR_NOT_FOUND"
[ -n "$R25_DIR" ] && [ -d "$R25_DIR" ] || fail 2 "R25_DIR_NOT_FOUND"
[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"

PLAN="$R26_DIR/wave4_gpu3_env_bound_exactly_once_command_plan.json"
ENV_PLAN="$R25_DIR/wave4_gpu3_visibility_environment_plan.json"
LATEST_MANIFEST="$R22_R4_DIR/wave3_migrated_latest_snapshot_manifest.json"

for f in "$PLAN" "$ENV_PLAN" "$LATEST_MANIFEST" "$OLD_GUARD" \
         "$CANARY" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$PLAN" | awk '{print $1}')" = "$EXPECTED_PLAN_SHA" ] || fail 2 "PLAN_SHA_DIFFERS"
[ "$(sha256sum "$ENV_PLAN" | awk '{print $1}')" = "$EXPECTED_ENV_PLAN_SHA" ] || fail 2 "ENV_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$LATEST_MANIFEST" | awk '{print $1}')" = "$EXPECTED_LATEST_MANIFEST_SHA" ] || fail 2 "LATEST_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$OLD_GUARD" | awk '{print $1}')" = "$OLD_GUARD_SHA" ] || fail 2 "OLD_GUARD_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"

if [ -e "$NEW_GUARD" ]; then
  fail 40 "NEW_FINGERPRINT_ALREADY_CONSUMED_RERUN_FORBIDDEN"
fi

# All preflight checks, atomic guard creation, and the single env-bound GPU
# process launch happen in one Python process.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PLAN" "$ENV_PLAN" "$LATEST_MANIFEST" "$OLD_GUARD" \
  "$CANARY" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" \
  "$STDOUT_LOG" "$STDERR_LOG" "$REPORT" \
  "$EXPECTED_PLAN_SHA" "$EXPECTED_FINGERPRINT" \
  "$EXPECTED_ENV_PLAN_SHA" "$EXPECTED_ENV_PLAN_FP" \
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
PLAN = pathlib.Path(sys.argv[2]).resolve()
ENV_PLAN = pathlib.Path(sys.argv[3]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[4]).resolve()
OLD_GUARD = pathlib.Path(sys.argv[5]).resolve()
CANARY = pathlib.Path(sys.argv[6]).resolve()
EXECUTOR = pathlib.Path(sys.argv[7]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[8]).resolve()
SEARCH = pathlib.Path(sys.argv[9]).resolve()
STDOUT_LOG = pathlib.Path(sys.argv[10]).resolve()
STDERR_LOG = pathlib.Path(sys.argv[11]).resolve()
REPORT = pathlib.Path(sys.argv[12]).resolve()
EXPECTED_PLAN_SHA = sys.argv[13]
EXPECTED_FINGERPRINT = sys.argv[14]
EXPECTED_ENV_PLAN_SHA = sys.argv[15]
EXPECTED_ENV_PLAN_FP = sys.argv[16]
EXPECTED_LATEST_MANIFEST_SHA = sys.argv[17]
EXPECTED_GPU_INDEX = int(sys.argv[18])
EXPECTED_GPU_UUID = sys.argv[19]

OLD_CONSUMED_FINGERPRINT = "0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
NEW_GUARD_DIR = P / "cache" / "exactly_once_gpu_command_guards"
NEW_GUARD = NEW_GUARD_DIR / f"{EXPECTED_FINGERPRINT}.json"
ALT_NEW_GUARD = (
    P / "outputs" / "diagnostics" / "exactly_once_gpu_command_guards"
    / f"{EXPECTED_FINGERPRINT}.json"
)

def now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()

def load(path: pathlib.Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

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
    fd = os.open(
        str(path),
        os.O_WRONLY | os.O_CREAT | os.O_EXCL,
        0o640,
    )
    try:
        with os.fdopen(fd, "wb", closefd=False) as handle:
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
    finally:
        os.close(fd)
    fsync_dir(path.parent)

def gpu_inventory() -> list[dict[str, Any]]:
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
        if len(parts) == 3:
            rows.append({
                "index": int(parts[0]),
                "uuid": parts[1],
                "name": parts[2],
            })
    return rows

# ------------------------------------------------------------------
# Preflight. No new guard exists yet.
# ------------------------------------------------------------------
if sha_file(PLAN) != EXPECTED_PLAN_SHA:
    raise RuntimeError("R26 command plan SHA differs")
if sha_file(ENV_PLAN) != EXPECTED_ENV_PLAN_SHA:
    raise RuntimeError("R25 environment plan SHA differs")
if sha_file(LATEST_MANIFEST) != EXPECTED_LATEST_MANIFEST_SHA:
    raise RuntimeError("latest snapshot manifest SHA differs")

plan = load(PLAN)
env_plan = load(ENV_PLAN)
latest = load(LATEST_MANIFEST)
old_guard = load(OLD_GUARD)

if str(plan.get("command_fingerprint")) != EXPECTED_FINGERPRINT:
    raise RuntimeError("new command fingerprint differs")
if str(plan.get("supersedes_consumed_command_fingerprint")) != OLD_CONSUMED_FINGERPRINT:
    raise RuntimeError("superseded fingerprint differs")
if plan.get("superseded_command_rerun_forbidden") is not True:
    raise RuntimeError("superseded command rerun contract differs")
if str(old_guard.get("command_fingerprint")) != OLD_CONSUMED_FINGERPRINT:
    raise RuntimeError("old guard fingerprint differs")
if old_guard.get("rerun_forbidden") is not True:
    raise RuntimeError("old guard rerun prohibition differs")

env = plan.get("environment")
if env != {"CUDA_VISIBLE_DEVICES": "3"}:
    raise RuntimeError(f"new child-process environment differs: {env}")
if env_plan.get("environment") != env:
    raise RuntimeError("R25 environment plan differs")
if str(env_plan.get("environment_plan_fingerprint")) != EXPECTED_ENV_PLAN_FP:
    raise RuntimeError("R25 environment plan fingerprint differs")

# Recompute the new fingerprint from exactly the fields frozen by R26.
new_core = {
    key: value
    for key, value in plan.items()
    if key not in ("command_fingerprint", "guard_contract", "delta_from_consumed_r23")
}
if fp(new_core) != EXPECTED_FINGERPRINT:
    raise RuntimeError("recomputed new command fingerprint differs")

argv = plan.get("argv")
if not isinstance(argv, list) or not argv or not all(isinstance(v, str) for v in argv):
    raise RuntimeError("frozen argv invalid")
if pathlib.Path(argv[0]).resolve() != pathlib.Path(sys.executable).resolve():
    raise RuntimeError("frozen Python executable differs")
if pathlib.Path(argv[1]).resolve() != CANARY:
    raise RuntimeError("frozen canary wrapper differs")
if "--physical-gpu-id" not in argv or int(argv[argv.index("--physical-gpu-id") + 1]) != 3:
    raise RuntimeError("physical GPU argument differs")
if "--simulations-per-root" not in argv or int(argv[argv.index("--simulations-per-root") + 1]) != 1:
    raise RuntimeError("simulations-per-root differs")
if "--write" not in argv:
    raise RuntimeError("write flag missing")
if "--latest-snapshot-manifest" not in argv:
    raise RuntimeError("latest snapshot manifest argument missing")
if pathlib.Path(
    argv[argv.index("--latest-snapshot-manifest") + 1]
).resolve() != LATEST_MANIFEST:
    raise RuntimeError("latest snapshot manifest argument differs")

rows = latest.get("root_snapshots")
if not isinstance(rows, dict) or len(rows) != 10:
    raise RuntimeError("input snapshot inventory differs")

source_snapshots = {}
for root_id, row in sorted(rows.items()):
    path = pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"input snapshot missing: {root_id}")
    observed = sha_file(path)
    if observed != str(row["sha256"]):
        raise RuntimeError(f"input snapshot SHA differs: {root_id}")
    doc = load(path)
    if int(doc.get("wave_index", -1)) != 3:
        raise RuntimeError(f"input snapshot wave differs: {root_id}")
    selected = [
        node for node in doc["nodes"]
        if len(node.get("provider_rejected_actions") or []) == 8
    ]
    if len(selected) != 1:
        raise RuntimeError(f"input rejected frontier differs: {root_id}")
    source_snapshots[str(root_id)] = {
        "path": str(path),
        "sha256": observed,
        "snapshot_fingerprint": str(doc["snapshot_fingerprint"]),
    }

inventory = gpu_inventory()
gpu3 = [row for row in inventory if row["index"] == EXPECTED_GPU_INDEX]
if len(gpu3) != 1:
    raise RuntimeError("physical GPU3 is not uniquely resolved")
if gpu3[0]["uuid"] != EXPECTED_GPU_UUID:
    raise RuntimeError("physical GPU3 UUID differs")

if NEW_GUARD.exists() or ALT_NEW_GUARD.exists():
    raise RuntimeError("new fingerprint already consumed; execution forbidden")

# Build the exact child environment. Preserve all ambient environment values,
# but explicitly and immutably bind CUDA visibility to physical GPU3.
child_env = os.environ.copy()
child_env.update(env)

preflight = {
    "command_plan_path": str(PLAN),
    "command_plan_sha256": sha_file(PLAN),
    "command_fingerprint": EXPECTED_FINGERPRINT,
    "supersedes_consumed_fingerprint": OLD_CONSUMED_FINGERPRINT,
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "environment_plan_path": str(ENV_PLAN),
    "environment_plan_sha256": sha_file(ENV_PLAN),
    "environment_plan_fingerprint": EXPECTED_ENV_PLAN_FP,
    "child_environment": env,
    "physical_gpu_index": EXPECTED_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "observed_gpu": gpu3[0],
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "simulations_per_root": 1,
    "root_count": 10,
    "source_snapshots": source_snapshots,
    "argv": argv,
}

# ------------------------------------------------------------------
# Point of no return. Consume new fingerprint BEFORE the one process launch.
# Guard is immutable and is never removed, even if the child returns nonzero.
# ------------------------------------------------------------------
guard_core = {
    "contract": "foldbindrl-exactly-once-gpu-command-guard-v1",
    "command_fingerprint": EXPECTED_FINGERPRINT,
    "supersedes_consumed_command_fingerprint": OLD_CONSUMED_FINGERPRINT,
    "command_plan_path": str(PLAN),
    "command_plan_sha256": sha_file(PLAN),
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "environment_plan_path": str(ENV_PLAN),
    "environment_plan_sha256": sha_file(ENV_PLAN),
    "environment": env,
    "claimed_at_utc": now(),
    "claim_state": "CLAIMED_BEFORE_PROCESS_LAUNCH",
    "rerun_forbidden": True,
    "physical_gpu_index": EXPECTED_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "argv": argv,
}
atomic_exclusive_write(NEW_GUARD, canonical_bytes(guard_core))
guard_sha = sha_file(NEW_GUARD)

launch_started = now()

# ------------------------------------------------------------------
# Exactly one env-bound canary process launch. No retry branch exists.
# ------------------------------------------------------------------
STDOUT_LOG.parent.mkdir(parents=True, exist_ok=True)
with STDOUT_LOG.open("wb") as out_handle, STDERR_LOG.open("wb") as err_handle:
    proc = subprocess.run(
        argv,
        cwd=str(P),
        env=child_env,
        stdin=subprocess.DEVNULL,
        stdout=out_handle,
        stderr=err_handle,
        check=False,
    )

launch_finished = now()

source_unchanged = {}
for root_id, row in source_snapshots.items():
    path = pathlib.Path(row["path"])
    source_unchanged[root_id] = (
        path.is_file() and sha_file(path) == row["sha256"]
    )

stdout_sha = sha_file(STDOUT_LOG)
stderr_sha = sha_file(STDERR_LOG)

result = {
    "contract": "r46-r14-r4-r3-r3-r6-r27-env-bound-wave4-execution-v1",
    "classification": (
        "ENV_BOUND_WAVE4_GPU3_EXACTLY_ONCE_PROCESS_RETURNED_RC0"
        if proc.returncode == 0
        else "ENV_BOUND_WAVE4_GPU3_EXACTLY_ONCE_PROCESS_RETURNED_NONZERO"
    ),
    "command_fingerprint": EXPECTED_FINGERPRINT,
    "supersedes_consumed_command_fingerprint": OLD_CONSUMED_FINGERPRINT,
    "guard_consumed": True,
    "guard_path": str(NEW_GUARD),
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
        "new_command_plan_sha_exact": True,
        "new_command_fingerprint_recomputed_exact": True,
        "old_consumed_fingerprint_not_reused": True,
        "latest_manifest_sha_exact": True,
        "child_cuda_visible_devices_exact_3": env == {"CUDA_VISIBLE_DEVICES": "3"},
        "source_snapshot_count_10": len(source_snapshots) == 10,
        "source_wave_index_3_all_10": True,
        "source_frontier_exact_8_all_10": True,
        "physical_gpu_index_exact_3": True,
        "physical_gpu_uuid_exact": gpu3[0]["uuid"] == EXPECTED_GPU_UUID,
        "guard_created_atomically_before_launch": True,
        "guard_consumed": True,
        "single_env_bound_process_launch_completed": True,
        "source_snapshots_unchanged_all_10": all(source_unchanged.values()),
        "process_returncode_zero": proc.returncode == 0,
    },
    "source_snapshot_unchanged": source_unchanged,
    "gpu_used": True,
    "search_process_launched": True,
    "formal_runner_modified": False,
    "replay_modified": False,
    "training_started": False,
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R28_AUDIT_ENV_BOUND_WAVE4_NONREPEATING_FRONTIER_RESULT"
    ),
}
REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True),
    encoding="utf-8",
)

print("R27_PROCESS_RETURNED=true")
print(f"EXECUTION_RC={proc.returncode}")
print(f"COMMAND_FINGERPRINT={EXPECTED_FINGERPRINT}")
print(f"OLD_CONSUMED_FINGERPRINT={OLD_CONSUMED_FINGERPRINT}")
print("CHILD_CUDA_VISIBLE_DEVICES=3")
print("GUARD_CONSUMED=true")
print(f"GUARD_PATH={NEW_GUARD}")
print(f"GUARD_SHA256={guard_sha}")
print(f"STDOUT_LOG={STDOUT_LOG}")
print(f"STDOUT_SHA256={stdout_sha}")
print(f"STDERR_LOG={STDERR_LOG}")
print(f"STDERR_SHA256={stderr_sha}")
print(
    "SOURCE_SNAPSHOTS_UNCHANGED_ALL_10="
    + str(all(source_unchanged.values())).lower()
)
print(f"REPORT={REPORT}")
print(
    "NEXT_ACTION="
    "R46_R14_R4_R3_R3_R6_R28_AUDIT_ENV_BOUND_WAVE4_NONREPEATING_FRONTIER_RESULT"
)
PY_EXEC

if [ -s "$REPORT" ]; then
  "$PYTHON" - "$REPORT" "$SUMMARY" <<'PY_SUMMARY'
import json
import pathlib
import sys

report = pathlib.Path(sys.argv[1])
summary = pathlib.Path(sys.argv[2])
d = json.loads(report.read_text(encoding="utf-8"))

lines = [
    "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R27_" + d["classification"],
    "AUDIT_MODE=EXACTLY_ONCE_ENV_BOUND_GPU3_WAVE4_EXECUTION",
    "GPU_USED=true",
    "SEARCH_PROCESS_LAUNCHED=true",
    "GUARD_CONSUMED=true",
    "RERUN_FORBIDDEN=true",
    "EXECUTION_RC=" + str(d["process"]["returncode"]),
    "COMMAND_FINGERPRINT=" + d["command_fingerprint"],
    "OLD_CONSUMED_FINGERPRINT=" + d["supersedes_consumed_command_fingerprint"],
    "CHILD_CUDA_VISIBLE_DEVICES=" + d["preflight"]["child_environment"]["CUDA_VISIBLE_DEVICES"],
    "GUARD_PATH=" + d["guard_path"],
    "STDOUT_LOG=" + d["process"]["stdout_path"],
    "STDERR_LOG=" + d["process"]["stderr_path"],
    "SOURCE_SNAPSHOTS_UNCHANGED_ALL_10="
        + str(d["checks"]["source_snapshots_unchanged_all_10"]).lower(),
    "REPORT=" + str(report),
    "NEXT_ACTION=" + d["next_action"],
]
summary.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY_SUMMARY
else
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R27_GUARD_OR_LAUNCH_STATE_REQUIRES_FORENSIC_AUDIT"
  echo "RERUN_FORBIDDEN_IF_NEW_GUARD_EXISTS=true"
  echo "EXPECTED_NEW_FINGERPRINT=${EXPECTED_FINGERPRINT}"
  echo "NEXT_ACTION=FORENSIC_CHECK_NEW_GUARD_THEN_R28_AUDIT"
fi
