#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAMP="$(date +%Y%m%d_%H%M%S)"
STAGE="120F30E_R9F_C3_R8C13_R46_R6_R0A"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_run_owner_binding_failure_detail_${STAMP}"
mkdir -p "$OUT"

RUN_DIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R6_resident_boltz_nonexecuting_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr \
  | head -1 \
  | cut -d' ' -f2-
)"

if [ -z "${RUN_DIR:-}" ] || [ ! -d "$RUN_DIR" ]; then
    echo "ERROR=R46_R6_RUN_DIR_NOT_FOUND"
    exit 2
fi

TEST_LOG="$RUN_DIR/tests.log"
STAGED_ENTRY="$RUN_DIR/staged/scripts/run/run_controlled_terminal_only_evaluation.py"
STAGED_TEST="$RUN_DIR/staged/tests/unit/run/test_run_scoped_resident_boltz_entrypoint_binding.py"

for f in "$TEST_LOG" "$STAGED_ENTRY" "$STAGED_TEST"; do
    [ -s "$f" ] || {
        echo "ERROR=MISSING_REQUIRED_R46_R6_ARTIFACT:$f"
        exit 3
    }
done

"$PYTHON" - "$PROJECT" "$TEST_LOG" "$STAGED_ENTRY" "$STAGED_TEST" \
  >"$OUT/run_owner_failure_detail.txt" 2>&1 <<'PY'
from __future__ import annotations

import ast
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
LOG = pathlib.Path(sys.argv[2]).resolve()
ENTRY = pathlib.Path(sys.argv[3]).resolve()
TEST = pathlib.Path(sys.argv[4]).resolve()

log_text = LOG.read_text(encoding="utf-8", errors="ignore")
lines = log_text.splitlines()

target = (
    "test_run_scoped_resident_boltz_entrypoint_binding.py"
    "::test_entrypoint_owns_one_client_for_entire_context"
)

print(f"SOURCE_TEST_LOG={LOG}")
print(f"STAGED_ENTRYPOINT={ENTRY}")
print(f"STAGED_TEST={TEST}")

# Print the exact pytest failure section around the failing test.
hits = [i for i, line in enumerate(lines) if "test_entrypoint_owns_one_client_for_entire_context" in line]
print(f"FAILURE_NAME_OCCURRENCE_COUNT={len(hits)}")

ranges = []
for i in hits:
    lo = max(0, i - 45)
    hi = min(len(lines), i + 100)
    ranges.append((lo, hi))

# Merge overlapping ranges.
merged = []
for lo, hi in sorted(ranges):
    if not merged or lo > merged[-1][1]:
        merged.append([lo, hi])
    else:
        merged[-1][1] = max(merged[-1][1], hi)

print("===== EXACT_FAILURE_CONTEXT =====")
for idx, (lo, hi) in enumerate(merged, 1):
    print(f"FAILURE_CONTEXT_BEGIN={idx}")
    for n in range(lo, hi):
        print(f"{n+1}: {lines[n]}")
    print(f"FAILURE_CONTEXT_END={idx}")

# Extract exception signatures specifically near the target failure.
near = "\n".join(
    lines[max(0, hits[0]-60):min(len(lines), hits[0]+140)]
) if hits else log_text
exception_lines = []
for line in near.splitlines():
    s = line.strip()
    if (
        s.startswith("E   ")
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):", s)
        or s.startswith("AssertionError")
    ):
        exception_lines.append(s)

print(f"TARGET_EXCEPTION_LINE_COUNT={len(exception_lines)}")
for row in exception_lines:
    print(f"TARGET_EXCEPTION={row}")

def source_segment(path: pathlib.Path, names: set[str]):
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    out = []
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            if node.name not in names:
                continue
            seg = ast.get_source_segment(text, node) or ""
            out.append((node.name, getattr(node, "lineno", 0), seg))
    return out

entry_names = {
    "build_run_scoped_resident_boltz_worker_config",
    "build_run_scoped_resident_boltz_client",
    "owned_run_scoped_resident_boltz_client",
    "build_terminal_boltz_resident_artifact_adapter",
}
test_names = {
    "_FakeClient",
    "test_entrypoint_owns_one_client_for_entire_context",
}

print("===== STAGED_ENTRYPOINT_BINDING_SOURCE =====")
for name, lineno, seg in source_segment(ENTRY, entry_names):
    print(f"SOURCE_BEGIN={name}:{lineno}")
    print(seg)
    print(f"SOURCE_END={name}")

print("===== STAGED_TEST_SOURCE =====")
for name, lineno, seg in source_segment(TEST, test_names):
    print(f"SOURCE_BEGIN={name}:{lineno}")
    print(seg)
    print(f"SOURCE_END={name}")

# Static contract sanity.
entry_text = ENTRY.read_text(encoding="utf-8")
entry_tree = ast.parse(entry_text)
functions = {
    n.name: n
    for n in entry_tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
}
required = entry_names
surface_ready = required <= set(functions)

test_text = TEST.read_text(encoding="utf-8")
test_tree = ast.parse(test_text)
test_funcs = {
    n.name: n
    for n in test_tree.body
    if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
}
test_ready = "test_entrypoint_owns_one_client_for_entire_context" in test_funcs

print(f"RUN_OWNER_BINDING_SURFACE_STATIC_READY={str(surface_ready).lower()}")
print(f"FAILING_TEST_SOURCE_STATIC_READY={str(test_ready).lower()}")

# Recognize common focused failure patterns without modifying anything.
failure_class = "UNRESOLVED"
joined = "\n".join(exception_lines).lower()
if "typeerror" in joined and ("context" in joined or "generator" in joined):
    failure_class = "CONTEXTMANAGER_PROTOCOL_MISMATCH"
elif "attributeerror" in joined and ("start" in joined or "close" in joined):
    failure_class = "FAKE_CLIENT_LIFECYCLE_SURFACE_MISMATCH"
elif "assertionerror" in joined:
    failure_class = "TEST_ASSERTION_MISMATCH"
elif "modulenotfounderror" in joined or "importerror" in joined:
    failure_class = "STAGED_ENTRYPOINT_IMPORT_DEPENDENCY_FAILURE"

print(f"RUN_OWNER_BINDING_FAILURE_CLASS={failure_class}")
print("SOURCE_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
PY

RC=$?

{
    echo "CLASSIFICATION=R46_R6_R0A_RUN_OWNER_BINDING_SINGLE_FAILURE_DETAIL_EXTRACTED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    grep -E \
'^(SOURCE_TEST_LOG|STAGED_ENTRYPOINT|STAGED_TEST|FAILURE_NAME_OCCURRENCE_COUNT|TARGET_EXCEPTION_LINE_COUNT|TARGET_EXCEPTION|RUN_OWNER_BINDING_SURFACE_STATIC_READY|FAILING_TEST_SOURCE_STATIC_READY|RUN_OWNER_BINDING_FAILURE_CLASS)=' \
      "$OUT/run_owner_failure_detail.txt" || true

    echo "AUDIT_RC=$RC"
    echo "R46_R6_R1_PATCH_SCOPE=RUN_OWNER_BINDING_ONLY"
    echo "NEXT=R46_R6_R1_PATCH_SINGLE_RUN_OWNER_BINDING_FAILURE_AND_RETRY_NONEXECUTING_INSTALL"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R6_R0A_STATUS=$([ "$RC" -eq 0 ] && echo PASS || echo REVIEW)"
    echo "REPORT=$OUT/run_owner_failure_detail.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
