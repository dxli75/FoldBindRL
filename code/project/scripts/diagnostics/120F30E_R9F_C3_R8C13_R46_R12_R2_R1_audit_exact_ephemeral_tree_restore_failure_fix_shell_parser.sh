#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_ephemeral_restore_failure_${STAMP}"
REPORT="$OUT/r46_r12_r2_restore_failure_audit.json"
DETAILS="$OUT/r46_r12_r2_restore_failure_audit.txt"
mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R12_R1="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
      -name '120F30E_R9F_C3_R8C13_R46_R12_R1_single_native_backup_ephemeral_tree_smoke_*' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R12_R1:-}" ] && [ -d "$LATEST_R12_R1" ] \
    || fail 2 "R46_R12_R1_RUN_DIR_NOT_FOUND"

STDERR="$LATEST_R12_R1/python.stderr.log"
RESULT="$LATEST_R12_R1/r46_r12_result.json"
RESTORE_SRC="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
R12_SRC="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R12_R1_execute_single_native_backup_with_dual_verified_context_restore_probe.sh"

[ -s "$RESTORE_SRC" ] || fail 2 "RESTORE_SOURCE_NOT_FOUND"
[ -s "$R12_SRC" ] || fail 2 "R12_R1_SOURCE_NOT_FOUND"

"$PYTHON" - \
  "$PROJECT" "$LATEST_R12_R1" "$STDERR" "$RESULT" "$RESTORE_SRC" "$R12_SRC" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
RUN = pathlib.Path(sys.argv[2]).resolve()
STDERR = pathlib.Path(sys.argv[3]).resolve()
RESULT = pathlib.Path(sys.argv[4]).resolve()
RESTORE_SRC = pathlib.Path(sys.argv[5]).resolve()
R12_SRC = pathlib.Path(sys.argv[6]).resolve()

def sha(path: pathlib.Path) -> str | None:
    return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None

def read_text(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore") if path.is_file() else ""

stderr = read_text(STDERR)
result_text = read_text(RESULT)
result_json = None
if result_text.strip():
    try:
        parsed = json.loads(result_text)
        if isinstance(parsed, dict):
            result_json = parsed
    except Exception:
        pass

trace_lines = []
for line in stderr.splitlines():
    s = line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith('File "')
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):", s)
    ):
        trace_lines.append(s)

# Parse the JSON payload embedded in R12_R1's unique-mode RuntimeError, if present.
restore_probe_results = None
m = re.search(
    r"restore_tree verified_context mode not uniquely resolved:\s*(\[[\s\S]*\])\s*$",
    stderr,
)
if m:
    try:
        x = json.loads(m.group(1))
        if isinstance(x, list):
            restore_probe_results = x
    except Exception:
        pass

restore_source = read_text(RESTORE_SRC)
restore_tree = ast.parse(restore_source)

restore_function_source = None
restore_function_signature = None
restore_raise_statements = []
restore_accesses = []
restore_calls = []

for node in restore_tree.body:
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == "restore_tree":
        restore_function_source = ast.get_source_segment(restore_source, node) or ast.unparse(node)
        try:
            restore_function_signature = ast.unparse(node.args)
        except Exception:
            restore_function_signature = None

        for sub in ast.walk(node):
            if isinstance(sub, ast.Raise):
                try:
                    restore_raise_statements.append({
                        "line": sub.lineno,
                        "source": ast.unparse(sub),
                    })
                except Exception:
                    pass

            if isinstance(sub, ast.Subscript):
                try:
                    src = ast.unparse(sub)
                except Exception:
                    src = ""
                if any(
                    src.startswith(name)
                    for name in (
                        "verified_context[",
                        "task[",
                        "root_record[",
                        "document[",
                    )
                ):
                    restore_accesses.append({
                        "line": getattr(sub, "lineno", None),
                        "source": src,
                    })

            if isinstance(sub, ast.Call):
                try:
                    src = ast.unparse(sub)
                except Exception:
                    src = ""
                if any(
                    token in src
                    for token in (
                        "packing_provider",
                        "static_geometry",
                        "PackingPUCTTree(",
                        "SearchNode(",
                    )
                ):
                    restore_calls.append({
                        "line": getattr(sub, "lineno", None),
                        "source": src[:2500],
                    })
        break

if restore_function_source is None:
    raise RuntimeError("restore_tree definition not found")

