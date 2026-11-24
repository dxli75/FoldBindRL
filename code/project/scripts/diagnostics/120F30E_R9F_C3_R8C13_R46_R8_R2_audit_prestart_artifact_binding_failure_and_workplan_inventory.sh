#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R8_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_artifact_binding_failure_audit_${STAMP}"
REPORT="$OUT/r8_failure_audit.txt"

mkdir -p "$OUT"

LATEST_R8="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R8_R1_SHARED_GPU3_resident_artifact_interface_binding_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr \
  | head -1 \
  | cut -d' ' -f2-
)"

if [ -z "${LATEST_R8:-}" ] || [ ! -d "$LATEST_R8" ]; then
    echo "ERROR=R46_R8_R1_RUN_DIR_NOT_FOUND"
    exit 2
fi

RESULT="$LATEST_R8/r8_result.json"
CONTROLLER_STDERR="$LATEST_R8/controller.stderr.log"
CONTROLLER_STDOUT="$LATEST_R8/controller.stdout.log"
WORKER_STDERR="$LATEST_R8/boltz_worker.stderr.log"

[ -s "$RESULT" ] || {
    echo "ERROR=R46_R8_RESULT_NOT_FOUND"
    exit 3
}

"$PYTHON" - "$PROJECT" "$RESULT" "$CONTROLLER_STDERR" "$CONTROLLER_STDOUT" "$WORKER_STDERR" \
  >"$REPORT" 2>&1 <<'PY'
from __future__ import annotations

import collections
import json
import pathlib
import sys
import traceback

