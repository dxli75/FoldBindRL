#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

if [ ! -d "$PROJECT" ]; then
  echo "ERROR=PROJECT_NOT_FOUND"
  exit 2
fi
if [ ! -x "$PYTHON" ]; then
  echo "ERROR=PYTHON_NOT_EXECUTABLE"
  exit 2
fi

STAMP="$(date +%Y%m%d_%H%M%S)"
STAGE="120F30E_R9F_C3_R8C13_R46_R5B3"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_old_project_boundary_${STAMP}"
mkdir -p "$OUT"

"$PYTHON" - "$PROJECT" >"$OUT/exact_reference_classification.txt" 2>&1 <<'PY'
from __future__ import annotations

import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
EXPECTED_NEXT = pathlib.Path("/public/ldx/x_proj/FoldBindRL_next").resolve()

# IMPORTANT:
# FoldBindRL_next begins with the characters "FoldBindRL".
# Therefore a plain substring search for "/public/ldx/x_proj/FoldBindRL"
# is invalid and produces false positives.
OLD_EXACT = re.compile(
    r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])"
)
NEXT_EXACT = re.compile(
    r"/public/ldx/x_proj/FoldBindRL_next(?![A-Za-z0-9_])"
)
BROAD_OLD_PREFIX = "/public/ldx/x_proj/FoldBindRL"

roots = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]

text_suffixes = {
    ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".ini", ".cfg", ".txt", ".md"
}

broad_hits = []
exact_old_hits = []
next_hits = []
prefix_false_positive_hits = []

for root in roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in text_suffixes:
            continue
        try:
            if path.stat().st_size > 5_000_000:
                continue
            lines = path.read_text(
                encoding="utf-8",
                errors="ignore",
            ).splitlines()
        except OSError:
            continue

        rel = str(path.relative_to(P))
        for lineno, line in enumerate(lines, 1):
            broad = BROAD_OLD_PREFIX in line
            exact_old = bool(OLD_EXACT.search(line))
            exact_next = bool(NEXT_EXACT.search(line))

            if broad:
                broad_hits.append((rel, lineno, line.strip()))
            if exact_old:
                exact_old_hits.append((rel, lineno, line.strip()))
            if exact_next:
                next_hits.append((rel, lineno, line.strip()))
            if broad and exact_next and not exact_old:
                prefix_false_positive_hits.append(
                    (rel, lineno, line.strip())
                )

def is_comment_like(line: str) -> bool:
    s = line.lstrip()
    return (
        s.startswith("#")
        or s.startswith("//")
        or s.startswith("*")
        or s.startswith("<!--")
    )

def is_test_or_diag_path(rel: str) -> bool:
    low = rel.lower()
    return any(
        token in low
        for token in (
            "/tests/", "test_", "_test.",
            "diagnostic", "audit", "example",
        )
    )

exact_old_runtime = []
exact_old_comment = []
exact_old_test_diag = []

for item in exact_old_hits:
    rel, lineno, line = item
    if is_test_or_diag_path(rel):
        exact_old_test_diag.append(item)
    elif is_comment_like(line):
        exact_old_comment.append(item)
    else:
        exact_old_runtime.append(item)

print(f"PROJECT={P}")
print(f"PROJECT_ROOT_EXACT={str(P == EXPECTED_NEXT).lower()}")
print(f"BROAD_PREFIX_REFERENCE_COUNT={len(broad_hits)}")
print(f"NEXT_PROJECT_REFERENCE_COUNT={len(next_hits)}")
print(
    "PREFIX_FALSE_POSITIVE_REFERENCE_COUNT="
    f"{len(prefix_false_positive_hits)}"
)
print(f"EXACT_OLD_PROJECT_REFERENCE_COUNT={len(exact_old_hits)}")
print(
    "EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT="
    f"{len(exact_old_runtime)}"
)
print(
    "EXACT_OLD_PROJECT_COMMENT_REFERENCE_COUNT="
    f"{len(exact_old_comment)}"
)
print(
    "EXACT_OLD_PROJECT_TEST_DIAGNOSTIC_REFERENCE_COUNT="
    f"{len(exact_old_test_diag)}"
)

