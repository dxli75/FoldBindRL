#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R26"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_freeze_env_bound_wave4_command_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r26_env_bound_command.json"
NEW_PLAN="$OUT/wave4_gpu3_env_bound_exactly_once_command_plan.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r26_details.txt"

OLD_FINGERPRINT="0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
OLD_GUARD_SHA="35ca96d10cf1d0fd736ad0b869407ba36a8fcf6b8cee5de68466ed7b3ffdace3"

EXPECTED_OLD_COMMAND_PLAN_SHA="3e27e043e9cf62323caf01d93a2dec13852b4d703beeebd6d4e1e5d56b93f2bd"
EXPECTED_LATEST_MANIFEST_SHA="30e02dc1fcdf7b86495c9c56b657ab28a5df7eb4d051c459b3a10882a377afd3"
EXPECTED_ENV_PLAN_SHA="3bf62e2df2be664acc0ef62b46113ff625bfa06e92aab3b86e73b39185fe40a0"
EXPECTED_ENV_PLAN_FP="e7adbb00c466a01c4ef989e81f8ed9087b131aa8ee685f1aadd58d927e0e8d99"

EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_EXECUTOR_SHA="3bc64ad314dcdb409c5239de56c833a9667ce002183756b24a03102b19016fbb"
EXPECTED_SNAPSHOT_SHA="7a3f610e965fc7b51f158dcc54b3673e6765fa19765720261a5da82f9f676498"
EXPECTED_SEARCH_SHA="509c3a9170698d1e952824eb48d8c8bca871407bb99b47aef646cf45f28ccfc8"

CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
OLD_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${OLD_FINGERPRINT}.json"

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
R24_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R24_audit_wave4_nonrepeating_frontier_result_*')"
R25_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R25_audit_gpu_visibility_binding_*')"

[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"
[ -n "$R24_DIR" ] && [ -d "$R24_DIR" ] || fail 2 "R24_DIR_NOT_FOUND"
[ -n "$R25_DIR" ] && [ -d "$R25_DIR" ] || fail 2 "R25_DIR_NOT_FOUND"

OLD_PLAN="$R22_R4_DIR/wave4_gpu3_exactly_once_command_plan.json"
LATEST_MANIFEST="$R22_R4_DIR/wave3_migrated_latest_snapshot_manifest.json"
R24_REPORT="$R24_DIR/r46_r14_r4_r3_r3_r6_r24_wave4_forensic.json"
R25_REPORT="$R25_DIR/r46_r14_r4_r3_r3_r6_r25_gpu_visibility_binding.json"
ENV_PLAN="$R25_DIR/wave4_gpu3_visibility_environment_plan.json"

for f in "$OLD_PLAN" "$LATEST_MANIFEST" "$R24_REPORT" "$R25_REPORT" "$ENV_PLAN" \
         "$OLD_GUARD" "$CANARY" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$OLD_PLAN" | awk '{print $1}')" = "$EXPECTED_OLD_COMMAND_PLAN_SHA" ] || fail 2 "OLD_COMMAND_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$LATEST_MANIFEST" | awk '{print $1}')" = "$EXPECTED_LATEST_MANIFEST_SHA" ] || fail 2 "LATEST_MANIFEST_SHA_DIFFERS"
[ "$(sha256sum "$ENV_PLAN" | awk '{print $1}')" = "$EXPECTED_ENV_PLAN_SHA" ] || fail 2 "ENV_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$OLD_GUARD" | awk '{print $1}')" = "$OLD_GUARD_SHA" ] || fail 2 "OLD_GUARD_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] || fail 2 "SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] || fail 2 "SEARCH_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$OLD_PLAN" "$LATEST_MANIFEST" "$R24_REPORT" "$R25_REPORT" \
  "$ENV_PLAN" "$OLD_GUARD" "$CANARY" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" \
  "$NEW_PLAN" \
  >"$REPORT" <<'PY_FREEZE'
from __future__ import annotations