P = pathlib.Path(sys.argv[1]).resolve()
RESULT = pathlib.Path(sys.argv[2]).resolve()
CONTROLLER_STDERR = pathlib.Path(sys.argv[3]).resolve()
CONTROLLER_STDOUT = pathlib.Path(sys.argv[4]).resolve()
WORKER_STDERR = pathlib.Path(sys.argv[5]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.runtime.terminal_boltz_resident_artifact_adapter import (
    TerminalBoltzResidentArtifactAdapter,
)

result = json.loads(RESULT.read_text(encoding="utf-8"))

print(f"SOURCE_R8_RESULT={RESULT}")
print(f"R8_RESULT_STATUS={result.get('status')}")
print(f"R8_ERROR_TYPE={result.get('error_type')}")
print(f"R8_ERROR_MESSAGE={result.get('error_message')}")
print(f"R8_WORKER_STARTED={result.get('worker_started')}")
print(f"R8_WORKER_PID={result.get('worker_pid')}")
print(f"R8_SELECTED_WORKPLAN={result.get('selected_workplan')}")
print(f"R8_SELECTED_TASK_COUNT={result.get('selected_task_count')}")
print(f"R8_SELECTED_PENDING_COUNT={result.get('selected_pending_count')}")

tb = result.get("traceback")
if tb:
    print("===== RESULT_TRACEBACK =====")
    print(tb.rstrip())

def dump_log(label: str, path: pathlib.Path, max_lines: int = 220):
    print(f"===== {label} =====")
    if not path.is_file():
        print(f"{label}_MISSING=true")
        return
    text = path.read_text(encoding="utf-8", errors="ignore")
    lines = text.splitlines()
    print(f"{label}_LINE_COUNT={len(lines)}")
    for line in lines[-max_lines:]:
        print(line)

dump_log("CONTROLLER_STDERR", CONTROLLER_STDERR)
dump_log("CONTROLLER_STDOUT", CONTROLLER_STDOUT)
dump_log("WORKER_STDERR", WORKER_STDERR)

# Workplan inventory: purely read-only. This is the exact selection surface
# used by R46_R8, but here we inventory all outcomes instead of failing on the
# first missing eligibility class.
workplan_root = (P / "cache" / "boltz2_complex_workplans").resolve()
cache = (P / "cache" / "boltz2").resolve()

print(f"WORKPLAN_ROOT={workplan_root}")
print(f"WORKPLAN_ROOT_EXISTS={str(workplan_root.is_dir()).lower()}")

adapter = TerminalBoltzResidentArtifactAdapter(
    project_root=P,
    boltz_cache=cache,
    physical_gpu_id=3,
)

candidates = []
if workplan_root.is_dir():
    candidates = sorted(
        (p for p in workplan_root.glob("*.json") if p.is_file()),
        key=lambda p: (p.stat().st_mtime_ns, p.name),
        reverse=True,
    )

print(f"WORKPLAN_FILE_COUNT={len(candidates)}")

rows = []
errors = []
for candidate in candidates[:1000]:
    try:
        plan = adapter.build_request_plan(candidate)
    except Exception as exc:
        errors.append(
            {
                "file": candidate.name,
                "error_type": type(exc).__name__,
                "error_message": str(exc),
            }
        )
        continue

    total = len(plan.runtime_request_keys)
    pending = len(plan.pending_records)
    cached = len(plan.cached_runtime_request_keys)

    rows.append(
        {
            "path": str(candidate),
            "name": candidate.name,
            "target_id": plan.target_id,
            "total": total,
            "pending": pending,
            "cached": cached,
            "fully_fresh": (
                total >= 1
                and pending == total
                and cached == 0
            ),
            "r8_original_eligible": (
                1 <= total <= 4
                and pending == total
                and cached == 0
            ),
        }
    )

print(f"WORKPLAN_PARSE_READY_COUNT={len(rows)}")
print(f"WORKPLAN_PARSE_ERROR_COUNT={len(errors)}")

dist = collections.Counter(
    (r["total"], r["pending"], r["cached"])
    for r in rows
)
print("===== WORKPLAN_DISTRIBUTION total,pending,cached=count =====")
for key, count in sorted(dist.items()):
    print(f"{key[0]},{key[1]},{key[2]}={count}")

fully_fresh = [r for r in rows if r["fully_fresh"]]
original_eligible = [r for r in rows if r["r8_original_eligible"]]

print(f"FULLY_FRESH_WORKPLAN_COUNT={len(fully_fresh)}")
print(f"R8_ORIGINAL_ELIGIBLE_WORKPLAN_COUNT={len(original_eligible)}")

if fully_fresh:
    smallest = sorted(
        fully_fresh,
        key=lambda r: (
            r["total"],
            r["name"],
        ),
    )[:20]
    print("===== SMALLEST_FULLY_FRESH_WORKPLANS =====")
    for r in smallest:
        print(
            "FULLY_FRESH "
            f"total={r['total']} "
            f"pending={r['pending']} "
            f"cached={r['cached']} "
            f"target={r['target_id']} "
            f"path={r['path']}"
        )

if original_eligible:
    print("===== ORIGINAL_R8_ELIGIBLE_WORKPLANS =====")
    for r in original_eligible[:20]:
        print(
            "R8_ELIGIBLE "
            f"total={r['total']} "
            f"pending={r['pending']} "
            f"cached={r['cached']} "
            f"target={r['target_id']} "
            f"path={r['path']}"
        )

if errors:
    print("===== WORKPLAN_PARSE_ERRORS =====")
    counter = collections.Counter(
        (e["error_type"], e["error_message"])
        for e in errors
    )
    for (etype, message), count in counter.most_common(30):
        print(
            f"WORKPLAN_ERROR count={count} "
            f"type={etype} "
            f"message={message}"
        )

# Classify the R8_R1 failure based on exact result + inventory.
worker_started = bool(result.get("worker_started"))
error_message = str(result.get("error_message") or "")

if worker_started:
    failure_class = "WORKER_OR_POSTSTART_RUNTIME_FAILURE"
elif "no genuine 1-4 task Boltz workplan" in error_message:
    if fully_fresh:
        failure_class = "R8_SELECTION_CAP_TOO_STRICT_FULLY_FRESH_WORKPLANS_EXIST_ABOVE_4_TASKS"
    else:
        failure_class = "NO_FULLY_FRESH_EXISTING_WORKPLAN"
elif result.get("selected_workplan"):
    failure_class = "PRESTART_SELECTED_WORKPLAN_CONFIGURATION_FAILURE"
else:
    failure_class = "PRESTART_WORKPLAN_DISCOVERY_OR_PLAN_BUILD_FAILURE"

print(f"R46_R8_R1_FAILURE_CLASS={failure_class}")

# Recommend the next safe step.
if (
    failure_class
    == "R8_SELECTION_CAP_TOO_STRICT_FULLY_FRESH_WORKPLANS_EXIST_ABOVE_4_TASKS"
):
    min_total = min(r["total"] for r in fully_fresh)
    print(f"MIN_FULLY_FRESH_WORKPLAN_TASK_COUNT={min_total}")
    print("R46_R8_R3_CAN_USE_EXISTING_FULLY_FRESH_WORKPLAN=true")
    print("R46_R8_R3_SYNTHETIC_REQUEST_IDENTITY_REQUIRED=false")
elif failure_class == "NO_FULLY_FRESH_EXISTING_WORKPLAN":
    partial = [
        r for r in rows
        if r["pending"] > 0 and r["cached"] > 0
    ]
    print(f"PARTIALLY_CACHED_WORKPLAN_COUNT={len(partial)}")
    print("R46_R8_R3_CAN_USE_EXISTING_FULLY_FRESH_WORKPLAN=false")
    print("R46_R8_R3_REQUIRES_PARTIAL_CACHE_AWARE_ARTIFACT_STRATEGY=true")
else:
    print("R46_R8_R3_CAN_USE_EXISTING_FULLY_FRESH_WORKPLAN=unknown")

print("GPU_REQUIRED=false")
print("SOURCE_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("BOLTZ_INFERENCE_EXECUTED=false")
print("TERMINAL_EVALUATION_STARTED=false")
PY

RC=$?

{
    echo "CLASSIFICATION=R46_R8_R2_PRESTART_ARTIFACT_BINDING_FAILURE_AUDITED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "NATIVE_BACKUP_STARTED=false"

    grep -E \
'^(R8_RESULT_STATUS|R8_ERROR_TYPE|R8_ERROR_MESSAGE|R8_WORKER_STARTED|R8_WORKER_PID|R8_SELECTED_WORKPLAN|R8_SELECTED_TASK_COUNT|R8_SELECTED_PENDING_COUNT|WORKPLAN_FILE_COUNT|WORKPLAN_PARSE_READY_COUNT|WORKPLAN_PARSE_ERROR_COUNT|FULLY_FRESH_WORKPLAN_COUNT|R8_ORIGINAL_ELIGIBLE_WORKPLAN_COUNT|R46_R8_R1_FAILURE_CLASS|MIN_FULLY_FRESH_WORKPLAN_TASK_COUNT|PARTIALLY_CACHED_WORKPLAN_COUNT|R46_R8_R3_CAN_USE_EXISTING_FULLY_FRESH_WORKPLAN|R46_R8_R3_SYNTHETIC_REQUEST_IDENTITY_REQUIRED|R46_R8_R3_REQUIRES_PARTIAL_CACHE_AWARE_ARTIFACT_STRATEGY)=' \
      "$REPORT" || true

    echo "AUDIT_RC=$RC"
    echo "NEXT=R46_R8_R3_PATCH_ONLY_THE_CONFIRMED_PRESTART_ARTIFACT_SELECTION_OR_PLAN_BINDING_GAP"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R8_R2_STATUS=$([ "$RC" -eq 0 ] && echo PASS || echo REVIEW)"
    echo "REPORT=$REPORT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
