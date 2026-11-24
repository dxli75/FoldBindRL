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
STAGE="120F30E_R9F_C3_R8C13_R46_R5B4"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_old_runtime_reference_provenance_${STAMP}"
mkdir -p "$OUT"

"$PYTHON" - "$PROJECT" >"$OUT/exact_old_runtime_reference_provenance.txt" 2>&1 <<'PY'
from __future__ import annotations

import ast
import json
import os
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
OLD_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL")
NEW_ROOT = pathlib.Path("/public/ldx/x_proj/FoldBindRL_next")

OLD_EXACT = re.compile(
    r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])"
)

PATH_TOKEN = re.compile(
    r"/public/ldx/x_proj/FoldBindRL(?![A-Za-z0-9_])"
    r"[^\s\"'`,;)\]}]*"
)

RUNTIME_ROOTS = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]

TEXT_SUFFIXES = {
    ".py", ".sh", ".json", ".jsonl", ".yaml", ".yml",
    ".toml", ".ini", ".cfg", ".txt"
}

def classify_target(path_text: str) -> str:
    try:
        rel = pathlib.Path(path_text).relative_to(OLD_ROOT)
    except Exception:
        return "OLD_PROJECT_OTHER"

    parts = tuple(rel.parts)
    if not parts:
        return "OLD_PROJECT_ROOT"

    top = parts[0].lower()
    mapping = {
        "cache": "OLD_PROJECT_CACHE",
        "outputs": "OLD_PROJECT_OUTPUT",
        "results": "OLD_PROJECT_RESULT",
        "runs": "OLD_PROJECT_RUN",
        "data": "OLD_PROJECT_DATA",
        "configs": "OLD_PROJECT_CONFIG",
        "scripts": "OLD_PROJECT_SCRIPT",
        "src": "OLD_PROJECT_SOURCE",
        "foldbindrl": "OLD_PROJECT_SOURCE",
    }
    return mapping.get(top, "OLD_PROJECT_OTHER")


def get_ast_context(path: pathlib.Path, lineno: int) -> dict[str, Any]:
    result = {
        "ast_node": "",
        "function": "",
        "class": "",
        "assignment_target": "",
        "is_default_value": False,
        "is_call_argument": False,
    }

    if path.suffix.lower() != ".py":
        return result

    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
        tree = ast.parse(text)
    except Exception:
        return result

    parents = {}
    for node in ast.walk(tree):
        for child in ast.iter_child_nodes(node):
            parents[child] = node

    candidates = []
    for node in ast.walk(tree):
        start = getattr(node, "lineno", None)
        end = getattr(node, "end_lineno", start)
        if start is None:
            continue
        if start <= lineno <= (end or start):
            candidates.append(node)

    if not candidates:
        return result

    node = min(
        candidates,
        key=lambda x: (
            (getattr(x, "end_lineno", getattr(x, "lineno", lineno)) or lineno)
            - getattr(x, "lineno", lineno),
            -getattr(x, "lineno", 0),
        ),
    )

    result["ast_node"] = type(node).__name__

    cur = node
    while cur in parents:
        cur = parents[cur]
        if not result["function"] and isinstance(
            cur, (ast.FunctionDef, ast.AsyncFunctionDef)
        ):
            result["function"] = cur.name
        if not result["class"] and isinstance(cur, ast.ClassDef):
            result["class"] = cur.name

    for cand in candidates:
        if isinstance(cand, (ast.Assign, ast.AnnAssign)):
            target = getattr(cand, "target", None)
            if target is None and getattr(cand, "targets", None):
                target = cand.targets[0]
            if target is not None:
                try:
                    result["assignment_target"] = ast.unparse(target)
                except Exception:
                    pass
        if isinstance(cand, (ast.FunctionDef, ast.AsyncFunctionDef)):
            for default in list(cand.args.defaults) + list(cand.args.kw_defaults):
                if default is None:
                    continue
                s = getattr(default, "lineno", -1)
                e = getattr(default, "end_lineno", s)
                if s <= lineno <= e:
                    result["is_default_value"] = True
        if isinstance(cand, ast.Call):
            for arg in list(cand.args) + [kw.value for kw in cand.keywords]:
                s = getattr(arg, "lineno", -1)
                e = getattr(arg, "end_lineno", s)
                if s <= lineno <= e:
                    result["is_call_argument"] = True

    return result