import hashlib
import json
import os
import pathlib
import subprocess
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
OLD_PLAN = pathlib.Path(sys.argv[2]).resolve()
LATEST_MANIFEST = pathlib.Path(sys.argv[3]).resolve()
R24_REPORT = pathlib.Path(sys.argv[4]).resolve()
R25_REPORT = pathlib.Path(sys.argv[5]).resolve()
ENV_PLAN = pathlib.Path(sys.argv[6]).resolve()
OLD_GUARD = pathlib.Path(sys.argv[7]).resolve()
CANARY = pathlib.Path(sys.argv[8]).resolve()
EXECUTOR = pathlib.Path(sys.argv[9]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[10]).resolve()
SEARCH = pathlib.Path(sys.argv[11]).resolve()
NEW_PLAN = pathlib.Path(sys.argv[12]).resolve()

OLD_FINGERPRINT = "0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
EXPECTED_ENV_PLAN_FP = "e7adbb00c466a01c4ef989e81f8ed9087b131aa8ee685f1aadd58d927e0e8d99"
EXPECTED_GPU_UUID = "GPU-bda049a1-0fd2-b463-9edf-48532c186cf4"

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

def gpu_inventory():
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

if os.environ.get("CUDA_VISIBLE_DEVICES", "") != "":
    raise RuntimeError("R26 must run with CUDA hidden")

old_plan = load(OLD_PLAN)
latest = load(LATEST_MANIFEST)
r24 = load(R24_REPORT)
r25 = load(R25_REPORT)
env_plan = load(ENV_PLAN)
old_guard = load(OLD_GUARD)

if str(old_plan.get("command_fingerprint")) != OLD_FINGERPRINT:
    raise RuntimeError("old command fingerprint differs")
if str(old_guard.get("command_fingerprint")) != OLD_FINGERPRINT:
    raise RuntimeError("old guard fingerprint differs")
if old_guard.get("rerun_forbidden") is not True:
    raise RuntimeError("old guard rerun prohibition differs")
if r24.get("artifact_summary", {}).get("search_crossed_persistence_boundary") is not False:
    raise RuntimeError("R24 search side-effect contract differs")
if r25.get("classification") != (
    "R23_FAILED_BEFORE_SEARCH_BECAUSE_FROZEN_COMMAND_OMITTED_"
    "HISTORICAL_CUDA_VISIBILITY_ENV_GPU3_BINDING_RECOVERED"
):
    raise RuntimeError("R25 classification differs")
if r25.get("checks", {}).get("gpu_visibility_fix_unambiguous") is not True:
    raise RuntimeError("R25 GPU visibility fix is not unambiguous")
if str(env_plan.get("environment_plan_fingerprint")) != EXPECTED_ENV_PLAN_FP:
    raise RuntimeError("R25 environment plan fingerprint differs")

frozen_env = env_plan.get("environment")
if frozen_env != {"CUDA_VISIBLE_DEVICES": "3"}:
    raise RuntimeError(f"frozen GPU environment differs: {frozen_env}")

argv = old_plan.get("argv")
if not isinstance(argv, list) or not argv or not all(isinstance(v, str) for v in argv):
    raise RuntimeError("old frozen argv is invalid")
if "--physical-gpu-id" not in argv or argv[argv.index("--physical-gpu-id") + 1] != "3":
    raise RuntimeError("old argv physical GPU differs")
if "--simulations-per-root" not in argv or argv[argv.index("--simulations-per-root") + 1] != "1":
    raise RuntimeError("old argv simulation count differs")
if "--latest-snapshot-manifest" not in argv:
    raise RuntimeError("old argv latest manifest missing")
if pathlib.Path(
    argv[argv.index("--latest-snapshot-manifest") + 1]
).resolve() != LATEST_MANIFEST:
    raise RuntimeError("old argv latest manifest differs")

rows = latest.get("root_snapshots")
if not isinstance(rows, dict) or len(rows) != 10:
    raise RuntimeError("latest manifest root count differs")

for root_id, row in sorted(rows.items()):
    path = pathlib.Path(row["path"]).resolve()
    if not path.is_file() or sha_file(path) != str(row["sha256"]):
        raise RuntimeError(f"latest input snapshot differs: {root_id}")
    doc = load(path)
    if int(doc.get("wave_index", -1)) != 3:
        raise RuntimeError(f"latest input snapshot wave differs: {root_id}")
    selected_with_frontier = [
        node for node in doc["nodes"]
        if len(node.get("provider_rejected_actions") or []) == 8
    ]
    if len(selected_with_frontier) != 1:
        raise RuntimeError(f"latest input frontier differs: {root_id}")

