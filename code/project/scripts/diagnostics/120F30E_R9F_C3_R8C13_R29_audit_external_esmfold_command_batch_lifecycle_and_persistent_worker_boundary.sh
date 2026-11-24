#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"

STAGE="120F30E_R9F_C3_R8C13_R29"
TMP_ROOT="/tmp/a_x"

R28_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams.json"
R28_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R28_audit_direct_esmfold_function_source_slices_and_injection_seams.sh"
R28_SCRIPT_SHA="8700498ec8a595f8ab9dfd98a7f19e5c20b0d1fccd2750f81a4c75958e274eb3"

R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"
ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

REPORT="${TMP_ROOT}/${STAGE}_external_esmfold_batch_and_worker_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_external_esmfold_batch_and_worker_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_external_esmfold_batch_and_worker_boundary.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_external_esmfold_batch_and_worker_boundary_excerpts.txt"

mkdir -p "$TMP_ROOT"
: >"$LOG"
: >"$EXCERPTS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "EXCERPTS=${EXCERPTS}"
  exit "$rc"
}

for p in "$R28_REPORT" "$R28_SCRIPT" "$R24_REPORT" "$ADAPTER"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"
[ -f "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_MISSING:$ESMFOLD_BIN"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R28_REPORT" "$R28_SCRIPT" "$R28_SCRIPT_SHA" \
  "$R24_REPORT" "$ADAPTER" "$ADAPTER_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import shlex
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r28_report_s, r28_script_s, r28_script_sha,
    r24_report_s, adapter_s, adapter_sha,
    esmfold_python_s, esmfold_bin_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R28_REPORT = Path(r28_report_s).resolve()
R28_SCRIPT = Path(r28_script_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

SUBPROCESS_NAMES = {
    "subprocess.run",
    "subprocess.Popen",
    "subprocess.check_call",
    "subprocess.check_output",
    "asyncio.create_subprocess_exec",
    "asyncio.create_subprocess_shell",
    "os.system",
    "os.popen",
}

ESMFOLD_TOKENS = ("esmfold", "esm_fold", "esm-fold")

MODEL_CONSTRUCTOR_TOKENS = (
    "esmfold_v1",
    "esmforproteinfolding.from_pretrained",
    "from_pretrained",
)

PREDICT_METHODS = {
    "infer_pdb",
    "infer_pdbs",
    "infer",
    "predict",
    "fold",
    "forward",
}

MODEL_SETUP_METHODS = {
    "eval",
    "to",
    "cuda",
    "half",
    "float",
    "set_chunk_size",
}

FORBIDDEN_BROAD_KILL = (
    "pkill",
    "killall",
    "fuser -k",
    "kill -9",
    "taskkill",
)

NETWORK_TOKENS = (
    "http://",
    "https://",
    "download",
    "wget",
    "curl",
)

class AuditError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise AuditError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    obj = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(obj, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return obj

def callable_name(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts = []
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        return (ast.get_source_segment(text, node) or "").strip()
    except Exception:
        return ""

def parent_map(tree: ast.AST) -> dict[int, ast.AST]:
    out = {}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[id(child)] = parent
    return out

def enclosing_function(node: ast.AST, parents: dict[int, ast.AST]) -> str | None:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur.name
        cur = parents.get(id(cur))
    return None

def loop_ancestors(node: ast.AST, parents: dict[int, ast.AST]) -> list[dict[str, Any]]:
    out = []
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.For, ast.AsyncFor, ast.While)):
            out.append({
                "kind": type(cur).__name__,
                "line": int(getattr(cur, "lineno", 0) or 0),
            })
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            break
        cur = parents.get(id(cur))
    return out

def import_aliases(tree: ast.Module) -> dict[str, str]:
    out = {}
    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                out[alias.asname or alias.name] = alias.name
        elif isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                out[alias.asname or alias.name] = f"{node.module}.{alias.name}"
    return out

def normalize_name(name: str, aliases: dict[str, str]) -> str:
    if not name:
        return ""
    parts = name.split(".")
    root = parts[0]
    if root not in aliases:
        return name
    mapped = aliases[root]
    return mapped if len(parts) == 1 else mapped + "." + ".".join(parts[1:])

def expr_symbolic(node: ast.AST, env: dict[str, str], depth: int = 0) -> str:
    if depth > 6:
        return "<DEPTH_LIMIT>"
    if isinstance(node, ast.Constant):
        return repr(node.value)
    if isinstance(node, ast.Name):
        return env.get(node.id, node.id)
    if isinstance(node, ast.Attribute):
        return callable_name(node)
    if isinstance(node, ast.List):
        return "[" + ", ".join(expr_symbolic(x, env, depth + 1) for x in node.elts) + "]"
    if isinstance(node, ast.Tuple):
        return "(" + ", ".join(expr_symbolic(x, env, depth + 1) for x in node.elts) + ")"
    if isinstance(node, ast.Dict):
        parts = []
        for k, v in zip(node.keys, node.values):
            parts.append(f"{expr_symbolic(k, env, depth+1)}:{expr_symbolic(v, env, depth+1)}")
        return "{" + ", ".join(parts) + "}"
    if isinstance(node, ast.JoinedStr):
        parts = []
        for item in node.values:
            if isinstance(item, ast.Constant):
                parts.append(str(item.value))
            elif isinstance(item, ast.FormattedValue):
                parts.append("{" + expr_symbolic(item.value, env, depth + 1) + "}")
        return "f'" + "".join(parts) + "'"
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        return expr_symbolic(node.left, env, depth + 1) + " + " + expr_symbolic(node.right, env, depth + 1)
    if isinstance(node, ast.Call):
        name = callable_name(node.func)
        args = ", ".join(expr_symbolic(arg, env, depth + 1) for arg in node.args)
        kws = ", ".join(
            f"{kw.arg}={expr_symbolic(kw.value, env, depth+1)}"
            for kw in node.keywords if kw.arg
        )
        joined = ", ".join(x for x in (args, kws) if x)
        return f"{name}({joined})"
    if isinstance(node, ast.Subscript):
        return f"{expr_symbolic(node.value, env, depth+1)}[{expr_symbolic(node.slice, env, depth+1)}]"
    return type(node).__name__

def local_env(fn: ast.FunctionDef | ast.AsyncFunctionDef) -> dict[str, str]:
    env = {}
    assigns = sorted(
        [n for n in ast.walk(fn) if isinstance(n, (ast.Assign, ast.AnnAssign))],
        key=lambda n: int(getattr(n, "lineno", 0)),
    )
    for node in assigns:
        if isinstance(node, ast.Assign):
            if len(node.targets) != 1 or not isinstance(node.targets[0], ast.Name):
                continue
            target = node.targets[0].id
            value = node.value
        else:
            if not isinstance(node.target, ast.Name) or node.value is None:
                continue
            target = node.target.id
            value = node.value
        env[target] = expr_symbolic(value, env)
    return env

def find_function(tree: ast.Module, name: str | None):
    if not name:
        return None
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name:
            return node
    return None

def extract_project_subprocess_calls(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)
    aliases = import_aliases(tree)
    out = []

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        raw = callable_name(node.func)
        norm = normalize_name(raw, aliases)
        if raw not in SUBPROCESS_NAMES and norm not in SUBPROCESS_NAMES:
            continue

        fn_name = enclosing_function(node, parents)
        fn = find_function(tree, fn_name)
        env = local_env(fn) if fn is not None else {}

        symbolic_args = [expr_symbolic(arg, env) for arg in node.args]
        symbolic_kwargs = {
            kw.arg: expr_symbolic(kw.value, env)
            for kw in node.keywords if kw.arg
        }
        combined = " ".join(symbolic_args) + " " + " ".join(symbolic_kwargs.values())
        low = combined.lower()

        out.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "function": fn_name,
            "line": int(node.lineno),
            "raw_name": raw,
            "normalized_name": norm,
            "symbolic_args": symbolic_args,
            "symbolic_kwargs": symbolic_kwargs,
            "loop_ancestors": loop_ancestors(node, parents),
            "esmfold_related": any(tok in low or tok in source_segment(text, node).lower() for tok in ESMFOLD_TOKENS),
            "text": source_segment(text, node)[:2600],
        })
    return out

