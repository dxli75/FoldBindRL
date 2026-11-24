#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R5"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_static_geometry_authority_audit_${STAMP}"
REPORT="$OUT/r46_r12_r5_static_geometry_authority.json"
DETAILS="$OUT/r46_r12_r5_static_geometry_authority.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

LATEST_R12_R4="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R12_R4_audit_exact_r12_r3_failure_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R12_R4" ] || fail 2 "R46_R12_R4_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R12_R4_STATUS=PASS$' "$LATEST_R12_R4" \
  || fail 2 "R46_R12_R4_NOT_PASS"
grep -q '^FAILURE_CLASS=PHYSICAL_PACKING_PROVIDER_NOT_BOUND_AT_RESTORE$' "$LATEST_R12_R4" \
  || fail 2 "R46_R12_R4_FAILURE_CLASS_DIFFERS"

R9_RESOLVER="$(
  grep '^RESOLVER=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$R9_RESOLVER" ] || fail 2 "R46_R9_RESOLVER_NOT_FOUND"

"$PYTHON" - "$PROJECT" "$R9_RESOLVER" >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R9_RESOLVER = pathlib.Path(sys.argv[2]).resolve()

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

resolver = json.loads(R9_RESOLVER.read_text(encoding="utf-8"))

# Search all production/runtime source files for actual static_geometry usage.
roots = [
    P / "src" / "foldbindrl",
    P / "scripts" / "run",
    P / "scripts" / "data",
]
files = []
for root in roots:
    if root.exists():
        files.extend(root.rglob("*.py"))

static_hits = []
packing_tree_calls = []
definitions = []
classes = []
return_candidates = []
attribute_accesses = []

for path in sorted(set(files)):
    try:
        text = read(path)
    except Exception:
        continue
    if "static_geometry" not in text and "PackingPUCTTree(" not in text:
        continue

    rel = str(path.relative_to(P))
    try:
        tree = ast.parse(text)
    except Exception:
        continue

    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            low = node.name.lower()
            if "geometry" in low or "packing" in low:
                classes.append({
                    "path": rel,
                    "line": node.lineno,
                    "name": node.name,
                    "source": (ast.get_source_segment(text, node) or ast.unparse(node))[:18000],
                })

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            low = node.name.lower()
            try:
                src = ast.get_source_segment(text, node) or ast.unparse(node)
            except Exception:
                src = ""
            if "geometry" in low or "static_geometry" in src:
                definitions.append({
                    "path": rel,
                    "line": node.lineno,
                    "name": node.name,
                    "source": src[:22000],
                })

        if isinstance(node, ast.Assign):
            try:
                src = ast.get_source_segment(text, node) or ast.unparse(node)
            except Exception:
                src = ""
            if "static_geometry" in src:
                static_hits.append({
                    "path": rel,
                    "line": getattr(node, "lineno", None),
                    "kind": "assign",
                    "source": src[:5000],
                })

        if isinstance(node, ast.Call):
            try:
                src = ast.get_source_segment(text, node) or ast.unparse(node)
            except Exception:
                src = ""
            if "PackingPUCTTree(" in src:
                packing_tree_calls.append({
                    "path": rel,
                    "line": getattr(node, "lineno", None),
                    "source": src[:8000],
                })
            if "static_geometry" in src:
                static_hits.append({
                    "path": rel,
                    "line": getattr(node, "lineno", None),
                    "kind": "call",
                    "source": src[:8000],
                })

        if isinstance(node, ast.Attribute):
            try:
                src = ast.unparse(node)
            except Exception:
                src = ""
            if src.startswith("static_geometry.") or ".static_geometry." in src:
                attribute_accesses.append({
                    "path": rel,
                    "line": getattr(node, "lineno", None),
                    "source": src,
                })

# Inspect PackingPUCTTree specifically for what static_geometry must expose.
tree_path = P / "src/foldbindrl/mcts/packing_puct_executor.py"
tree_text = read(tree_path)
tree_ast = ast.parse(tree_text)