inventory = gpu_inventory()
gpu3 = [row for row in inventory if row["index"] == 3]
if len(gpu3) != 1 or gpu3[0]["uuid"] != EXPECTED_GPU_UUID:
    raise RuntimeError("physical GPU3 UUID differs")

# R26 changes exactly one execution dimension relative to the consumed R23
# command: the frozen child-process environment.
old_core_for_comparison = {
    "argv": argv,
    "source_wave_index": int(old_plan["source_wave_index"]),
    "expected_output_wave_index": int(old_plan["expected_output_wave_index"]),
    "physical_gpu_index": int(old_plan["physical_gpu_index"]),
    "simulations_per_root": int(old_plan["simulations_per_root"]),
    "canary_wrapper_sha256": str(old_plan["canary_wrapper_sha256"]),
    "latest_snapshot_manifest_sha256": str(
        old_plan["latest_snapshot_manifest_sha256"]
    ),
}
if old_plan.get("environment") not in (None, {}, []):
    raise RuntimeError("consumed R23 command unexpectedly already froze environment")

new_core = {
    "contract": "r46-r14-wave4-gpu3-env-bound-exactly-once-command-v1",
    "execution_status": "FROZEN_NOT_EXECUTED",
    "supersedes_consumed_command_fingerprint": OLD_FINGERPRINT,
    "superseded_command_rerun_forbidden": True,
    "source_environment_plan_path": str(ENV_PLAN),
    "source_environment_plan_sha256": sha_file(ENV_PLAN),
    "source_environment_plan_fingerprint": EXPECTED_ENV_PLAN_FP,
    "canary_wrapper_sha256": sha_file(CANARY),
    "production_source_sha256": {
        "packing_puct_executor.py": sha_file(EXECUTOR),
        "packing_puct_tree_snapshot.py": sha_file(SNAPSHOT),
        "resumable_search_wave.py": sha_file(SEARCH),
    },
    "latest_snapshot_manifest_path": str(LATEST_MANIFEST),
    "latest_snapshot_manifest_sha256": sha_file(LATEST_MANIFEST),
    "source_wave_index": 3,
    "expected_output_wave_index": 4,
    "physical_gpu_index": 3,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "simulations_per_root": 1,
    "argv": argv,
    "environment": frozen_env,
}
new_fingerprint = fp(new_core)

if new_fingerprint == OLD_FINGERPRINT:
    raise RuntimeError("new environment-bound fingerprint did not change")

new_guard = (
    P / "cache" / "exactly_once_gpu_command_guards"
    / f"{new_fingerprint}.json"
)
alternate_new_guard = (
    P / "outputs" / "diagnostics" / "exactly_once_gpu_command_guards"
    / f"{new_fingerprint}.json"
)
if new_guard.exists() or alternate_new_guard.exists():
    raise RuntimeError("new environment-bound fingerprint already consumed")