def locate_console_entry_script(bin_path: Path) -> dict[str, Any]:
    raw_path = bin_path
    resolved = bin_path.resolve()
    text = resolved.read_text(encoding="utf-8", errors="ignore")
    lines = text.splitlines()
    shebang = lines[0].strip() if lines else ""

    try:
        tree = ast.parse(text)
    except SyntaxError:
        return {
            "raw_path": str(raw_path),
            "resolved_path": str(resolved),
            "sha256": sha256_file(resolved),
            "shebang": shebang,
            "python_parseable": False,
            "imports": [],
            "main_calls": [],
            "text_head": "\n".join(lines[:80]),
        }

    imports = []
    main_calls = []
    aliases = import_aliases(tree)

    for node in tree.body:
        if isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                imports.append({
                    "module": node.module,
                    "symbol": alias.name,
                    "local": alias.asname or alias.name,
                })
        elif isinstance(node, ast.Import):
            for alias in node.names:
                imports.append({
                    "module": alias.name,
                    "symbol": None,
                    "local": alias.asname or alias.name,
                })

    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            raw = callable_name(node.func)
            main_calls.append({
                "line": int(node.lineno),
                "raw_name": raw,
                "normalized_name": normalize_name(raw, aliases),
                "text": source_segment(text, node)[:1200],
            })

    return {
        "raw_path": str(raw_path),
        "resolved_path": str(resolved),
        "sha256": sha256_file(resolved),
        "shebang": shebang,
        "python_parseable": True,
        "imports": imports,
        "main_calls": main_calls,
        "text_head": "\n".join(lines[:120]),
    }