packing_tree_init = None
on_demand_methods = []
for node in tree_ast.body:
    if isinstance(node, ast.ClassDef) and node.name == "PackingPUCTTree":
        for sub in node.body:
            if isinstance(sub, (ast.FunctionDef, ast.AsyncFunctionDef)):
                src = ast.get_source_segment(tree_text, sub) or ast.unparse(sub)
                if sub.name == "__init__":
                    packing_tree_init = {
                        "line": sub.lineno,
                        "source": src,
                    }
                if "static_geometry" in src or "packing_provider" in src:
                    on_demand_methods.append({
                        "name": sub.name,
                        "line": sub.lineno,
                        "source": src,
                    })

# Extract exact attribute surface used on self.static_geometry.
geometry_attrs = set()
for row in on_demand_methods:
    try:
        tr = ast.parse(row["source"])
    except Exception:
        continue
    for node in ast.walk(tr):
        if isinstance(node, ast.Attribute):
            try:
                src = ast.unparse(node)
            except Exception:
                continue
            m = re.match(r"(?:self\.)?static_geometry\.([A-Za-z_][A-Za-z0-9_]*)$", src)
            if m:
                geometry_attrs.add(m.group(1))
            m2 = re.match(r"self\.static_geometry\.([A-Za-z_][A-Za-z0-9_]*)$", src)
            if m2:
                geometry_attrs.add(m2.group(1))

# Rank likely builder definitions from actual source naming and static_geometry assignment.
builder_candidates = []
for row in definitions:
    score = 0
    name = row["name"].lower()
    src = row["source"].lower()
    if "static_geometry" in name:
        score += 100
    if "build" in name or "load" in name or "resolve" in name:
        score += 30
    if "static_geometry" in src:
        score += 30
    if "receptor" in src:
        score += 10
    if "scaffold" in src:
        score += 10
    if "backbone" in src:
        score += 10
    if score:
        builder_candidates.append({**row, "score": score})

builder_candidates.sort(key=lambda r: (-r["score"], r["path"], r["line"]))

# Also detect direct class constructors assigned to static_geometry.
constructor_candidates = []
for row in static_hits:
    src = row["source"]
    if "=" in src:
        lhs, rhs = src.split("=", 1)
        if "static_geometry" in lhs:
            constructor_candidates.append(row)

# R9 resolver runtime assets that may feed the builder.
resolver_runtime = {
    key: resolver.get(key)
    for key in (
        "context_artifact",
        "verified_context_artifact",
        "field_artifact",
        "rotamer_index_artifact",
        "geometry_audit",
        "scaffold_root",
        "receptor",
        "provider_id",
        "historical_candidate_limit",
        "historical_cumulative_probability",
    )
}

# Search config/scripts for exact geometry loader call around known runtime assets.
runtime_asset_hits = []
for path in sorted(set(files)):
    try:
        text = read(path)
    except Exception:
        continue
    low = text.lower()
    if (
        "geometry_audit" in low
        and "scaffold_root" in low
        and "receptor" in low
        and ("static_geometry" in low or "packingpucttree(" in low)
    ):
        runtime_asset_hits.append({
            "path": str(path.relative_to(P)),
            "sha256": sha(path),
        })

# Determine readiness conservatively: there must be at least one exact
# static_geometry constructor/loader source and its required attributes known.
static_geometry_builder_discovered = bool(builder_candidates or constructor_candidates)
static_geometry_contract_surface_ready = bool(geometry_attrs)

