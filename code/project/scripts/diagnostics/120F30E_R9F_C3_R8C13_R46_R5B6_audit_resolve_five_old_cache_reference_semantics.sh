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
STAGE="120F30E_R9F_C3_R8C13_R46_R5B6"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_five_cache_reference_semantics_${STAMP}"
mkdir -p "$OUT"

LATEST_B5="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R5B5_classify_five_old_cache_references_*/five_old_cache_reference_classification.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr \
  | head -1 \
  | cut -d' ' -f2-
)"

if [ -z "${LATEST_B5:-}" ] || [ ! -s "$LATEST_B5" ]; then
    echo "ERROR=R46_R5B5_REPORT_NOT_FOUND"
    exit 3
fi

"$PYTHON" - "$PROJECT" "$LATEST_B5" >"$OUT/five_cache_reference_semantics.txt" 2>&1 <<'PY'
from __future__ import annotations

import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
REPORT = pathlib.Path(sys.argv[2]).resolve()
OLD_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL")
NEW_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL_next")

text = REPORT.read_text(encoding="utf-8", errors="ignore")

blocks = re.findall(
    r"REFERENCE_BEGIN=(\d+)\n(.*?)\nREFERENCE_END=\1",
    text,
    flags=re.S,
)

def parse_block(body: str):
    out = {}
    for line in body.splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.strip()
    return out

records = [parse_block(body) for _, body in blocks]

print(f"SOURCE_REPORT={REPORT}")
print(f"REFERENCE_RECORD_COUNT={len(records)}")

def bool_from(v: str) -> bool:
    return str(v).lower() == "true"

def source_context(source_file: str, lineno: int):
    p = P / source_file
    if not p.is_file():
        return []
    try:
        lines = p.read_text(encoding="utf-8", errors="ignore").splitlines()
    except OSError:
        return []
    lo = max(1, lineno - 3)
    hi = min(len(lines), lineno + 3)
    return [(i, lines[i-1]) for i in range(lo, hi+1)]

def sample_dir(path: pathlib.Path, limit=40):
    if not path.is_dir():
        return []
    try:
        items = sorted(path.iterdir(), key=lambda x: x.name)[:limit]
    except OSError:
        return []
    return [
        {
            "name": x.name,
            "is_file": x.is_file(),
            "is_dir": x.is_dir(),
            "size": x.stat().st_size if x.is_file() else 0,
        }
        for x in items
    ]

def classify(old: pathlib.Path, source_text: str, source_file: str):
    low_path = str(old).lower()
    low_src = source_text.lower()
    basename = old.name.lower()
    suffix = old.suffix.lower()

    immutable_tokens = (
        "ckpt", "checkpoint", "weights", "model", "mols.tar",
        "ccd", "boltz2_conf", "parameter", "params"
    )
    generated_tokens = (
        "request", "result", "prediction", "predict", "esmfold",
        "pyrosetta", "sequence", "structure", "workplan",
        "artifact", "evidence", "runtime_cache", "fold_cache",
        "terminal", "interface"
    )

    if old.is_file():
        size = old.stat().st_size
        if (
            suffix in {".ckpt", ".pt", ".pth", ".safetensors"}
            or basename == "mols.tar"
            or any(t in basename for t in ("checkpoint", "weights"))
            or (size >= 100_000_000 and suffix in {".tar", ".gz", ".zip"})
        ):
            return "IMMUTABLE_RUNTIME_ASSET", "COPY_INDEPENDENTLY_TO_NEXT_CACHE"
        return "GENERATED_OR_SMALL_CACHE_FILE", "REPOINT_OR_REGENERATE_IN_NEXT"

    if old.is_dir():
        sample = sample_dir(old)
        names = " ".join(x["name"].lower() for x in sample)
        if any(t in names for t in immutable_tokens):
            # A directory can hold both immutable assets and generated results.
            # If source semantics say request/result/prediction, generated wins.
            if any(t in low_src or t in low_path for t in generated_tokens):
                return "GENERATED_RUNTIME_CACHE_DIR", "REPOINT_TO_EMPTY_NEXT_OUTPUT_CACHE"
            return "IMMUTABLE_RUNTIME_ASSET_DIR", "COPY_REQUIRED_ASSETS_TO_NEXT_CACHE"
        if any(t in low_src or t in low_path or t in names for t in generated_tokens):
            return "GENERATED_RUNTIME_CACHE_DIR", "REPOINT_TO_EMPTY_NEXT_OUTPUT_CACHE"
        # Generic cache directories are still more likely generated than immutable;
        # keep unresolved unless directory sample proves otherwise.
        return "UNRESOLVED_CACHE_DIR", "REVIEW_DIRECTORY_CONTENTS_AND_SOURCE_CONTEXT"

    # Missing old path: use source semantics only.
    if any(t in low_src or t in low_path for t in generated_tokens):
        return "MISSING_GENERATED_CACHE_REFERENCE", "REPOINT_TO_EMPTY_NEXT_OUTPUT_CACHE"
    if any(t in low_src or t in low_path for t in immutable_tokens):
        return "MISSING_IMMUTABLE_ASSET_REFERENCE", "STAGE_INDEPENDENT_NEXT_ASSET"
    return "UNRESOLVED_MISSING_CACHE_REFERENCE", "REVIEW_SOURCE_CONTEXT"