for rel, lineno, line in exact_old_runtime:
    print(
        f"EXACT_OLD_RUNTIME_REF "
        f"{rel}:{lineno} {line[:1200]}"
    )

for rel, lineno, line in exact_old_comment:
    print(
        f"EXACT_OLD_COMMENT_REF "
        f"{rel}:{lineno} {line[:1200]}"
    )

for rel, lineno, line in exact_old_test_diag:
    print(
        f"EXACT_OLD_TEST_DIAG_REF "
        f"{rel}:{lineno} {line[:1200]}"
    )

# Ready means no exact old-project path appears in production/runtime surfaces.
# Comments/tests/diagnostics are reported separately and do not by themselves
# prove runtime dependence.
runtime_ready = (
    P == EXPECTED_NEXT
    and len(exact_old_runtime) == 0
)

print(
    "FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY="
    f"{str(runtime_ready).lower()}"
)

print("OLD_FOLDBINDRL_PROJECT_DATA_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_CACHE_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_RESULT_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_SYMLINK_REUSE_ALLOWED=false")
print("EXTERNAL_CONDA_RUNTIME_ENV_REUSE_ALLOWED=true")
print("GENERATED_RESULTS_MUST_BE_UNDER_FOLDBINDRL_NEXT=true")
PY

AUDIT_RC=$?

RUNTIME_COUNT="$(
  grep -E '^EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT=' \
    "$OUT/exact_reference_classification.txt" \
    | tail -1 | cut -d= -f2 || true
)"

EXACT_COUNT="$(
  grep -E '^EXACT_OLD_PROJECT_REFERENCE_COUNT=' \
    "$OUT/exact_reference_classification.txt" \
    | tail -1 | cut -d= -f2 || true
)"

FALSE_POSITIVE_COUNT="$(
  grep -E '^PREFIX_FALSE_POSITIVE_REFERENCE_COUNT=' \
    "$OUT/exact_reference_classification.txt" \
    | tail -1 | cut -d= -f2 || true
)"

ISOLATION_READY="$(
  grep -E '^FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=' \
    "$OUT/exact_reference_classification.txt" \
    | tail -1 | cut -d= -f2 || true
)"

STATUS="PASS"
if [ "$AUDIT_RC" -ne 0 ]; then
  STATUS="REVIEW"
fi

{
  echo "CLASSIFICATION=R46_R5B3_EXACT_PROJECT_ROOT_BOUNDARY_AUDIT"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "OLD_FOLDBINDRL_PROJECT_DATA_USED=false"

  grep -E \
'^(PROJECT_ROOT_EXACT|BROAD_PREFIX_REFERENCE_COUNT|NEXT_PROJECT_REFERENCE_COUNT|PREFIX_FALSE_POSITIVE_REFERENCE_COUNT|EXACT_OLD_PROJECT_REFERENCE_COUNT|EXACT_OLD_PROJECT_RUNTIME_REFERENCE_COUNT|EXACT_OLD_PROJECT_COMMENT_REFERENCE_COUNT|EXACT_OLD_PROJECT_TEST_DIAGNOSTIC_REFERENCE_COUNT|FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY|EXTERNAL_CONDA_RUNTIME_ENV_REUSE_ALLOWED|GENERATED_RESULTS_MUST_BE_UNDER_FOLDBINDRL_NEXT)=' \
    "$OUT/exact_reference_classification.txt" || true

  if [ "$ISOLATION_READY" = "true" ]; then
    echo "R46_R6_PROJECT_ISOLATION_INPUT_READY=true"
    echo "NEXT=R46_R6_SOURCE_IMPLEMENTATION_OR_BOLTZ_LOCAL_ASSET_STAGING_AS_SEPARATE_STEP"
  else
    echo "R46_R6_PROJECT_ISOLATION_INPUT_READY=false"
    echo "NEXT=REVIEW_EXACT_OLD_RUNTIME_REFERENCES_ONLY"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R5B3_STATUS=$STATUS"
  echo "REPORT=$OUT/exact_reference_classification.txt"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