def yaml_or_config_key(line: str) -> str:
    stripped = line.strip()
    m = re.match(r'([A-Za-z0-9_.-]+)\s*[:=]\s*', stripped)
    return m.group(1) if m else ""


hits = []
for root in RUNTIME_ROOTS:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in TEXT_SUFFIXES:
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
            if not OLD_EXACT.search(line):
                continue

            tokens = PATH_TOKEN.findall(line)
            if not tokens:
                tokens = ["/public/ldx/x_proj/FoldBindRL"]

            for token in tokens:
                clean = token.rstrip(":")
                target_kind = classify_target(clean)

                try:
                    suffix = pathlib.Path(clean).relative_to(OLD_ROOT)
                    proposed = NEW_ROOT / suffix
                except Exception:
                    suffix = pathlib.Path()
                    proposed = NEW_ROOT

                old_exists = pathlib.Path(clean).exists()
                new_exists = proposed.exists()

                ast_ctx = get_ast_context(path, lineno)

                hits.append({
                    "source_file": str(path.relative_to(P)),
                    "line": lineno,
                    "source_text": line.strip(),
                    "old_reference": clean,
                    "target_kind": target_kind,
                    "old_target_exists": old_exists,
                    "project_local_candidate": str(proposed),
                    "project_local_candidate_exists": new_exists,
                    "config_key": yaml_or_config_key(line),
                    **ast_ctx,
                })

print(f"PROJECT={P}")
print(f"EXACT_OLD_RUNTIME_REFERENCE_RECORD_COUNT={len(hits)}")

source_files = sorted({x["source_file"] for x in hits})
print(f"EXACT_OLD_RUNTIME_REFERENCE_FILE_COUNT={len(source_files)}")

kinds = {}
for row in hits:
    kinds[row["target_kind"]] = kinds.get(row["target_kind"], 0) + 1

print(
    "EXACT_OLD_RUNTIME_REFERENCE_KINDS="
    + json.dumps(kinds, sort_keys=True)
)

for idx, row in enumerate(hits, 1):
    print(f"REFERENCE_BEGIN={idx}")
    for key in (
        "source_file",
        "line",
        "config_key",
        "ast_node",
        "class",
        "function",
        "assignment_target",
        "is_default_value",
        "is_call_argument",
        "target_kind",
        "old_reference",
        "old_target_exists",
        "project_local_candidate",
        "project_local_candidate_exists",
        "source_text",
    ):
        print(f"{key.upper()}={row.get(key)}")
    print(f"REFERENCE_END={idx}")

# Symlink audit: symlinks anywhere in current project's runtime/cache/output surfaces
# may not resolve into the old project.
symlink_roots = [
    P / "src",
    P / "scripts",
    P / "configs",
    P / "data",
    P / "cache",
    P / "outputs",
]
old_symlinks = []
all_symlinks = []

for root in symlink_roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        try:
            if not path.is_symlink():
                continue
            resolved = path.resolve(strict=False)
        except OSError:
            continue

        rec = (str(path.relative_to(P)), str(resolved))
        all_symlinks.append(rec)

        try:
            resolved.relative_to(OLD_ROOT)
            old_symlinks.append(rec)
        except ValueError:
            pass

print(f"PROJECT_SYMLINK_COUNT={len(all_symlinks)}")
print(f"OLD_PROJECT_TARGET_SYMLINK_COUNT={len(old_symlinks)}")

for rel, resolved in old_symlinks:
    print(f"OLD_PROJECT_SYMLINK={rel} -> {resolved}")

# Decide whether automatic path replacement would be safe.
# Safe means every exact old runtime reference has a same-relative local target already
# present AND there are no old-project symlinks. We still do not modify anything here.
auto_repair_safe = (
    len(hits) > 0
    and all(row["project_local_candidate_exists"] for row in hits)
    and len(old_symlinks) == 0
)