def site_package_roots(env_python: Path) -> list[Path]:
    env_root = env_python.parent.parent
    lib = env_root / "lib"
    roots = []
    if lib.exists():
        for pyver in sorted(lib.glob("python*")):
            sp = pyver / "site-packages"
            if sp.is_dir():
                roots.append(sp.resolve())
    return roots

def resolve_external_module(module: str, roots: list[Path]) -> Path | None:
    parts = module.split(".")
    for root in roots:
        py = root.joinpath(*parts).with_suffix(".py")
        if py.is_file():
            return py.resolve()
        init = root.joinpath(*parts, "__init__.py")
        if init.is_file():
            return init.resolve()
    return None

def external_module_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return {
            "path": str(path),
            "sha256": sha256_file(path),
            "python_parseable": False,
            "text_head": "\n".join(text.splitlines()[:160]),
        }

    parents = parent_map(tree)
    aliases = import_aliases(tree)

    constructors = []
    predict_calls = []
    loops = []
    parser_args = []
    subprocess_calls = []
    network_hits = []
    broad_kill_hits = []
    functions = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [
                    a.arg for a in (
                        list(node.args.posonlyargs)
                        + list(node.args.args)
                        + list(node.args.kwonlyargs)
                    )
                ],
            })

        elif isinstance(node, (ast.For, ast.AsyncFor, ast.While)):
            loops.append({
                "kind": type(node).__name__,
                "line": int(getattr(node, "lineno", 0) or 0),
                "function": enclosing_function(node, parents),
                "target": source_segment(text, getattr(node, "target", None))[:500],
                "iter_or_test": source_segment(
                    text,
                    getattr(node, "iter", getattr(node, "test", None)),
                )[:1200],
            })

        if isinstance(node, ast.Call):
            raw = callable_name(node.func)
            norm = normalize_name(raw, aliases)
            call_text = source_segment(text, node)
            low = f"{raw} {norm} {call_text}".lower()

            if any(tok in low for tok in MODEL_CONSTRUCTOR_TOKENS):
                constructors.append({
                    "line": int(node.lineno),
                    "function": enclosing_function(node, parents),
                    "raw_name": raw,
                    "normalized_name": norm,
                    "loop_ancestors": loop_ancestors(node, parents),
                    "text": call_text[:2200],
                })

            method = raw.split(".")[-1] if raw else ""
            if method in PREDICT_METHODS:
                predict_calls.append({
                    "line": int(node.lineno),
                    "function": enclosing_function(node, parents),
                    "raw_name": raw,
                    "normalized_name": norm,
                    "loop_ancestors": loop_ancestors(node, parents),
                    "text": call_text[:2200],
                })

            if raw in SUBPROCESS_NAMES or norm in SUBPROCESS_NAMES:
                subprocess_calls.append({
                    "line": int(node.lineno),
                    "function": enclosing_function(node, parents),
                    "raw_name": raw,
                    "normalized_name": norm,
                    "text": call_text[:2200],
                })

            if raw.endswith("add_argument"):
                strings = [
                    x.value for x in node.args
                    if isinstance(x, ast.Constant) and isinstance(x.value, str)
                ]
                parser_args.append({
                    "line": int(node.lineno),
                    "options": strings,
                    "text": call_text[:1800],
                })

            if any(tok in low for tok in FORBIDDEN_BROAD_KILL):
                broad_kill_hits.append({
                    "line": int(node.lineno),
                    "function": enclosing_function(node, parents),
                    "text": call_text[:1800],
                })

            if any(tok in low for tok in NETWORK_TOKENS):
                network_hits.append({
                    "line": int(node.lineno),
                    "function": enclosing_function(node, parents),
                    "text": call_text[:1800],
                })

    # Load-once per process / predict-many inference:
    constructor_functions = {x["function"] for x in constructors}
    predict_functions = {x["function"] for x in predict_calls}
    shared_functions = sorted(
        f for f in (constructor_functions & predict_functions) if f
    )

    constructor_outside_loop = [
        x for x in constructors if not x["loop_ancestors"]
    ]
    predict_inside_loop = [
        x for x in predict_calls if x["loop_ancestors"]
    ]

    batch_load_once_pattern = bool(
        constructor_outside_loop
        and predict_inside_loop
        and any(
            c["function"] == p["function"]
            for c in constructor_outside_loop
            for p in predict_inside_loop
        )
    )

    return {
        "path": str(path),
        "sha256": sha256_file(path),
        "python_parseable": True,
        "functions": functions,
        "constructors": constructors,
        "predict_calls": predict_calls,
        "loops": loops,
        "parser_args": parser_args,
        "subprocess_calls": subprocess_calls,
        "broad_kill_hits": broad_kill_hits,
        "network_hits": network_hits,
        "shared_constructor_predict_functions": shared_functions,
        "constructor_outside_loop_count": len(constructor_outside_loop),
        "predict_inside_loop_count": len(predict_inside_loop),
        "batch_load_once_pattern": batch_load_once_pattern,
    }