result = {
    "contract": "r46-r12-r5-static-geometry-authority-audit-v1",
    "audit_mode": "READ_ONLY",
    "r9_resolver": str(R9_RESOLVER),
    "r9_runtime_assets": resolver_runtime,
    "packing_puct_tree_source": str(tree_path.relative_to(P)),
    "packing_puct_tree_sha256": sha(tree_path),
    "packing_puct_tree_init": packing_tree_init,
    "on_demand_tree_methods": on_demand_methods,
    "static_geometry_required_attributes": sorted(geometry_attrs),
    "static_geometry_hits": static_hits,
    "packing_puct_tree_calls": packing_tree_calls,
    "geometry_classes": classes,
    "geometry_definitions": definitions,
    "builder_candidates": builder_candidates,
    "constructor_candidates": constructor_candidates,
    "runtime_asset_hits": runtime_asset_hits,
    "static_geometry_builder_discovered": static_geometry_builder_discovered,
    "static_geometry_contract_surface_ready": static_geometry_contract_surface_ready,
    "r46_r12_r6_static_geometry_binding_input_ready": (
        static_geometry_builder_discovered
        and static_geometry_contract_surface_ready
    ),
    "source_modified": False,
    "cache_modified": False,
    "tree_modified": False,
    "ledger_modified": False,
    "native_backup_executed": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys

d = json.load(open(sys.argv[1]))

print(
    "STATIC_GEOMETRY_BUILDER_DISCOVERED="
    + str(bool(d["static_geometry_builder_discovered"])).lower()
)
print(
    "STATIC_GEOMETRY_CONTRACT_SURFACE_READY="
    + str(bool(d["static_geometry_contract_surface_ready"])).lower()
)
print(
    "R46_R12_R6_STATIC_GEOMETRY_BINDING_INPUT_READY="
    + str(bool(d["r46_r12_r6_static_geometry_binding_input_ready"])).lower()
)
print(
    "STATIC_GEOMETRY_REQUIRED_ATTRIBUTES="
    + ",".join(d["static_geometry_required_attributes"])
)

for row in d["builder_candidates"][:20]:
    print(
        "STATIC_GEOMETRY_BUILDER "
        f"path={row['path']} "
        f"line={row['line']} "
        f"name={row['name']} "
        f"score={row['score']}"
    )
    for line in row["source"].splitlines():
        low = line.lower()
        if any(
            token in low
            for token in (
                "static_geometry",
                "receptor",
                "scaffold",
                "backbone",
                "geometry_audit",
                "return ",
            )
        ):
            print(
                "STATIC_GEOMETRY_BUILDER_SOURCE "
                f"path={row['path']} "
                f"name={row['name']} "
                f"text={line.strip()}"
            )

for row in d["constructor_candidates"][:20]:
    print(
        "STATIC_GEOMETRY_CONSTRUCTOR "
        f"path={row['path']} "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["packing_puct_tree_calls"][:20]:
    print(
        "PACKING_PUCT_TREE_CALL "
        f"path={row['path']} "
        f"line={row['line']}"
    )
    for line in row["source"].splitlines():
        if "static_geometry" in line or "packing_provider" in line:
            print(
                "PACKING_PUCT_TREE_CALL_SOURCE "
                f"path={row['path']} "
                f"text={line.strip()}"
            )

for row in d["runtime_asset_hits"]:
    print(
        "RUNTIME_ASSET_SOURCE "
        f"path={row['path']} "
        f"sha256={row['sha256']}"
    )
PY

READY="$(
  grep '^R46_R12_R6_STATIC_GEOMETRY_BINDING_INPUT_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R12_R5_EXACT_STATIC_GEOMETRY_RUNTIME_AUTHORITY_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(STATIC_GEOMETRY_BUILDER_DISCOVERED|STATIC_GEOMETRY_CONTRACT_SURFACE_READY|R46_R12_R6_STATIC_GEOMETRY_BINDING_INPUT_READY|STATIC_GEOMETRY_REQUIRED_ATTRIBUTES|STATIC_GEOMETRY_BUILDER|STATIC_GEOMETRY_BUILDER_SOURCE|STATIC_GEOMETRY_CONSTRUCTOR|PACKING_PUCT_TREE_CALL|PACKING_PUCT_TREE_CALL_SOURCE|RUNTIME_ASSET_SOURCE)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "NEXT=R46_R12_R6_RECONSTRUCT_EXACT_STATIC_GEOMETRY_AND_RETRY_EPHEMERAL_NATIVE_BACKUP"
  else
    echo "NEXT=R46_R12_R5_R1_REVIEW_STATIC_GEOMETRY_BUILDER_OR_RUNTIME_ASSET_GAP"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R5_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
