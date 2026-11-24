#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R25"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_gpu_visibility_binding_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r25_gpu_visibility_binding.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r25_details.txt"
ENV_PLAN="$OUT/wave4_gpu3_visibility_environment_plan.json"

EXPECTED_OLD_FINGERPRINT="0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
EXPECTED_OLD_GUARD_SHA="35ca96d10cf1d0fd736ad0b869407ba36a8fcf6b8cee5de68466ed7b3ffdace3"
EXPECTED_GPU_INDEX="3"
EXPECTED_GPU_UUID="GPU-bda049a1-0fd2-b463-9edf-48532c186cf4"
CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"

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

R23_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R23_execute_wave4_gpu3_once_*')"
R24_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R24_audit_wave4_nonrepeating_frontier_result_*')"
R22_R4_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R22_R4_build_exact_manifest_and_command_*')"
R10_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_execute_visit_authority_gpu3_canary_*')"
R9_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R9_patch_visit_authority_and_freeze_*')"

[ -n "$R23_DIR" ] && [ -d "$R23_DIR" ] || fail 2 "R23_DIR_NOT_FOUND"
[ -n "$R24_DIR" ] && [ -d "$R24_DIR" ] || fail 2 "R24_DIR_NOT_FOUND"
[ -n "$R22_R4_DIR" ] && [ -d "$R22_R4_DIR" ] || fail 2 "R22_R4_DIR_NOT_FOUND"
[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R9_DIR" ] && [ -d "$R9_DIR" ] || fail 2 "R9_DIR_NOT_FOUND"

R23_REPORT="$R23_DIR/r46_r14_r4_r3_r3_r6_r23_execution.json"
R24_REPORT="$R24_DIR/r46_r14_r4_r3_r3_r6_r24_wave4_forensic.json"
COMMAND_PLAN="$R22_R4_DIR/wave4_gpu3_exactly_once_command_plan.json"
OLD_GUARD="$PROJECT/cache/exactly_once_gpu_command_guards/${EXPECTED_OLD_FINGERPRINT}.json"
R10_LOG="$R10_DIR/visit_authority_gpu3_canary.log"
R9_COMMAND="$R9_DIR/r46_r14_visit_authority_gpu3_canary_command.sh"

for f in "$R23_REPORT" "$R24_REPORT" "$COMMAND_PLAN" "$OLD_GUARD" \
         "$R10_LOG" "$R9_COMMAND" "$CANARY" "$PYTHON"; do
  [ -e "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$OLD_GUARD" | awk '{print $1}')" = "$EXPECTED_OLD_GUARD_SHA" ] || fail 2 "OLD_GUARD_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R23_REPORT" "$R24_REPORT" "$COMMAND_PLAN" "$OLD_GUARD" \
  "$R10_LOG" "$R9_COMMAND" "$CANARY" \
  "$EXPECTED_GPU_INDEX" "$EXPECTED_GPU_UUID" "$ENV_PLAN" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R23_REPORT = pathlib.Path(sys.argv[2]).resolve()
R24_REPORT = pathlib.Path(sys.argv[3]).resolve()
COMMAND_PLAN = pathlib.Path(sys.argv[4]).resolve()
OLD_GUARD = pathlib.Path(sys.argv[5]).resolve()
R10_LOG = pathlib.Path(sys.argv[6]).resolve()
R9_COMMAND = pathlib.Path(sys.argv[7]).resolve()
CANARY = pathlib.Path(sys.argv[8]).resolve()
EXPECTED_GPU_INDEX = int(sys.argv[9])
EXPECTED_GPU_UUID = str(sys.argv[10])
ENV_PLAN = pathlib.Path(sys.argv[11]).resolve()

OLD_FINGERPRINT = "0a7efa72525a661909b0a76c2c3fbd36960bf65bcce8ddde9a53edce69941a57"
ERROR_TEXT = "exactly the requested physical GPU must be visible"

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

def parse_assignments(text: str):
    rows = []
    pattern = re.compile(
        r'(?m)^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)=(.+?)\s*$'
    )
    for match in pattern.finditer(text):
        rows.append({
            "name": match.group(1),
            "raw": match.group(2).strip(),
            "line": text[:match.start()].count("\n") + 1,
        })
    return rows

def gpu_lines(text: str):
    rows = []
    for idx, line in enumerate(text.splitlines(), 1):
        if any(token in line for token in (
            "CUDA_VISIBLE_DEVICES",
            "CUDA_DEVICE_ORDER",
            "NVIDIA_VISIBLE_DEVICES",
            "physical-gpu-id",
            "GPU_UUID",
            "gpu_uuid",
            "nvidia-smi",
        )):
            rows.append({"line": idx, "text": line})
    return rows

def invocation_windows(text: str, wrapper_name: str):
    lines = text.splitlines()
    out = []
    for idx, line in enumerate(lines):
        if wrapper_name not in line:
            continue
        lo = max(0, idx - 20)
        hi = min(len(lines), idx + 35)
        out.append({
            "start_line": lo + 1,
            "end_line": hi,
            "lines": [
                {"line": n + 1, "text": lines[n]}
                for n in range(lo, hi)
            ],
        })
    return out

def search_exact_error():
    hits = []
    for base in (P / "src", P / "scripts", P / "tests"):
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix not in (".py", ".sh", ".txt"):
                continue
            try:
                if path.stat().st_size > 10_000_000:
                    continue
                source = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if ERROR_TEXT not in source:
                continue
            tree = None
            try:
                tree = ast.parse(source)
            except SyntaxError:
                pass
            lines = source.splitlines()
            for idx, line in enumerate(lines, 1):
                if ERROR_TEXT not in line:
                    continue
                owner = None
                if tree is not None:
                    candidates = [
                        node for node in ast.walk(tree)
                        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef))
                        and int(node.lineno) <= idx <= int(node.end_lineno)
                    ]
                    if candidates:
                        candidates.sort(
                            key=lambda n: int(n.end_lineno) - int(n.lineno)
                        )
                        owner = candidates[0].name
                lo = max(1, idx - 18)
                hi = min(len(lines), idx + 18)
                hits.append({
                    "path": str(path.resolve()),
                    "sha256": sha_file(path),
                    "line": idx,
                    "owner": owner,
                    "context": [
                        {"line": n, "text": lines[n - 1]}
                        for n in range(lo, hi + 1)
                    ],
                })
    return hits