def follow_entry_imports(
    entry: dict[str, Any],
    roots: list[Path],
    max_depth: int = 3,
) -> list[dict[str, Any]]:
    seeds = []
    for imp in entry.get("imports", []):
        module = imp.get("module")
        if not isinstance(module, str):
            continue
        if module.startswith(("esm", "fair_esm", "transformers")):
            p = resolve_external_module(module, roots)
            if p is not None:
                seeds.append((p, 0))

    seen = set()
    queue = list(seeds)
    out = []

    while queue:
        path, depth = queue.pop(0)
        if path in seen or depth > max_depth:
            continue
        seen.add(path)

        prof = external_module_profile(path)
        prof["depth"] = depth
        out.append(prof)

        if not prof.get("python_parseable"):
            continue

        # Follow imports only from ESMFold-related modules or modules with
        # constructor/predict evidence.
        text = path.read_text(encoding="utf-8", errors="ignore")
        low = text.lower()
        relevant = bool(
            prof.get("constructors")
            or prof.get("predict_calls")
            or any(tok in low for tok in ESMFOLD_TOKENS)
        )
        if not relevant:
            continue

        try:
            tree = ast.parse(text)
        except SyntaxError:
            continue

        for node in tree.body:
            module = None
            if isinstance(node, ast.ImportFrom) and node.module:
                module = node.module
            elif isinstance(node, ast.Import) and node.names:
                for alias in node.names:
                    if alias.name.startswith(("esm", "fair_esm")):
                        p = resolve_external_module(alias.name, roots)
                        if p is not None:
                            queue.append((p, depth + 1))
                continue
            if module and module.startswith(("esm", "fair_esm")):
                p = resolve_external_module(module, roots)
                if p is not None:
                    queue.append((p, depth + 1))

    return out

def test_matches_for_project_paths(paths: list[str]) -> list[dict[str, Any]]:
    needles = {Path(p).stem for p in paths}
    out = []
    root = PROJECT / "tests"
    if not root.exists():
        return out
    for path in root.rglob("*.py"):
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        matched = sorted(n for n in needles if n and n in text)
        if not matched:
            continue
        assertions = [
            line.strip()
            for line in text.splitlines()
            if line.strip().startswith("assert ")
            or "pytest.raises" in line
        ]
        out.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "matched": matched,
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:30],
        })
    return out

# ------------------------------------------------------------------
# 1. Exact frozen prerequisites.
# ------------------------------------------------------------------
require_sha(R28_SCRIPT, r28_script_sha, "R28_SCRIPT")
require_sha(ADAPTER, adapter_sha, "R24_ADAPTER")

r28 = load_json(R28_REPORT)
r24 = load_json(R24_REPORT)

if r28.get("status") != "PASS":
    raise AuditError("R28_NOT_PASS")
if r28.get("execution_mode") != "EXTERNAL_ESMFOLD_COMMAND_RESOLVED_BY_SYMBOLIC_COMMAND_FLOW":
    raise AuditError(
        f"R28_EXECUTION_MODE_DIFFERS:{r28.get('execution_mode')}"
    )
if r28.get("esmfold_symbolic_command_count", 0) < 1:
    raise AuditError("R28_NO_ESMFOLD_SYMBOLIC_COMMAND")
if r28.get("source_change_ready_for_next_binding_stage") is not True:
    raise AuditError("R28_NEXT_BINDING_STAGE_NOT_READY")
if r24.get("status") != "PASS":
    raise AuditError("R24_NOT_PASS")
if r24.get("referenced_core_unchanged") is not True:
    raise AuditError("R24_REFERENCED_CORE_CHANGED")
if r24.get("adapter_sha256") != adapter_sha:
    raise AuditError("R24_ADAPTER_SHA_DIFFERS")