new_plan = {
    **new_core,
    "command_fingerprint": new_fingerprint,
    "guard_contract": {
        "guard_not_consumed_by_r26": True,
        "next_executor_must_atomically_create_guard_before_process_launch": True,
        "guard_fingerprint": new_fingerprint,
        "rerun_after_guard_creation_forbidden": True,
    },
    "delta_from_consumed_r23": {
        "argv_unchanged": argv == old_plan["argv"],
        "latest_manifest_unchanged": (
            str(LATEST_MANIFEST)
            == str(pathlib.Path(old_plan["latest_snapshot_manifest_path"]).resolve())
        ),
        "source_wave_unchanged": int(old_plan["source_wave_index"]) == 3,
        "expected_output_wave_unchanged":
            int(old_plan["expected_output_wave_index"]) == 4,
        "simulations_per_root_unchanged":
            int(old_plan["simulations_per_root"]) == 1,
        "physical_gpu_argument_unchanged":
            int(old_plan["physical_gpu_index"]) == 3,
        "only_new_execution_contract_dimension": "environment",
        "new_environment": frozen_env,
    },
}
NEW_PLAN.write_text(
    json.dumps(new_plan, indent=2, sort_keys=True),
    encoding="utf-8",
)

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r26-env-bound-command-freeze-v1",
    "audit_mode": "READ_ONLY_NEW_ENV_BOUND_COMMAND_FREEZE_NO_GPU_NO_GUARD",
    "classification": "NEW_WAVE4_GPU3_ENV_BOUND_COMMAND_FINGERPRINT_FROZEN_NOT_EXECUTED",
    "next_action": (
        "R46_R14_R4_R3_R3_R6_R27_EXECUTE_NEW_ENV_BOUND_WAVE4_GPU3_COMMAND_ONCE"
    ),
    "checks": {
        "old_fingerprint_consumed": True,
        "old_fingerprint_rerun_forbidden": True,
        "r24_no_persisted_search_side_effects": True,
        "r25_gpu_visibility_fix_unambiguous": True,
        "frozen_environment_exact_cuda_visible_devices_3":
            frozen_env == {"CUDA_VISIBLE_DEVICES": "3"},
        "old_argv_unchanged": argv == old_plan["argv"],
        "latest_manifest_unchanged": True,
        "input_snapshot_count_10": len(rows) == 10,
        "input_frontier_exact_8_all_10": True,
        "source_wave_exact_3": True,
        "expected_output_wave_exact_4": True,
        "simulations_per_root_exact_1": True,
        "physical_gpu_exact_3": True,
        "physical_gpu_uuid_exact": True,
        "new_fingerprint_differs_from_consumed_old":
            new_fingerprint != OLD_FINGERPRINT,
        "new_guard_absent": not new_guard.exists() and not alternate_new_guard.exists(),
        "guard_not_consumed": True,
        "gpu_hidden_for_r26": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "gpu_not_executed": True,
        "search_not_executed": True,
    },
    "consumed_old_command": {
        "fingerprint": OLD_FINGERPRINT,
        "guard_path": str(OLD_GUARD),
        "guard_sha256": sha_file(OLD_GUARD),
    },
    "environment_plan": {
        "path": str(ENV_PLAN),
        "sha256": sha_file(ENV_PLAN),
        "fingerprint": EXPECTED_ENV_PLAN_FP,
        "environment": frozen_env,
    },
    "new_command_plan": {
        "path": str(NEW_PLAN),
        "sha256": sha_file(NEW_PLAN),
        "command_fingerprint": new_fingerprint,
        "environment": frozen_env,
        "argv": argv,
        "expected_guard_path": str(new_guard),
    },
    "gpu_inventory": inventory,
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_FREEZE

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json
import shlex
import sys

d = json.load(open(sys.argv[1]))
print("CLASSIFICATION=" + d["classification"])
print("NEXT_ACTION=" + d["next_action"])

for key, value in sorted(d["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))

print(
    "OLD_CONSUMED_FINGERPRINT="
    + d["consumed_old_command"]["fingerprint"]
)
print(
    "FROZEN_GPU_ENV="
    + json.dumps(d["environment_plan"]["environment"], sort_keys=True)
)
print(
    "ENVIRONMENT_PLAN_SHA256="
    + d["environment_plan"]["sha256"]
)
print(
    "ENVIRONMENT_PLAN_FINGERPRINT="
    + d["environment_plan"]["fingerprint"]
)

n = d["new_command_plan"]
print("NEW_COMMAND_PLAN=" + n["path"])
print("NEW_COMMAND_PLAN_SHA256=" + n["sha256"])
print("NEW_COMMAND_FINGERPRINT=" + n["command_fingerprint"])
print("NEW_EXPECTED_GUARD_PATH=" + n["expected_guard_path"])
print(
    "NEW_COMMAND_ENV="
    + json.dumps(n["environment"], sort_keys=True)
)
print("NEW_COMMAND_ARGV=" + shlex.join(n["argv"]))
print("GPU_INVENTORY=" + json.dumps(d["gpu_inventory"], sort_keys=True))
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R26_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_NEW_ENV_BOUND_COMMAND_FREEZE_NO_GPU_NO_GUARD"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED=false"
  echo "OLD_R23_RERUN_FORBIDDEN=true"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |OLD_CONSUMED_FINGERPRINT|FROZEN_GPU_ENV|ENVIRONMENT_PLAN_SHA256|ENVIRONMENT_PLAN_FINGERPRINT|NEW_COMMAND_PLAN|NEW_COMMAND_PLAN_SHA256|NEW_COMMAND_FINGERPRINT|NEW_EXPECTED_GUARD_PATH|NEW_COMMAND_ENV|NEW_COMMAND_ARGV|GPU_INVENTORY)' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