# Extract the exact R12 dual-probe shell source.
# R12_SRC is a Bash script, not Python; do NOT pass it to ast.parse().
# Inspect the shell text directly and record the heredoc Python line containing
# the unique-mode RuntimeError plus the surrounding shell control flow.
r12_source = read_text(R12_SRC)
r12_raise_statements = []
for line_no, line in enumerate(r12_source.splitlines(), 1):
    if "restore_tree verified_context mode not uniquely resolved" in line:
        r12_raise_statements.append({
            "line": line_no,
            "source": line.strip(),
        })

r12_shell_flow = {
    "set_euo_pipefail": "set -euo pipefail" in r12_source,
    "set_plus_e_before_python": bool(
        re.search(
            r"set \+e\s*\nPYTHONPATH=.*?\n\"\$PYTHON\" -",
            r12_source,
            flags=re.S,
        )
    ),
    "set_e_restored_after_python": bool(
        re.search(
            r"\nPY\n\nRC=\$\?\nset -e\n",
            r12_source,
            flags=re.S,
        )
    ),
    "dual_probe_modes_present": (
        '"CONTEXT_RECORD", verified_record' in r12_source
        and '"CONTEXT_COLLECTION", verified_collection' in r12_source
    ),
}

# Failure classification.
low = stderr.lower()
if "restore_tree verified_context mode not uniquely resolved" in low:
    if isinstance(restore_probe_results, list):
        pass_count = sum(1 for r in restore_probe_results if r.get("status") == "PASS")
        incomplete_count = sum(1 for r in restore_probe_results if r.get("status") == "PATH_INCOMPLETE")
        fail_count = sum(1 for r in restore_probe_results if r.get("status") == "FAIL")
        if pass_count == 0 and fail_count + incomplete_count == len(restore_probe_results):
            failure_class = "BOTH_VERIFIED_CONTEXT_RESTORE_PROBES_UNUSABLE"
        elif pass_count > 1:
            failure_class = "BOTH_VERIFIED_CONTEXT_RESTORE_PROBES_VALID_AMBIGUOUS"
        else:
            failure_class = "VERIFIED_CONTEXT_RESTORE_PROBE_UNIQUENESS_FAILURE"
    else:
        failure_class = "VERIFIED_CONTEXT_RESTORE_PROBE_UNIQUENESS_FAILURE_UNPARSED"
elif "packing_provider" in low:
    failure_class = "RESTORE_REQUIRES_PACKING_PROVIDER"
elif "static_geometry" in low:
    failure_class = "RESTORE_REQUIRES_STATIC_GEOMETRY"
elif "search workplan" in low or "workplan" in low:
    failure_class = "RESTORE_WORKPLAN_PROVENANCE_FAILURE"
elif "checkpoint" in low:
    failure_class = "RESTORE_CHECKPOINT_PROVENANCE_FAILURE"
elif "restored tree path nodes missing" in low:
    failure_class = "RESTORED_TREE_PATH_NODE_MAPPING_FAILURE"
elif "node statistic missing" in low:
    failure_class = "RESTORED_TREE_STATISTIC_SURFACE_FAILURE"
elif "commit_terminal_evaluations" in low or "native" in low and "backup" in low:
    failure_class = "NATIVE_COMMIT_AFTER_RESTORE_FAILURE"
elif stderr.strip():
    failure_class = "R12_R1_RUNTIME_FAILURE_REQUIRES_TRACE_REVIEW"
else:
    failure_class = "R12_R1_NO_STDERR_REQUIRES_FLOW_REVIEW"

# Determine whether the R12_R1 failure occurred before any native commit line.
commit_line = None
for i, line in enumerate(r12_source.splitlines(), 1):
    if "commands, receipt = commit_terminal_evaluations(" in line:
        commit_line = i
        break

trace_line_num = None
for line in trace_lines:
    m2 = re.search(r'File "<stdin>", line (\d+)', line)
    if m2:
        trace_line_num = int(m2.group(1))
        break

native_commit_definitely_not_reached = (
    "restore_tree verified_context mode not uniquely resolved" in stderr
)

