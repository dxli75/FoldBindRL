#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R5_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_static_geometry_resolver_api_${STAMP}"
REPORT="$OUT/r46_r12_r5_r1_resolver_api.json"
DETAILS="$OUT/r46_r12_r5_r1_resolver_api.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R12_R5="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R12_R5_static_geometry_authority_audit_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R12_R5" ] || fail 2 "R46_R12_R5_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R12_R5_STATUS=PASS$' "$LATEST_R12_R5" \
  || fail 2 "R46_R12_R5_NOT_PASS"

R9_RESOLVER="$(
  grep '^RESOLVER=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$R9_RESOLVER" ] || fail 2 "R46_R9_RESOLVER_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$R9_RESOLVER" >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import importlib
import inspect
import json
import pathlib
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
R9_RESOLVER = pathlib.Path(sys.argv[2]).resolve()

sys.path.insert(0, str(P/"src"))
sys.path.insert(0, str(P))

resolver_mod = importlib.import_module(
    "foldbindrl.runtime.static_geometry_resolver"
)

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def src(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

resolver_source_path = P/"src/foldbindrl/runtime/static_geometry_resolver.py"
commit_script = P/"scripts/data/commit_interleaved_native_terminal_backups.py"
search_script = P/"scripts/run/run_gpu3_packing_puct_search.py"

for path in (resolver_source_path, commit_script, search_script):
    if not path.is_file():
        raise RuntimeError(f"required source missing: {path}")

resolver_source = src(resolver_source_path)
commit_source = src(commit_script)
search_source = src(search_script)

# 1) Enumerate importable resolver classes with a resolve() method.
resolver_classes = []
for name, obj in vars(resolver_mod).items():
    if not inspect.isclass(obj):
        continue
    if getattr(obj, "__module__", None) != resolver_mod.__name__:
        continue
    resolve = getattr(obj, "resolve", None)
    if not callable(resolve):
        continue
    try:
        class_sig = str(inspect.signature(obj))
    except Exception:
        class_sig = None
    try:
        resolve_sig = str(inspect.signature(resolve))
    except Exception:
        resolve_sig = None
    try:
        class_source = inspect.getsource(obj)
    except Exception as exc:
        class_source = f"<unavailable:{type(exc).__name__}:{exc}>"
    resolver_classes.append({
        "name": name,
        "class_signature": class_sig,
        "resolve_signature": resolve_sig,
        "source": class_source,
    })

# 2) Extract exact imports and resolver constructor calls from production scripts.
def inspect_script(path: pathlib.Path, text: str):
    tree = ast.parse(text)
    imports = []
    calls = []
    assigns = []

    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            if node.module and "static_geometry_resolver" in node.module:
                imports.append({
                    "line": node.lineno,
                    "module": node.module,
                    "names": [
                        {
                            "name": a.name,
                            "asname": a.asname,
                        }
                        for a in node.names
                    ],
                    "source": ast.get_source_segment(text, node) or ast.unparse(node),
                })
        elif isinstance(node, ast.Call):
            try:
                call_src = ast.get_source_segment(text, node) or ast.unparse(node)
            except Exception:
                call_src = ""
            low = call_src.lower()
            if (
                "staticgeometry" in low
                or "static_geometry" in low
                or "resolver.resolve(" in low
            ):
                calls.append({
                    "line": getattr(node, "lineno", None),
                    "function": ast.unparse(node.func),
                    "args": [ast.unparse(a) for a in node.args],
                    "keywords": {
                        kw.arg: ast.unparse(kw.value)
                        for kw in node.keywords
                        if kw.arg is not None
                    },
                    "source": call_src,
                })
        elif isinstance(node, ast.Assign):
            try:
                assign_src = ast.get_source_segment(text, node) or ast.unparse(node)
            except Exception:
                assign_src = ""
            if "resolver" in assign_src.lower() and (
                "geometry" in assign_src.lower()
                or "static" in assign_src.lower()
            ):
                assigns.append({
                    "line": node.lineno,
                    "source": assign_src,
                })

    return {
        "path": str(path.relative_to(P)),
        "sha256": sha(path),
        "imports": imports,
        "calls": calls,
        "assignments": assigns,
    }

commit_info = inspect_script(commit_script, commit_source)
search_info = inspect_script(search_script, search_source)

# 3) Identify the exact imported resolver class actually instantiated.
imported_names = set()
for info in (commit_info, search_info):
    for imp in info["imports"]:
        for row in imp["names"]:
            imported_names.add(row["asname"] or row["name"])

constructor_calls = []
for info in (commit_info, search_info):
    for call in info["calls"]:
        fn = call["function"]
        if fn in imported_names:
            constructor_calls.append({
                "script": info["path"],
                **call,
            })

# Candidate is exact if both production scripts use the same class.
constructor_functions = sorted({
    row["function"] for row in constructor_calls
})
resolver_class_ready = (
    len(constructor_functions) == 1
    and any(c["name"] == constructor_functions[0] for c in resolver_classes)
)
selected_class_name = (
    constructor_functions[0] if resolver_class_ready else None
)
selected_class = next(
    (c for c in resolver_classes if c["name"] == selected_class_name),
    None,
)

# 4) Check that constructor keyword values can be sourced from R9 resolver.
r9 = json.loads(R9_RESOLVER.read_text(encoding="utf-8"))
available_r9_keys = set(r9)

# Map common argparse field names to R9 resolver artifact keys.
argparse_to_resolver = {
    "field_artifact": "field_artifact",
    "scaffold_root": "scaffold_root",
    "receptor": "receptor",
    "receptor_path": "receptor",
    "geometry_audit": "geometry_audit",
    "geometry_audit_artifact": "geometry_audit",
    "context_artifact": "context_artifact",
    "verified_context_artifact": "verified_context_artifact",
    "rotamer_index_artifact": "rotamer_index_artifact",
}

required_constructor_keywords = set()
constructor_keyword_sources = []
for row in constructor_calls:
    for kw, expr in row["keywords"].items():
        required_constructor_keywords.add(kw)
        resolver_key = None
        for arg_name, r9_key in argparse_to_resolver.items():
            if f"args.{arg_name}" in expr:
                resolver_key = r9_key
                break
        constructor_keyword_sources.append({
            "script": row["script"],
            "constructor": row["function"],
            "keyword": kw,
            "expression": expr,
            "r9_resolver_key": resolver_key,
            "r9_key_present": (
                resolver_key in available_r9_keys
                if resolver_key is not None else None
            ),
        })

unresolved_keyword_sources = [
    row for row in constructor_keyword_sources
    if row["r9_resolver_key"] is None
]
missing_r9_keys = sorted({
    row["r9_resolver_key"]
    for row in constructor_keyword_sources
    if row["r9_resolver_key"] is not None
    and not row["r9_key_present"]
})

# 5) Exact resolve() calls used in production.
resolve_calls = []
for info in (commit_info, search_info):
    for call in info["calls"]:
        if call["function"].endswith(".resolve"):
            resolve_calls.append({
                "script": info["path"],
                **call,
            })

resolve_context_ready = any(
    any("context_id" in arg for arg in row["args"])
    for row in resolve_calls
)

ready = (
    resolver_class_ready
    and selected_class is not None
    and bool(constructor_calls)
    and not missing_r9_keys
    and not unresolved_keyword_sources
    and resolve_context_ready
)

result = {
    "contract":
        "r46-r12-r5-r1-exact-static-geometry-resolver-api-audit-v1",
    "audit_mode": "READ_ONLY",
    "resolver_source_path": str(resolver_source_path.relative_to(P)),
    "resolver_source_sha256": sha(resolver_source_path),
    "resolver_classes": resolver_classes,
    "commit_script": commit_info,
    "search_script": search_info,
    "constructor_calls": constructor_calls,
    "constructor_functions": constructor_functions,
    "resolver_class_ready": resolver_class_ready,
    "selected_resolver_class": selected_class,
    "constructor_keyword_sources": constructor_keyword_sources,
    "unresolved_constructor_keyword_sources": unresolved_keyword_sources,
    "missing_r9_resolver_keys": missing_r9_keys,
    "resolve_calls": resolve_calls,
    "resolve_context_ready": resolve_context_ready,
    "r46_r12_r6_exact_resolver_construction_ready": ready,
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
    "RESOLVER_CLASS_READY="
    + str(bool(d["resolver_class_ready"])).lower()
)
print(
    "SELECTED_RESOLVER_CLASS="
    + str(
        None if d["selected_resolver_class"] is None
        else d["selected_resolver_class"]["name"]
    )
)
if d["selected_resolver_class"] is not None:
    print(
        "SELECTED_RESOLVER_CLASS_SIGNATURE="
        + str(d["selected_resolver_class"]["class_signature"])
    )
    print(
        "SELECTED_RESOLVER_RESOLVE_SIGNATURE="
        + str(d["selected_resolver_class"]["resolve_signature"])
    )

print(
    "MISSING_R9_RESOLVER_KEYS="
    + ",".join(d["missing_r9_resolver_keys"])
)
print(
    "UNRESOLVED_CONSTRUCTOR_KEYWORD_COUNT="
    + str(len(d["unresolved_constructor_keyword_sources"]))
)
print(
    "RESOLVE_CONTEXT_READY="
    + str(bool(d["resolve_context_ready"])).lower()
)
print(
    "R46_R12_R6_EXACT_RESOLVER_CONSTRUCTION_READY="
    + str(bool(d["r46_r12_r6_exact_resolver_construction_ready"])).lower()
)

for row in d["constructor_calls"]:
    print(
        "RESOLVER_CONSTRUCTOR_CALL "
        f"script={row['script']} "
        f"line={row['line']} "
        f"function={row['function']} "
        f"keywords={json.dumps(row['keywords'],sort_keys=True,separators=(',',':'))}"
    )

for row in d["constructor_keyword_sources"]:
    print(
        "RESOLVER_CONSTRUCTOR_BINDING "
        f"script={row['script']} "
        f"keyword={row['keyword']} "
        f"expression={row['expression']} "
        f"r9_resolver_key={row['r9_resolver_key']} "
        f"r9_key_present={row['r9_key_present']}"
    )

for row in d["resolve_calls"]:
    print(
        "RESOLVER_RESOLVE_CALL "
        f"script={row['script']} "
        f"line={row['line']} "
        f"function={row['function']} "
        f"args={json.dumps(row['args'],separators=(',',':'))}"
    )

for row in d["commit_script"]["imports"] + d["search_script"]["imports"]:
    print(
        "RESOLVER_IMPORT "
        f"module={row['module']} "
        f"names={json.dumps(row['names'],sort_keys=True,separators=(',',':'))}"
    )
PY

READY="$(
  grep '^R46_R12_R6_EXACT_RESOLVER_CONSTRUCTION_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R12_R5_R1_EXACT_STATIC_GEOMETRY_RESOLVER_API_AUDITED_READ_ONLY"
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
'^(RESOLVER_CLASS_READY|SELECTED_RESOLVER_CLASS|SELECTED_RESOLVER_CLASS_SIGNATURE|SELECTED_RESOLVER_RESOLVE_SIGNATURE|MISSING_R9_RESOLVER_KEYS|UNRESOLVED_CONSTRUCTOR_KEYWORD_COUNT|RESOLVE_CONTEXT_READY|R46_R12_R6_EXACT_RESOLVER_CONSTRUCTION_READY|RESOLVER_CONSTRUCTOR_CALL|RESOLVER_CONSTRUCTOR_BINDING|RESOLVER_RESOLVE_CALL|RESOLVER_IMPORT)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "NEXT=R46_R12_R6_RECONSTRUCT_STATIC_GEOMETRY_WITH_PRODUCTION_RESOLVER_AND_RETRY_SINGLE_EPHEMERAL_NATIVE_BACKUP"
  else
    echo "NEXT=R46_R12_R5_R2_CLOSE_REMAINING_RESOLVER_CONSTRUCTION_GAP"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R5_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
