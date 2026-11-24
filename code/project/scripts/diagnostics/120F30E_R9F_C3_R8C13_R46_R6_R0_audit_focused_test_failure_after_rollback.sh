#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAMP="$(date +%Y%m%d_%H%M%S)"
STAGE="120F30E_R9F_C3_R8C13_R46_R6_R0"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_focused_test_failure_audit_${STAMP}"
mkdir -p "$OUT"

LATEST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R6_resident_boltz_nonexecuting_*/tests.log' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr \
  | head -1 \
  | cut -d' ' -f2-
)"

if [ -z "${LATEST:-}" ] || [ ! -s "$LATEST" ]; then
    echo "ERROR=R46_R6_TEST_LOG_NOT_FOUND"
    exit 2
fi

"$PYTHON" - "$PROJECT" "$LATEST" >"$OUT/failure_analysis.txt" 2>&1 <<'PY'
from __future__ import annotations

import hashlib
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
LOG = pathlib.Path(sys.argv[2]).resolve()

text = LOG.read_text(encoding="utf-8", errors="ignore")
lines = text.splitlines()

failed = []
errors = []
for line in lines:
    s = line.strip()
    if s.startswith("FAILED "):
        failed.append(s)
    elif s.startswith("ERROR "):
        errors.append(s)

# Pytest short test summary may contain entries with leading "=" noise;
# collect them as well without duplicating exact lines.
summary_entries = []
for line in lines:
    s = line.strip()
    if re.match(r"^(FAILED|ERROR)\s+[^ ]+::", s):
        if s not in summary_entries:
            summary_entries.append(s)

# Extract broad exception / assertion signatures.
exception_signatures = []
patterns = (
    r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception): .+$",
    r"^E\s+.+$",
    r"^AssertionError.*$",
)
for line in lines:
    s = line.strip()
    if any(re.search(p, s) for p in patterns):
        if s not in exception_signatures:
            exception_signatures.append(s)

# Failure sections.
section_starts = []
for i, line in enumerate(lines):
    if re.match(r"^_{3,}\s+.*\s+_{3,}$", line):
        section_starts.append(i)
    elif line.startswith("____________________________"):
        section_starts.append(i)

failure_sections = []
for start in section_starts:
    chunk = lines[start:min(len(lines), start + 120)]
    joined = "\n".join(chunk)
    if (
        "FAILED" in joined
        or "ERROR" in joined
        or "Traceback" in joined
        or "AssertionError" in joined
        or re.search(r"\b[A-Za-z_]+Error:", joined)
    ):
        failure_sections.append(joined)

# Keep unique sections.
dedup = []
seen = set()
for section in failure_sections:
    key = section[:500]
    if key in seen:
        continue
    seen.add(key)
    dedup.append(section)

print(f"SOURCE_TEST_LOG={LOG}")
print(f"TEST_LOG_SIZE={LOG.stat().st_size}")
print(f"FAILED_LINE_COUNT={len(failed)}")
print(f"ERROR_LINE_COUNT={len(errors)}")
print(f"SUMMARY_FAILURE_ENTRY_COUNT={len(summary_entries)}")
print(f"EXCEPTION_SIGNATURE_COUNT={len(exception_signatures)}")

for row in summary_entries:
    print(f"PYTEST_FAILURE={row}")

for row in exception_signatures[:80]:
    print(f"EXCEPTION_SIGNATURE={row[:2000]}")

print("===== FAILURE_SECTIONS =====")
for i, section in enumerate(dedup[:12], 1):
    print(f"FAILURE_SECTION_BEGIN={i}")
    print(section)
    print(f"FAILURE_SECTION_END={i}")

print("===== TAIL_160 =====")
for line in lines[-160:]:
    print(line)

# Rollback verification.
entry = P / "scripts/run/run_controlled_terminal_only_evaluation.py"
expected_entry_sha = (
    "850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"
)
actual_entry_sha = (
    hashlib.sha256(entry.read_bytes()).hexdigest()
    if entry.is_file()
    else ""
)

new_files = [
    P / "scripts/workers/boltz_resident_jsonl_worker.py",
    P / "src/foldbindrl/runtime/boltz_resident_worker_client.py",
    P / "src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py",
    P / "tests/unit/workers/test_boltz_resident_jsonl_worker.py",
    P / "tests/unit/runtime/test_boltz_resident_worker_client.py",
    P / "tests/unit/runtime/test_terminal_boltz_resident_artifact_adapter.py",
    P / "tests/unit/run/test_run_scoped_resident_boltz_entrypoint_binding.py",
]

remaining = [str(x.relative_to(P)) for x in new_files if x.exists()]

print(f"ENTRYPOINT_SHA256={actual_entry_sha}")
print(
    "ENTRYPOINT_ROLLBACK_SHA_READY="
    f"{str(actual_entry_sha == expected_entry_sha).lower()}"
)
print(f"R46_R6_NEW_FILE_REMAINDER_COUNT={len(remaining)}")
for item in remaining:
    print(f"R46_R6_NEW_FILE_REMAINDER={item}")

rollback_ready = (
    actual_entry_sha == expected_entry_sha
    and len(remaining) == 0
)
print(f"R46_R6_ROLLBACK_STATE_CLEAN={str(rollback_ready).lower()}")

# Classify likely failure domain from failed test paths.
domains = set()
for row in summary_entries:
    low = row.lower()
    if "test_boltz_resident_jsonl_worker" in low:
        domains.add("WORKER")
    if "test_boltz_resident_worker_client" in low:
        domains.add("CLIENT")
    if "test_terminal_boltz_resident_artifact_adapter" in low:
        domains.add("ARTIFACT_ADAPTER")
    if "test_run_scoped_resident_boltz_entrypoint_binding" in low:
        domains.add("RUN_OWNER_BINDING")
    if "test_controlled_terminal_only_evaluation" in low:
        domains.add("EXISTING_ENTRYPOINT_REGRESSION")

print("FAILURE_DOMAINS=" + ",".join(sorted(domains)))
print(
    "R46_R6_R1_PATCH_SCOPE_CAN_BE_FOCUSED="
    f"{str(bool(domains) and rollback_ready).lower()}"
)
PY

RC=$?

{
    echo "CLASSIFICATION=R46_R6_R0_FOCUSED_TEST_FAILURE_EXTRACTED_AFTER_CLEAN_ROLLBACK"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    grep -E \
'^(SOURCE_TEST_LOG|FAILED_LINE_COUNT|ERROR_LINE_COUNT|SUMMARY_FAILURE_ENTRY_COUNT|EXCEPTION_SIGNATURE_COUNT|PYTEST_FAILURE|ENTRYPOINT_SHA256|ENTRYPOINT_ROLLBACK_SHA_READY|R46_R6_NEW_FILE_REMAINDER_COUNT|R46_R6_ROLLBACK_STATE_CLEAN|FAILURE_DOMAINS|R46_R6_R1_PATCH_SCOPE_CAN_BE_FOCUSED)=' \
      "$OUT/failure_analysis.txt" || true

    echo "AUDIT_RC=$RC"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R6_R0_STATUS=$([ "$RC" -eq 0 ] && echo PASS || echo REVIEW)"
    echo "REPORT=$OUT/failure_analysis.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