core_before = r24.get("referenced_core_before")
if not isinstance(core_before, dict):
    raise AuditError("R24_REFERENCED_CORE_BEFORE_MISSING")
for rel, expected in core_before.items():
    path = PROJECT / rel
    if not path.is_file():
        raise AuditError(f"R24_CORE_PATH_MISSING:{rel}")
    require_sha(path, expected, f"R24_CORE:{rel}")

# ------------------------------------------------------------------
# 2. Re-audit exact R28 source paths for subprocess lifecycle.
# ------------------------------------------------------------------
project_paths = []
for rel in r28.get("resolved_source_paths") or []:
    if not isinstance(rel, str):
        continue
    path = PROJECT / rel
    if path.is_file() and path.suffix == ".py":
        project_paths.append(path.resolve())

project_subprocess = []
for path in project_paths:
    project_subprocess.extend(extract_project_subprocess_calls(path))

esmfold_project_subprocess = [
    rec for rec in project_subprocess if rec["esmfold_related"]
]

# Distinguish process invocation per candidate loop vs per batch/call.
per_candidate_or_loop_spawn = [
    rec for rec in esmfold_project_subprocess if rec["loop_ancestors"]
]
batch_or_function_spawn = [
    rec for rec in esmfold_project_subprocess if not rec["loop_ancestors"]
]

# ------------------------------------------------------------------
# 3. Resolve installed esm-fold console script without executing it.
# ------------------------------------------------------------------
entry = locate_console_entry_script(ESMFOLD_BIN)
roots = site_package_roots(ESMFOLD_PYTHON)
external_profiles = follow_entry_imports(entry, roots, max_depth=4)

# Directly search likely esm/scripts/fold.py if console wrapper is too generic.
for root in roots:
    for candidate_rel in (
        Path("esm/scripts/fold.py"),
        Path("esm/scripts/esmfold.py"),
        Path("esm/esmfold/v1/misc.py"),
        Path("esm/pretrained.py"),
    ):
        candidate = root / candidate_rel
        if candidate.is_file():
            resolved = candidate.resolve()
            if not any(Path(p["path"]).resolve() == resolved for p in external_profiles):
                prof = external_module_profile(resolved)
                prof["depth"] = 99
                external_profiles.append(prof)

constructor_records = []
predict_records = []
batch_load_once_records = []
cli_parser_options = []
external_subprocess = []
external_broad_kill = []
external_network_hits = []

for prof in external_profiles:
    if not prof.get("python_parseable"):
        continue
    for rec in prof.get("constructors", []):
        constructor_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        })
    for rec in prof.get("predict_calls", []):
        predict_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        })
    if prof.get("batch_load_once_pattern"):
        batch_load_once_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            "shared_functions": prof.get("shared_constructor_predict_functions"),
            "constructor_outside_loop_count":
                prof.get("constructor_outside_loop_count"),
            "predict_inside_loop_count":
                prof.get("predict_inside_loop_count"),
        })
    cli_parser_options.extend(
        {
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        }
        for rec in prof.get("parser_args", [])
    )
    external_subprocess.extend(
        {
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        }
        for rec in prof.get("subprocess_calls", [])
    )
    external_broad_kill.extend(
        {
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        }
        for rec in prof.get("broad_kill_hits", [])
    )
    external_network_hits.extend(
        {
            "path": prof["path"],
            "sha256": prof["sha256"],
            **rec,
        }
        for rec in prof.get("network_hits", [])
    )

# ------------------------------------------------------------------
# 4. Determine CLI batch semantics.
# ------------------------------------------------------------------
batch_input_option_tokens = (
    "fasta",
    "input",
    "sequence",
    "file",
)
output_option_tokens = (
    "output",
    "out",
    "pdb",
)

batch_cli_option_evidence = [
    rec for rec in cli_parser_options
    if any(
        any(tok in opt.lower() for tok in batch_input_option_tokens)
        for opt in rec.get("options", [])
    )
]
output_cli_option_evidence = [
    rec for rec in cli_parser_options
    if any(
        any(tok in opt.lower() for tok in output_option_tokens)
        for opt in rec.get("options", [])
    )
]

cli_model_constructor_proven = bool(constructor_records)
cli_predict_proven = bool(predict_records)
cli_load_once_per_process_proven = bool(batch_load_once_records)
cli_batch_input_surface_proven = bool(
    batch_cli_option_evidence
    or any(
        "fasta" in json.dumps(rec).lower()
        for rec in external_profiles
    )
)