def import_gpu_modules():
    source = CANARY.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(source)
    modules = []
    seen = set()
    for node in ast.walk(tree):
        module = None
        if isinstance(node, ast.ImportFrom):
            module = node.module
        elif isinstance(node, ast.Import):
            for alias in node.names:
                rel = pathlib.Path(*alias.name.split("."))
                candidate = P / "src" / (str(rel) + ".py")
                if candidate.is_file():
                    module = alias.name
                    break
        if not module:
            continue
        rel = pathlib.Path(*module.split("."))
        candidates = [
            P / "src" / (str(rel) + ".py"),
            P / "src" / rel / "__init__.py",
        ]
        for candidate in candidates:
            if not candidate.is_file():
                continue
            candidate = candidate.resolve()
            if candidate in seen:
                continue
            seen.add(candidate)
            text = candidate.read_text(encoding="utf-8", errors="ignore")
            related = [
                {"line": idx, "text": line}
                for idx, line in enumerate(text.splitlines(), 1)
                if any(token.lower() in line.lower() for token in (
                    "cuda_visible_devices",
                    "physical_gpu",
                    "visible_gpu",
                    "gpu_uuid",
                    "nvidia-smi",
                ))
            ]
            if related:
                modules.append({
                    "path": str(candidate),
                    "sha256": sha_file(candidate),
                    "related_lines": related,
                })
    return modules

def inventory():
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
    raise RuntimeError("R25 must run with CUDA hidden")

r23 = load(R23_REPORT)
r24 = load(R24_REPORT)
plan = load(COMMAND_PLAN)
guard = load(OLD_GUARD)

if str(r23.get("command_fingerprint")) != OLD_FINGERPRINT:
    raise RuntimeError("R23 fingerprint differs")
if str(plan.get("command_fingerprint")) != OLD_FINGERPRINT:
    raise RuntimeError("R22_R4 plan fingerprint differs")
if str(guard.get("command_fingerprint")) != OLD_FINGERPRINT:
    raise RuntimeError("guard fingerprint differs")
if guard.get("rerun_forbidden") is not True:
    raise RuntimeError("old command rerun prohibition missing")
if r24.get("classification") != (
    "GPU_PROCESS_RETURNED_BEFORE_PERSISTED_SEARCH_ARTIFACTS_FAILURE_IS_PRE_SEARCH_OR_EARLY_RUNTIME"
):
    raise RuntimeError("R24 classification differs")
if r24.get("artifact_summary", {}).get(
    "search_crossed_persistence_boundary"
) is not False:
    raise RuntimeError("R24 persistence boundary differs")

stdout_path = pathlib.Path(r23["process"]["stdout_path"])
stdout_text = stdout_path.read_text(encoding="utf-8", errors="replace")
if ERROR_TEXT not in stdout_text:
    raise RuntimeError("R23 expected visibility error absent")

r9_text = R9_COMMAND.read_text(encoding="utf-8", errors="replace")
r10_log_text = R10_LOG.read_text(encoding="utf-8", errors="replace")
assignments = parse_assignments(r9_text)

