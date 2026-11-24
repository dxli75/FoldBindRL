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
STAGE="120F30E_R9F_C3_R8C13_R46_R5B5"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_classify_five_old_cache_references_${STAMP}"
mkdir -p "$OUT"

"$PYTHON" - "$PROJECT" >"$OUT/five_old_cache_reference_classification.txt" 2>&1 <<'PY'
from __future__ import annotations

import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
OLD_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL")
NEW_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL_next")

OLD_CACHE_RE = re.compile(
    r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])"
    r"/cache/[^\s\"'`,;)\]}]*"
)

roots = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]

text_suffixes = {
    ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".ini", ".cfg", ".txt"
}

def classify_cache(path: pathlib.Path) -> tuple[str, pathlib.Path, str]:
    s = str(path).lower()
    rel = path.relative_to(OLD_ROOT / "cache")

    # Immutable third-party runtime assets: must become an independent copy
    # under FoldBindRL_next/cache, never a symlink.
    if (
        s.endswith("/boltz2_conf.ckpt")
        or s.endswith("/mols.tar")
        or "/cache/boltz2/" in s
    ):
        return (
            "IMMUTABLE_BOLTZ_RUNTIME_ASSET",
            NEW_ROOT / "cache" / rel,
            "INDEPENDENT_PROJECT_LOCAL_COPY_REQUIRED_BEFORE_REAL_BOLTZ_SMOKE",
        )

    # ESMFold/Boltz/PyRosetta/structure request caches are generated runtime
    # products and must not be copied from the old project.
    if any(token in s for token in (
        "esmfold",
        "boltz_request",
        "boltz_result",
        "pyrosetta",
        "structure",
        "sequence",
        "fold_cache",
        "request_cache",
        "result_cache",
    )):
        return (
            "GENERATED_RUNTIME_CACHE",
            NEW_ROOT / "outputs" / "cache" / rel,
            "REPOINT_TO_EMPTY_PROJECT_LOCAL_GENERATED_CACHE_DO_NOT_COPY_OLD_CONTENTS",
        )

    return (
        "UNRESOLVED_CACHE_REFERENCE",
        NEW_ROOT / "cache" / rel,
        "REVIEW_BEFORE_REPAIR",
    )

records = []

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

        for lineno, line in enumerate(lines, 1):
            for token in OLD_CACHE_RE.findall(line):
                old_path = pathlib.Path(token.rstrip(":"))
                try:
                    category, local_target, strategy = classify_cache(old_path)
                except Exception:
                    category = "UNRESOLVED_CACHE_REFERENCE"
                    local_target = NEW_ROOT / "cache"
                    strategy = "REVIEW_BEFORE_REPAIR"

                old_exists = old_path.exists()
                old_is_file = old_path.is_file()
                old_is_dir = old_path.is_dir()
                old_size = old_path.stat().st_size if old_is_file else 0

                records.append({
                    "source_file": str(path.relative_to(P)),
                    "line": lineno,
                    "source_text": line.strip(),
                    "old_reference": str(old_path),
                    "old_exists": old_exists,
                    "old_is_file": old_is_file,
                    "old_is_dir": old_is_dir,
                    "old_size": old_size,
                    "category": category,
                    "project_local_target": str(local_target),
                    "project_local_target_exists": local_target.exists(),
                    "repair_strategy": strategy,
                })

print(f"PROJECT={P}")
print(f"OLD_CACHE_REFERENCE_COUNT={len(records)}")
print(f"OLD_CACHE_REFERENCE_FILE_COUNT={len(set(r['source_file'] for r in records))}")

categories = {}
for row in records:
    categories[row["category"]] = categories.get(row["category"], 0) + 1

print("OLD_CACHE_REFERENCE_CATEGORIES=" + json.dumps(categories, sort_keys=True))

immutable = [r for r in records if r["category"] == "IMMUTABLE_BOLTZ_RUNTIME_ASSET"]
generated = [r for r in records if r["category"] == "GENERATED_RUNTIME_CACHE"]
unresolved = [r for r in records if r["category"] == "UNRESOLVED_CACHE_REFERENCE"]

print(f"IMMUTABLE_BOLTZ_RUNTIME_ASSET_REFERENCE_COUNT={len(immutable)}")
print(f"GENERATED_RUNTIME_CACHE_REFERENCE_COUNT={len(generated)}")
print(f"UNRESOLVED_CACHE_REFERENCE_COUNT={len(unresolved)}")

for idx, row in enumerate(records, 1):
    print(f"REFERENCE_BEGIN={idx}")
    for key in (
        "source_file",
        "line",
        "category",
        "repair_strategy",
        "old_reference",
        "old_exists",
        "old_is_file",
        "old_is_dir",
        "old_size",
        "project_local_target",
        "project_local_target_exists",
        "source_text",
    ):
        print(f"{key.upper()}={row[key]}")
    print(f"REFERENCE_END={idx}")