classified = []

for idx, row in enumerate(records, 1):
    source_file = row.get("SOURCE_FILE", "")
    try:
        lineno = int(row.get("LINE", "0") or 0)
    except ValueError:
        lineno = 0
    old = pathlib.Path(row.get("OLD_REFERENCE", ""))
    source_text = row.get("SOURCE_TEXT", "")

    category, action = classify(old, source_text, source_file)

    try:
        rel = old.relative_to(OLD_ROOT / "cache")
    except Exception:
        rel = pathlib.Path(old.name)

    if category.startswith("IMMUTABLE") or "IMMUTABLE" in category:
        proposed = NEW_ROOT / "cache" / rel
    else:
        proposed = NEW_ROOT / "outputs" / "cache" / rel

    sample = sample_dir(old)

    rec = {
        "index": idx,
        "source_file": source_file,
        "line": lineno,
        "old_reference": str(old),
        "old_exists": old.exists(),
        "old_is_file": old.is_file(),
        "old_is_dir": old.is_dir(),
        "old_size": old.stat().st_size if old.is_file() else 0,
        "category": category,
        "recommended_action": action,
        "project_local_target": str(proposed),
        "project_local_target_exists": proposed.exists(),
        "source_text": source_text,
        "context": source_context(source_file, lineno),
        "dir_sample": sample,
    }
    classified.append(rec)

categories = {}
for rec in classified:
    categories[rec["category"]] = categories.get(rec["category"], 0) + 1

print("RESOLVED_REFERENCE_CATEGORIES=" + json.dumps(categories, sort_keys=True))
print(
    "SEMANTICALLY_RESOLVED_REFERENCE_COUNT="
    + str(sum(not r["category"].startswith("UNRESOLVED") for r in classified))
)
print(
    "STILL_UNRESOLVED_REFERENCE_COUNT="
    + str(sum(r["category"].startswith("UNRESOLVED") for r in classified))
)

for rec in classified:
    i = rec["index"]
    print(f"REFERENCE_BEGIN={i}")
    for key in (
        "source_file",
        "line",
        "category",
        "recommended_action",
        "old_reference",
        "old_exists",
        "old_is_file",
        "old_is_dir",
        "old_size",
        "project_local_target",
        "project_local_target_exists",
        "source_text",
    ):
        print(f"{key.upper()}={rec[key]}")

    print("SOURCE_CONTEXT_BEGIN")
    for lineno, line in rec["context"]:
        marker = ">>" if lineno == rec["line"] else "  "
        print(f"{marker} {lineno}: {line}")
    print("SOURCE_CONTEXT_END")

    print("OLD_CACHE_DIR_SAMPLE_BEGIN")
    for item in rec["dir_sample"]:
        kind = "DIR" if item["is_dir"] else "FILE"
        print(f"{kind} size={item['size']} name={item['name']}")
    print("OLD_CACHE_DIR_SAMPLE_END")
    print(f"REFERENCE_END={i}")