# External CLI can reuse model only inside one invocation if constructor is
# outside a sequence loop and prediction occurs inside a loop.
cli_multi_sequence_reuse_proven = bool(
    cli_load_once_per_process_proven
    and cli_predict_proven
    and cli_batch_input_surface_proven
)

# Across terminal rounds, project currently starts a new subprocess each time
# the audited terminal ESMFold call is entered. There is no Popen ownership
# handle retained in R28's external path.
project_uses_popen_owned_handle = any(
    rec["normalized_name"] in (
        "subprocess.Popen",
        "asyncio.create_subprocess_exec",
        "asyncio.create_subprocess_shell",
    )
    for rec in esmfold_project_subprocess
)

cross_round_residency_present = bool(
    project_uses_popen_owned_handle
    and not batch_or_function_spawn
)

# ------------------------------------------------------------------
# 5. Static importable worker boundary.
# ------------------------------------------------------------------
# A project-owned persistent worker is feasible if the ESMFold environment's
# Python package source exposes both model construction and prediction
# primitives, even though the current project uses only the CLI.
importable_worker_api_ready = bool(
    cli_model_constructor_proven
    and cli_predict_proven
    and not external_broad_kill
)

# We do not require a stable public function API here; the worker can mirror the
# installed CLI's exact package calls. R30 will freeze the specific constructor,
# setup, predict, input/output contract before any source modification.
worker_protocol_candidate = {
    "worker_script":
        "scripts/workers/esmfold_resident_jsonl_worker.py",
    "client_module":
        "src/foldbindrl/runtime/esmfold_resident_worker_client.py",
    "adapter_module":
        "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py",
    "worker_python": str(ESMFOLD_PYTHON),
    "protocol": "JSONL_STDIN_STDOUT_V1",
    "ownership": {
        "client_starts_one_worker_process": True,
        "client_stores_exact_popen_handle": True,
        "client_terminates_only_owned_worker": True,
        "broad_kill_forbidden": True,
    },
    "lifecycle": {
        "worker_loads_model_once_before_request_loop": True,
        "worker_handles_multiple_terminal_round_requests": True,
        "worker_flushes_one_response_per_request": True,
        "worker_exits_on_explicit_close_or_stdin_eof": True,
    },
    "request_contract_to_freeze_next": [
        "request_id",
        "sequences_or_fasta_records",
        "output_directory_or_artifact_root",
        "chunk_size_or_model_runtime_options_if_required",
    ],
    "response_contract_to_freeze_next": [
        "request_id",
        "status",
        "structure_artifacts",
        "per_sequence_errors",
    ],
}

# Generic R24 ownership shell remains useful, but its "backend" becomes the
# owned resident worker client rather than an in-process model object.
r24_adapter_reusable_with_worker_client = True
r24_adapter_semantic_update_required = False

# ------------------------------------------------------------------
# 6. Relevant tests and historical batch usage.
# ------------------------------------------------------------------
tests = test_matches_for_project_paths(
    [rec["path"] for rec in esmfold_project_subprocess]
)

history = []
for root in (PROJECT / "scripts", PROJECT / "tests", PROJECT / "docs"):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in (".py", ".sh", ".md", ".txt"):
            continue
        try:
            if path.stat().st_size > 2_000_000:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        low = text.lower()
        if not any(tok in low for tok in ESMFOLD_TOKENS):
            continue
        if not any(tok in low for tok in ("batch", "resident", "worker", "run-scoped", "run_scoped")):
            continue
        history.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "has_batch": "batch" in low,
            "has_resident": "resident" in low,
            "has_worker": "worker" in low,
            "has_cleanup": any(tok in low for tok in ("cleanup", "terminate", "shutdown", "finally", "trap ")),
        })

# ------------------------------------------------------------------
# 7. Decision.
# ------------------------------------------------------------------
blockers = []
if not esmfold_project_subprocess:
    blockers.append("PROJECT_ESMFOLD_SUBPROCESS_CALL_NOT_REPRODUCED")
if not cli_model_constructor_proven:
    blockers.append("INSTALLED_ESMFOLD_MODEL_CONSTRUCTOR_NOT_PROVEN")
if not cli_predict_proven:
    blockers.append("INSTALLED_ESMFOLD_PREDICT_CALL_NOT_PROVEN")
if external_broad_kill:
    blockers.append("EXTERNAL_ESMFOLD_PACKAGE_HAS_BROAD_KILL_SURFACE")

if importable_worker_api_ready and not blockers:
    classification = (
        "EXTERNAL_ESMFOLD_CLI_PATH_CONFIRMED_INSTALLED_PACKAGE_EXPOSES_STATIC_"
        "MODEL_CONSTRUCTION_AND_PREDICTION_PRIMITIVES_READY_FOR_EXACT_"
        "PERSISTENT_OWNED_JSONL_WORKER_PROTOCOL_FREEZE_BEFORE_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R30_AUDIT_AND_FREEZE_EXACT_ESMFOLD_RESIDENT_"
        "WORKER_MODEL_LOAD_PREDICT_REQUEST_RESPONSE_CONTRACT"
    )
    source_change_ready = False