historical_env = {}
for row in assignments:
    if row["name"] in (
        "CUDA_VISIBLE_DEVICES",
        "CUDA_DEVICE_ORDER",
        "NVIDIA_VISIBLE_DEVICES",
    ):
        historical_env[row["name"]] = row["raw"].strip().strip("'\"")

joined = r9_text.replace("\\\n", " ")
for name in (
    "CUDA_VISIBLE_DEVICES",
    "CUDA_DEVICE_ORDER",
    "NVIDIA_VISIBLE_DEVICES",
):
    matches = re.findall(
        rf'(?:^|\s){re.escape(name)}=([^\s]+)',
        joined,
        flags=re.MULTILINE,
    )
    if matches:
        historical_env[name] = matches[-1].strip("'\"")

plan_env = plan.get("environment")
if plan_env is None:
    plan_env = plan.get("env")
if plan_env is None:
    plan_env = {}

gpu_inventory = inventory()
gpu3 = [row for row in gpu_inventory if row["index"] == EXPECTED_GPU_INDEX]
if len(gpu3) != 1 or gpu3[0]["uuid"] != EXPECTED_GPU_UUID:
    raise RuntimeError("physical GPU3 UUID differs")

exact_hits = search_exact_error()
gpu_modules = import_gpu_modules()

cuda_visible = historical_env.get("CUDA_VISIBLE_DEVICES")
fix_unambiguous = cuda_visible == str(EXPECTED_GPU_INDEX)

frozen_env = {}
if fix_unambiguous:
    frozen_env["CUDA_VISIBLE_DEVICES"] = str(EXPECTED_GPU_INDEX)
    if historical_env.get("CUDA_DEVICE_ORDER"):
        frozen_env["CUDA_DEVICE_ORDER"] = historical_env["CUDA_DEVICE_ORDER"]
    if historical_env.get("NVIDIA_VISIBLE_DEVICES"):
        frozen_env["NVIDIA_VISIBLE_DEVICES"] = historical_env[
            "NVIDIA_VISIBLE_DEVICES"
        ]

env_core = {
    "contract": "r46-r14-wave4-gpu3-visibility-environment-plan-v1",
    "old_consumed_command_fingerprint": OLD_FINGERPRINT,
    "old_command_rerun_forbidden": True,
    "physical_gpu_index": EXPECTED_GPU_INDEX,
    "expected_gpu_uuid": EXPECTED_GPU_UUID,
    "environment": frozen_env,
    "historical_success_command_path": str(R9_COMMAND),
    "historical_success_command_sha256": sha_file(R9_COMMAND),
    "r23_failure_reason": ERROR_TEXT,
    "r23_search_persistence_side_effects": False,
}
env_plan = {
    **env_core,
    "environment_plan_fingerprint": fp(env_core),
}
ENV_PLAN.write_text(
    json.dumps(env_plan, indent=2, sort_keys=True),
    encoding="utf-8",
)

if fix_unambiguous:
    classification = (
        "R23_FAILED_BEFORE_SEARCH_BECAUSE_FROZEN_COMMAND_OMITTED_"
        "HISTORICAL_CUDA_VISIBILITY_ENV_GPU3_BINDING_RECOVERED"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R26_FREEZE_NEW_COMMAND_FINGERPRINT_"
        "WITH_HISTORICAL_GPU_VISIBILITY_ENV"
    )
else:
    classification = (
        "GPU_VISIBILITY_FAILURE_PROVEN_BUT_HISTORICAL_ENV_BINDING_"
        "NOT_YET_UNAMBIGUOUS"
    )
    next_action = (
        "R46_R14_R4_R3_R3_R6_R26_AUDIT_GPU_BINDING_HELPER_AND_"
        "SUCCESSFUL_R10_LAUNCH_ENV_MORE_DEEPLY"
    )