manual_resolution_required = (
    len(hits) > 0
    and not auto_repair_safe
)

print(
    "EXACT_PATH_REPLACEMENT_AUTOREPAIR_SAFE="
    f"{str(auto_repair_safe).lower()}"
)
print(
    "EXACT_REFERENCE_MANUAL_RESOLUTION_REQUIRED="
    f"{str(manual_resolution_required).lower()}"
)

print("OLD_PROJECT_REFERENCE_REPAIR_EXECUTED=false")
print("SOURCE_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GENERATED_RESULTS_MODIFIED=false")
PY

AUDIT_RC=$?

COUNT="$(
    grep -E '^EXACT_OLD_RUNTIME_REFERENCE_RECORD_COUNT=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" \
        | tail -1 | cut -d= -f2 || true
)"

FILES="$(
    grep -E '^EXACT_OLD_RUNTIME_REFERENCE_FILE_COUNT=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" \
        | tail -1 | cut -d= -f2 || true
)"

AUTO_SAFE="$(
    grep -E '^EXACT_PATH_REPLACEMENT_AUTOREPAIR_SAFE=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" \
        | tail -1 | cut -d= -f2 || true
)"

MANUAL="$(
    grep -E '^EXACT_REFERENCE_MANUAL_RESOLUTION_REQUIRED=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" \
        | tail -1 | cut -d= -f2 || true
)"

SYMLINKS="$(
    grep -E '^OLD_PROJECT_TARGET_SYMLINK_COUNT=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" \
        | tail -1 | cut -d= -f2 || true
)"

STATUS="PASS"
if [ "$AUDIT_RC" -ne 0 ]; then
    STATUS="REVIEW"
fi

{
    echo "CLASSIFICATION=R46_R5B4_EXACT_OLD_RUNTIME_REFERENCE_PROVENANCE_AND_PROJECT_LOCAL_REPLACEMENT_READINESS_AUDITED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GENERATED_RESULTS_MODIFIED=false"
    echo "GPU_USED=false"
    echo "OLD_FOLDBINDRL_PROJECT_DATA_USED=false"

    grep -E \
'^(EXACT_OLD_RUNTIME_REFERENCE_RECORD_COUNT|EXACT_OLD_RUNTIME_REFERENCE_FILE_COUNT|EXACT_OLD_RUNTIME_REFERENCE_KINDS|PROJECT_SYMLINK_COUNT|OLD_PROJECT_TARGET_SYMLINK_COUNT|EXACT_PATH_REPLACEMENT_AUTOREPAIR_SAFE|EXACT_REFERENCE_MANUAL_RESOLUTION_REQUIRED|OLD_PROJECT_REFERENCE_REPAIR_EXECUTED)=' \
        "$OUT/exact_old_runtime_reference_provenance.txt" || true

    if [ "${COUNT:-0}" -eq 0 ] 2>/dev/null && [ "${SYMLINKS:-0}" -eq 0 ] 2>/dev/null; then
        echo "FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=true"
        echo "R46_R6_PROJECT_ISOLATION_INPUT_READY=true"
        echo "NEXT=R46_R6_SOURCE_IMPLEMENTATION"
    elif [ "$AUTO_SAFE" = "true" ]; then
        echo "FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=false"
        echo "R46_R6_PROJECT_ISOLATION_INPUT_READY=false"
        echo "NEXT=R46_R5C_BACKUP_AND_EXACT_PROJECT_LOCAL_PATH_REPAIR_ONLY"
    else
        echo "FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=false"
        echo "R46_R6_PROJECT_ISOLATION_INPUT_READY=false"
        echo "NEXT=R46_R5B4_REVIEW_FIVE_EXACT_REFERENCES_BEFORE_REPAIR"
    fi

    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R5B4_STATUS=$STATUS"
    echo "REPORT=$OUT/exact_old_runtime_reference_provenance.txt"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