else:
    classification = (
        "EXTERNAL_ESMFOLD_CLI_PATH_CONFIRMED_BUT_INSTALLED_PACKAGE_STATIC_"
        "WORKER_API_BOUNDARY_INCOMPLETE_REQUIRES_FOCUSED_PACKAGE_SOURCE_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R30_AUDIT_ESMFOLD_PACKAGE_MODEL_LOAD_OR_"
        "PREDICT_GAPS"
    )
    source_change_ready = False

# R29 is intentionally read-only and never authorizes production execution.
production_execution_allowed = False

# ------------------------------------------------------------------
# 8. Reports.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## PROJECT ESMFOLD SUBPROCESS CALLS ########\n"
    + json.dumps(esmfold_project_subprocess, indent=2, sort_keys=True, default=str)
    + "\n\n######## CONSOLE ENTRY SCRIPT ########\n"
    + json.dumps(entry, indent=2, sort_keys=True, default=str)
    + "\n\n######## SITE-PACKAGE ROOTS ########\n"
    + json.dumps([str(x) for x in roots], indent=2)
    + "\n\n######## EXTERNAL PACKAGE PROFILES ########\n"
    + json.dumps(external_profiles, indent=2, sort_keys=True, default=str)
    + "\n\n######## MODEL CONSTRUCTORS ########\n"
    + json.dumps(constructor_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## PREDICT CALLS ########\n"
    + json.dumps(predict_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## BATCH LOAD-ONCE PATTERNS ########\n"
    + json.dumps(batch_load_once_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## CLI PARSER OPTIONS ########\n"
    + json.dumps(cli_parser_options, indent=2, sort_keys=True, default=str)
    + "\n\n######## HISTORICAL PROJECT USAGE ########\n"
    + json.dumps(history, indent=2, sort_keys=True)
    + "\n\n######## WORKER PROTOCOL CANDIDATE ########\n"
    + json.dumps(worker_protocol_candidate, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R29",
    "status": "PASS",
    "classification": classification,
    "project_esmfold_subprocess_call_count": len(esmfold_project_subprocess),
    "project_per_candidate_or_loop_spawn_count": len(per_candidate_or_loop_spawn),
    "project_batch_or_function_spawn_count": len(batch_or_function_spawn),
    "project_uses_popen_owned_handle": project_uses_popen_owned_handle,
    "cross_round_residency_present": cross_round_residency_present,
    "esmfold_bin": str(ESMFOLD_BIN),
    "esmfold_bin_resolved": entry["resolved_path"],
    "esmfold_bin_sha256": entry["sha256"],
    "esmfold_bin_shebang": entry["shebang"],
    "esmfold_python": str(ESMFOLD_PYTHON),
    "site_package_roots": [str(x) for x in roots],
    "external_package_profile_count": len(external_profiles),
    "cli_model_constructor_count": len(constructor_records),
    "cli_predict_call_count": len(predict_records),
    "cli_model_constructor_proven": cli_model_constructor_proven,
    "cli_predict_proven": cli_predict_proven,
    "cli_load_once_per_process_proven": cli_load_once_per_process_proven,
    "cli_batch_input_surface_proven": cli_batch_input_surface_proven,
    "cli_multi_sequence_reuse_proven": cli_multi_sequence_reuse_proven,
    "external_subprocess_call_count": len(external_subprocess),
    "external_broad_kill_count": len(external_broad_kill),
    "external_network_hit_count": len(external_network_hits),
    "importable_worker_api_ready": importable_worker_api_ready,
    "worker_protocol_candidate": worker_protocol_candidate,
    "r24_adapter_reusable_with_worker_client":
        r24_adapter_reusable_with_worker_client,
    "r24_adapter_semantic_update_required":
        r24_adapter_semantic_update_required,
    "relevant_test_count": len(tests),
    "historical_esmfold_batch_worker_reference_count": len(history),
    "blockers": blockers,
    "source_change_ready": source_change_ready,
    "production_execution_allowed": production_execution_allowed,
    "source_modified": False,
    "adapter_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "esmfold_executed": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"PROJECT_ESMFOLD_SUBPROCESS_CALL_COUNT={len(esmfold_project_subprocess)}",
        f"PROJECT_PER_CANDIDATE_OR_LOOP_SPAWN_COUNT={len(per_candidate_or_loop_spawn)}",
        f"PROJECT_BATCH_OR_FUNCTION_SPAWN_COUNT={len(batch_or_function_spawn)}",
        f"PROJECT_USES_POPEN_OWNED_HANDLE={'true' if project_uses_popen_owned_handle else 'false'}",
        f"CROSS_ROUND_RESIDENCY_PRESENT={'true' if cross_round_residency_present else 'false'}",
        f"ESMFOLD_BIN={ESMFOLD_BIN}",
        f"ESMFOLD_BIN_RESOLVED={entry['resolved_path']}",
        f"ESMFOLD_BIN_SHA256={entry['sha256']}",
        f"ESMFOLD_BIN_SHEBANG={entry['shebang']}",
        f"ESMFOLD_PYTHON={ESMFOLD_PYTHON}",
        f"EXTERNAL_PACKAGE_PROFILE_COUNT={len(external_profiles)}",
        f"CLI_MODEL_CONSTRUCTOR_COUNT={len(constructor_records)}",
        f"CLI_PREDICT_CALL_COUNT={len(predict_records)}",
        f"CLI_MODEL_CONSTRUCTOR_PROVEN={'true' if cli_model_constructor_proven else 'false'}",
        f"CLI_PREDICT_PROVEN={'true' if cli_predict_proven else 'false'}",
        f"CLI_LOAD_ONCE_PER_PROCESS_PROVEN={'true' if cli_load_once_per_process_proven else 'false'}",
        f"CLI_BATCH_INPUT_SURFACE_PROVEN={'true' if cli_batch_input_surface_proven else 'false'}",
        f"CLI_MULTI_SEQUENCE_REUSE_PROVEN={'true' if cli_multi_sequence_reuse_proven else 'false'}",
        f"EXTERNAL_BROAD_KILL_COUNT={len(external_broad_kill)}",
        f"EXTERNAL_NETWORK_HIT_COUNT={len(external_network_hits)}",
        f"IMPORTABLE_WORKER_API_READY={'true' if importable_worker_api_ready else 'false'}",
        "WORKER_PROTOCOL=JSONL_STDIN_STDOUT_V1",
        "WORKER_TARGET=scripts/workers/esmfold_resident_jsonl_worker.py",
        "WORKER_CLIENT_TARGET=src/foldbindrl/runtime/esmfold_resident_worker_client.py",
        f"R24_ADAPTER_REUSABLE_WITH_WORKER_CLIENT={'true' if r24_adapter_reusable_with_worker_client else 'false'}",
        f"R24_ADAPTER_SEMANTIC_UPDATE_REQUIRED={'true' if r24_adapter_semantic_update_required else 'false'}",
        f"RELEVANT_TEST_COUNT={len(tests)}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        "SOURCE_CHANGE_READY=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        "SOURCE_MODIFIED=false",
        "ADAPTER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_EXECUTED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R29 FAILURE ====="
  tail -340 "$LOG"
  fail "$rc" "EXTERNAL_ESMFOLD_BATCH_AND_WORKER_BOUNDARY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PROJECT_ESMFOLD_SUBPROCESS_CALL_COUNT|PROJECT_PER_CANDIDATE_OR_LOOP_SPAWN_COUNT|PROJECT_BATCH_OR_FUNCTION_SPAWN_COUNT|PROJECT_USES_POPEN_OWNED_HANDLE|CROSS_ROUND_RESIDENCY_PRESENT|ESMFOLD_BIN|ESMFOLD_BIN_RESOLVED|ESMFOLD_BIN_SHA256|ESMFOLD_BIN_SHEBANG|ESMFOLD_PYTHON|EXTERNAL_PACKAGE_PROFILE_COUNT|CLI_MODEL_CONSTRUCTOR_COUNT|CLI_PREDICT_CALL_COUNT|CLI_MODEL_CONSTRUCTOR_PROVEN|CLI_PREDICT_PROVEN|CLI_LOAD_ONCE_PER_PROCESS_PROVEN|CLI_BATCH_INPUT_SURFACE_PROVEN|CLI_MULTI_SEQUENCE_REUSE_PROVEN|EXTERNAL_BROAD_KILL_COUNT|EXTERNAL_NETWORK_HIT_COUNT|IMPORTABLE_WORKER_API_READY|WORKER_PROTOCOL|WORKER_TARGET|WORKER_CLIENT_TARGET|R24_ADAPTER_REUSABLE_WITH_WORKER_CLIENT|R24_ADAPTER_SEMANTIC_UPDATE_REQUIRED|RELEVANT_TEST_COUNT|BLOCKERS|SOURCE_CHANGE_READY|PRODUCTION_EXECUTION_ALLOWED|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