report = {
    "contract": "r46-r14-r4-r3-r3-r6-r25-gpu-visibility-binding-audit-v1",
    "audit_mode": "READ_ONLY_GPU_VISIBILITY_BINDING_FORENSIC_NO_CUDA_RUNTIME",
    "classification": classification,
    "next_action": next_action,
    "checks": {
        "old_command_fingerprint_consumed": True,
        "old_command_rerun_forbidden": True,
        "r24_proves_no_persisted_search_side_effects": True,
        "exact_failure_text_found_in_r23_stdout": True,
        "exact_failure_source_site_found": bool(exact_hits),
        "historical_success_command_present": R9_COMMAND.is_file(),
        "physical_gpu3_uuid_exact": True,
        "r23_command_plan_has_no_frozen_environment": not bool(plan_env),
        "historical_cuda_visible_devices_gpu3": (
            cuda_visible == str(EXPECTED_GPU_INDEX)
        ),
        "gpu_visibility_fix_unambiguous": fix_unambiguous,
        "environment_plan_frozen": ENV_PLAN.is_file(),
        "gpu_hidden_for_r25": os.environ.get("CUDA_VISIBLE_DEVICES", "") == "",
        "cuda_runtime_not_initialized_by_r25": True,
        "search_not_executed_by_r25": True,
    },
    "historical_gpu_environment": historical_env,
    "r23_frozen_environment": plan_env,
    "failure_source_hits": exact_hits,
    "imported_gpu_modules": gpu_modules,
    "r10_command_gpu_lines": gpu_lines(r9_text),
    "r10_command_invocation_windows": invocation_windows(
        r9_text, CANARY.name
    ),
    "r10_log_gpu_lines": gpu_lines(r10_log_text),
    "gpu_inventory": gpu_inventory,
    "environment_plan": {
        "path": str(ENV_PLAN),
        "sha256": sha_file(ENV_PLAN),
        "fingerprint": env_plan["environment_plan_fingerprint"],
        "environment": frozen_env,
    },
    "source_modified": False,
    "formal_runner_modified": False,
    "production_cache_modified": False,
    "gpu_used": False,
    "search_executed": False,
    "guard_consumed_by_r25": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(report, indent=2, sort_keys=True))
PY_AUDIT

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json
import sys

d = json.load(open(sys.argv[1]))
print("CLASSIFICATION=" + d["classification"])
print("NEXT_ACTION=" + d["next_action"])

for key, value in sorted(d["checks"].items()):
    print("CHECK %s=%s" % (key, str(bool(value)).lower()))

print(
    "HISTORICAL_GPU_ENV="
    + json.dumps(d["historical_gpu_environment"], sort_keys=True)
)
print(
    "R23_FROZEN_ENV="
    + json.dumps(d["r23_frozen_environment"], sort_keys=True)
)

ep = d["environment_plan"]
print("ENVIRONMENT_PLAN=" + ep["path"])
print("ENVIRONMENT_PLAN_SHA256=" + ep["sha256"])
print("ENVIRONMENT_PLAN_FINGERPRINT=" + ep["fingerprint"])
print(
    "FROZEN_GPU_ENV="
    + json.dumps(ep["environment"], sort_keys=True)
)

for row in d["failure_source_hits"]:
    print(
        "FAILURE_SOURCE "
        f"path={row['path']} sha={row['sha256']} "
        f"line={row['line']} owner={row['owner']}"
    )
    for ctx in row["context"]:
        print(
            "FAILURE_SOURCE_LINE "
            f"path={row['path']} line={ctx['line']} text={ctx['text']}"
        )

for row in d["r10_command_gpu_lines"]:
    print(
        "R10_COMMAND_GPU_LINE "
        f"line={row['line']} text={row['text']}"
    )

for window in d["r10_command_invocation_windows"]:
    print(
        "R10_INVOCATION_WINDOW "
        f"start={window['start_line']} end={window['end_line']}"
    )
    for row in window["lines"]:
        print(
            "R10_INVOCATION_LINE "
            f"line={row['line']} text={row['text']}"
        )

for row in d["r10_log_gpu_lines"]:
    print(
        "R10_LOG_GPU_LINE "
        f"line={row['line']} text={row['text']}"
    )

for module in d["imported_gpu_modules"]:
    print(
        "GPU_MODULE "
        f"path={module['path']} sha={module['sha256']}"
    )
    for row in module["related_lines"][:160]:
        print(
            "GPU_MODULE_SOURCE_LINE "
            f"path={module['path']} line={row['line']} text={row['text']}"
        )

print("GPU_INVENTORY=" + json.dumps(d["gpu_inventory"], sort_keys=True))
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R25_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_GPU_VISIBILITY_BINDING_FORENSIC_NO_CUDA_RUNTIME"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "GUARD_CONSUMED_BY_R25=false"
  echo "OLD_R23_RERUN_FORBIDDEN=true"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |HISTORICAL_GPU_ENV|R23_FROZEN_ENV|ENVIRONMENT_PLAN|ENVIRONMENT_PLAN_SHA256|ENVIRONMENT_PLAN_FINGERPRINT|FROZEN_GPU_ENV|FAILURE_SOURCE |FAILURE_SOURCE_LINE |R10_COMMAND_GPU_LINE |R10_INVOCATION_WINDOW |R10_INVOCATION_LINE |R10_LOG_GPU_LINE |GPU_MODULE |GPU_MODULE_SOURCE_LINE |GPU_INVENTORY)' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