# Exact source-file repair plan.
repair_files = sorted(set(r["source_file"] for r in records))
print(f"REPAIR_SOURCE_FILE_COUNT={len(repair_files)}")
for item in repair_files:
    print(f"REPAIR_SOURCE_FILE={item}")

# Determine whether source-path repair can be planned now.
# Generated caches can safely be repointed to empty project-local locations.
# Immutable Boltz assets require independent local staging before real inference,
# but source code can still be repointed before the asset files exist.
source_repair_plan_ready = (
    len(records) > 0
    and len(unresolved) == 0
)

asset_stage_required = len(immutable) > 0
generated_cache_repoint_required = len(generated) > 0

print(f"SOURCE_PATH_REPAIR_PLAN_READY={str(source_repair_plan_ready).lower()}")
print(f"BOLTZ_LOCAL_IMMUTABLE_ASSET_STAGE_REQUIRED={str(asset_stage_required).lower()}")
print(f"GENERATED_CACHE_REPOINT_REQUIRED={str(generated_cache_repoint_required).lower()}")
print("OLD_CACHE_CONTENT_REUSE_FOR_GENERATED_RESULTS_ALLOWED=false")
print("OLD_PROJECT_SYMLINK_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
PY

AUDIT_RC=$?

PLAN_READY="$(
    grep -E '^SOURCE_PATH_REPAIR_PLAN_READY=' \
        "$OUT/five_old_cache_reference_classification.txt" \
        | tail -1 | cut -d= -f2 || true
)"
UNRESOLVED="$(
    grep -E '^UNRESOLVED_CACHE_REFERENCE_COUNT=' \
        "$OUT/five_old_cache_reference_classification.txt" \
        | tail -1 | cut -d= -f2 || true
)"
IMMUTABLE="$(
    grep -E '^IMMUTABLE_BOLTZ_RUNTIME_ASSET_REFERENCE_COUNT=' \
        "$OUT/five_old_cache_reference_classification.txt" \
        | tail -1 | cut -d= -f2 || true
)"
GENERATED="$(
    grep -E '^GENERATED_RUNTIME_CACHE_REFERENCE_COUNT=' \
        "$OUT/five_old_cache_reference_classification.txt" \
        | tail -1 | cut -d= -f2 || true
)"

STATUS="PASS"
if [ "$AUDIT_RC" -ne 0 ]; then
    STATUS="REVIEW"
fi

{
    echo "CLASSIFICATION=R46_R5B5_FIVE_OLD_CACHE_REFERENCES_CLASSIFIED_FOR_PROJECT_LOCAL_REPAIR"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "OLD_FOLDBINDRL_PROJECT_DATA_USED=false"

    grep -E \
'^(OLD_CACHE_REFERENCE_COUNT|OLD_CACHE_REFERENCE_FILE_COUNT|OLD_CACHE_REFERENCE_CATEGORIES|IMMUTABLE_BOLTZ_RUNTIME_ASSET_REFERENCE_COUNT|GENERATED_RUNTIME_CACHE_REFERENCE_COUNT|UNRESOLVED_CACHE_REFERENCE_COUNT|REPAIR_SOURCE_FILE_COUNT|SOURCE_PATH_REPAIR_PLAN_READY|BOLTZ_LOCAL_IMMUTABLE_ASSET_STAGE_REQUIRED|GENERATED_CACHE_REPOINT_REQUIRED|OLD_CACHE_CONTENT_REUSE_FOR_GENERATED_RESULTS_ALLOWED|OLD_PROJECT_SYMLINK_ALLOWED)=' \
        "$OUT/five_old_cache_reference_classification.txt" || true

    if [ "$PLAN_READY" = "true" ]; then
        echo "R46_R5C_PROJECT_LOCAL_CACHE_PATH_REPAIR_READY=true"
        echo "R46_R6_PROJECT_ISOLATION_INPUT_READY_AFTER_R46_R5C=true"
        echo "NEXT=R46_R5C_BACKUP_AND_REPAIR_EXACT_FIVE_OLD_CACHE_REFERENCES_ONLY"
    else
        echo "R46_R5C_PROJECT_LOCAL_CACHE_PATH_REPAIR_READY=false"
        echo "R46_R6_PROJECT_ISOLATION_INPUT_READY_AFTER_R46_R5C=false"
        echo "NEXT=REVIEW_UNRESOLVED_CACHE_REFERENCE_DETAILS"
    fi

    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R5B5_STATUS=$STATUS"
    echo "REPORT=$OUT/five_old_cache_reference_classification.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