result = {
    "contract": "r46-r12-r2-ephemeral-restore-failure-audit-v1",
    "audit_mode": "READ_ONLY",
    "source_run_dir": str(RUN),
    "r12_source": str(R12_SRC),
    "r12_source_sha256": sha(R12_SRC),
    "restore_source": str(RESTORE_SRC),
    "restore_source_sha256": sha(RESTORE_SRC),
    "stderr_size": len(stderr.encode()),
    "result_size": len(result_text.encode()),
    "result_json_ready": isinstance(result_json, dict),
    "trace_lines": trace_lines,
    "stderr_tail": "\n".join(stderr.splitlines()[-180:]),
    "failure_class": failure_class,
    "restore_probe_results": restore_probe_results,
    "restore_function_signature": restore_function_signature,
    "restore_raise_statements": restore_raise_statements,
    "restore_mapping_accesses": restore_accesses,
    "restore_relevant_calls": restore_calls,
    "restore_function_source": restore_function_source,
    "r12_unique_mode_raise_statements": r12_raise_statements,
    "r12_shell_flow": r12_shell_flow,
    "native_commit_definitely_not_reached": native_commit_definitely_not_reached,
    "production_snapshot_modified": False,
    "production_ledger_modified": False,
    "persistent_native_backup_executed": False,
    "same_tree_continuation_started": False,
    "source_modified": False,
    "cache_modified": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys

d = json.load(open(sys.argv[1]))

print("FAILURE_CLASS=" + str(d["failure_class"]))
print("STDERR_SIZE=" + str(d["stderr_size"]))
print("RESULT_SIZE=" + str(d["result_size"]))
print(
    "NATIVE_COMMIT_DEFINITELY_NOT_REACHED="
    + str(bool(d["native_commit_definitely_not_reached"])).lower()
)
print("RESTORE_FUNCTION_SIGNATURE=" + str(d["restore_function_signature"]))
print("R12_SHELL_SOURCE_PARSED_AS_BASH_TEXT=true")
for key, value in sorted(d.get("r12_shell_flow", {}).items()):
    print(f"R12_SHELL_FLOW {key}={str(bool(value)).lower()}")

for row in d.get("restore_probe_results") or []:
    print(
        "RESTORE_PROBE "
        f"mode={row.get('mode')} "
        f"status={row.get('status')} "
        f"node_count={row.get('node_count')} "
        f"missing_path_nodes={','.join(row.get('missing_path_node_ids') or [])} "
        f"error={row.get('error')}"
    )

for row in d["trace_lines"]:
    print("R12_TRACE=" + row)

for row in d["restore_raise_statements"]:
    print(
        "RESTORE_RAISE "
        f"line={row.get('line')} "
        f"source={str(row.get('source')).replace(chr(10),' ')}"
    )

for row in d["restore_mapping_accesses"]:
    print(
        "RESTORE_ACCESS "
        f"line={row.get('line')} "
        f"source={row.get('source')}"
    )

for row in d["restore_relevant_calls"]:
    print(
        "RESTORE_CALL "
        f"line={row.get('line')} "
        f"source={str(row.get('source')).replace(chr(10),' ')}"
    )

print("R12_STDERR_TAIL_BEGIN")
print(d["stderr_tail"])
print("R12_STDERR_TAIL_END")
PY

FAILURE="$(
  grep '^FAILURE_CLASS=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
NO_COMMIT="$(
  grep '^NATIVE_COMMIT_DEFINITELY_NOT_REACHED=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R12_R2_R1_EPHEMERAL_TREE_RESTORE_FAILURE_EXACTLY_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "PRODUCTION_TREE_SNAPSHOT_MODIFIED=false"
  echo "PRODUCTION_LEDGER_MODIFIED=false"
  echo "PERSISTENT_NATIVE_BACKUP_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "FAILURE_CLASS=$FAILURE"
  echo "NATIVE_COMMIT_DEFINITELY_NOT_REACHED=$NO_COMMIT"
  echo "R46_R12_R2_SHELL_AST_PARSE_BUG_FIXED=true"
  echo "R12_SHELL_SOURCE_PARSED_AS_BASH_TEXT=true"

  grep -E \
'^(RESTORE_FUNCTION_SIGNATURE|RESTORE_PROBE|R12_TRACE|RESTORE_RAISE|RESTORE_ACCESS|RESTORE_CALL|R12_SHELL_SOURCE_PARSED_AS_BASH_TEXT|R12_SHELL_FLOW)' \
    "$DETAILS" || true

  echo "NEXT=R46_R12_R3_PATCH_ONLY_THE_CONFIRMED_RESTORE_TREE_RUNTIME_INPUT_CONTRACT_AND_RETRY_EPHEMERAL_NATIVE_BACKUP"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R2_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