repair_ready = all(
    not r["category"].startswith("UNRESOLVED")
    for r in classified
) and len(classified) == 5

print(f"FIVE_REFERENCE_SEMANTIC_REPAIR_PLAN_READY={str(repair_ready).lower()}")

immutable_count = sum(
    "IMMUTABLE" in r["category"] for r in classified
)
generated_count = len(classified) - immutable_count - sum(
    r["category"].startswith("UNRESOLVED") for r in classified
)

print(f"IMMUTABLE_ASSET_REFERENCE_COUNT={immutable_count}")
print(f"GENERATED_CACHE_REFERENCE_COUNT={generated_count}")
print("SOURCE_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("OLD_CACHE_CONTENT_COPIED=false")
print("GPU_USED=false")
PY

AUDIT_RC=$?

READY="$(
  grep -E '^FIVE_REFERENCE_SEMANTIC_REPAIR_PLAN_READY=' \
    "$OUT/five_cache_reference_semantics.txt" \
  | tail -1 | cut -d= -f2 || true
)"
UNRESOLVED="$(
  grep -E '^STILL_UNRESOLVED_REFERENCE_COUNT=' \
    "$OUT/five_cache_reference_semantics.txt" \
  | tail -1 | cut -d= -f2 || true
)"

STATUS="PASS"
[ "$AUDIT_RC" -eq 0 ] || STATUS="REVIEW"

{
    echo "CLASSIFICATION=R46_R5B6_FIVE_OLD_CACHE_REFERENCE_SEMANTICS_RESOLVED_FROM_EXISTING_R46_R5B5_REPORT"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "OLD_CACHE_CONTENT_COPIED=false"
    echo "GPU_USED=false"

    grep -E \
'^(REFERENCE_RECORD_COUNT|RESOLVED_REFERENCE_CATEGORIES|SEMANTICALLY_RESOLVED_REFERENCE_COUNT|STILL_UNRESOLVED_REFERENCE_COUNT|IMMUTABLE_ASSET_REFERENCE_COUNT|GENERATED_CACHE_REFERENCE_COUNT|FIVE_REFERENCE_SEMANTIC_REPAIR_PLAN_READY)=' \
      "$OUT/five_cache_reference_semantics.txt" || true

    echo "===== FIVE REFERENCES ====="
    grep -E \
'^(REFERENCE_BEGIN|SOURCE_FILE|LINE|CATEGORY|RECOMMENDED_ACTION|OLD_REFERENCE|OLD_EXISTS|OLD_IS_FILE|OLD_IS_DIR|OLD_SIZE|PROJECT_LOCAL_TARGET|REFERENCE_END)=' \
      "$OUT/five_cache_reference_semantics.txt" || true

    if [ "$READY" = "true" ]; then
        echo "R46_R5C_EXACT_CACHE_REPAIR_INPUT_READY=true"
        echo "NEXT=R46_R5C_BACKUP_REPOINT_FIVE_REFERENCES_AND_STAGE_ONLY_REQUIRED_IMMUTABLE_ASSETS"
    else
        echo "R46_R5C_EXACT_CACHE_REPAIR_INPUT_READY=false"
        echo "NEXT=REVIEW_SOURCE_CONTEXT_FOR_STILL_UNRESOLVED_REFERENCES"
    fi

    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R5B6_STATUS=$STATUS"
    echo "REPORT=$OUT/five_cache_reference_semantics.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
