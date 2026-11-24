#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R28"
TMP_ROOT="/tmp/a_x"

R27_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R27_exact_esmfold_source_excerpts.json"
R27_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R27_audit_exact_esmfold_model_construction_and_prediction_source_excerpts.sh"
R27_SCRIPT_SHA="8fdad6315c8055fd6bfb328cf58fc1fbbd66920fceb89eae340694c65acd905e"

R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"
R21_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R21_alternate_safe_terminal_primitive_chain.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

REPORT="${TMP_ROOT}/${STAGE}_direct_function_slices_and_injection_seams.json"
DETAILS="${TMP_ROOT}/${STAGE}_direct_function_slices_and_injection_seams.txt"
LOG="${TMP_ROOT}/${STAGE}_direct_function_slices_and_injection_seams.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_direct_function_slices_and_injection_seams_excerpts.txt"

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

for p in "$R27_REPORT" "$R27_SCRIPT" "$R24_REPORT" "$R21_REPORT" "$ADAPTER"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R27_REPORT" "$R27_SCRIPT" "$R27_SCRIPT_SHA" \
  "$R24_REPORT" "$R21_REPORT" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r27_report_s, r27_script_s, r27_script_sha,
    r24_report_s, r21_report_s,
    adapter_s, adapter_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R27_REPORT = Path(r27_report_s).resolve()
R27_SCRIPT = Path(r27_script_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
R21_REPORT = Path(r21_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

ESM_TOKENS = ("esmfold", "esm_fold", "esm-fold")
INJECTION_ARG_TOKENS = (
    "runner", "predictor", "predict", "inference", "infer",
    "fold", "esmfold", "backend", "worker", "evaluator", "callback",
)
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
MODEL_CONSTRUCTORS = (
    "esm.pretrained.esmfold_v1",
    "pretrained.esmfold_v1",
    "esmfold_v1",
    "esmforproteinfolding.from_pretrained",
    "torch.hub.load",
)
MODEL_PREDICT_METHODS = {
    "infer_pdb", "infer_pdbs", "infer", "predict", "fold", "forward",
}
GENERIC_EXECUTOR_TOKENS = (
    "run_command", "run_cmd", "execute", "executor", "command_runner",
    "subprocess", "shell",
)
FORBIDDEN_RUNTIME = (
    "optimizer.step", ".backward(", "promotion", "promote",
    "registry", "stage17",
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

def module_name(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    if rel.parts and rel.parts[0] == "src":
        return ".".join(rel.with_suffix("").parts[1:])
    return None

def resolve_module(module: str) -> Path | None:
    if not module.startswith("foldbindrl."):
        return None
    rel = Path("src") / Path(*module.split("."))
    py = PROJECT / rel.with_suffix(".py")
    if py.is_file():
        return py.resolve()
    init = PROJECT / rel / "__init__.py"
    if init.is_file():
        return init.resolve()
    return None

def import_map(tree: ast.Module) -> dict[str, dict[str, str | None]]:
    out = {}
    for node in tree.body:
        if isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                out[alias.asname or alias.name] = {
                    "module": node.module,
                    "symbol": alias.name,
                }
        elif isinstance(node, ast.Import):
            for alias in node.names:
                out[alias.asname or alias.name] = {
                    "module": alias.name,
                    "symbol": None,
                }
    return out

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

def enclosing_class(node: ast.AST, parents: dict[int, ast.AST]) -> str | None:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, ast.ClassDef):
            return cur.name
        cur = parents.get(id(cur))
    return None

def target_names(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, ast.Attribute):
        return [callable_name(node)]
    if isinstance(node, (ast.Tuple, ast.List)):
        out = []
        for elt in node.elts:
            out.extend(target_names(elt))
        return out
    return []

def expr_to_symbolic(
    node: ast.AST,
    env: dict[str, str],
    depth: int = 0,
) -> str:
    if depth > 5:
        return "<DEPTH_LIMIT>"
    if isinstance(node, ast.Constant):
        return repr(node.value)
    if isinstance(node, ast.Name):
        return env.get(node.id, node.id)
    if isinstance(node, ast.Attribute):
        return callable_name(node)
    if isinstance(node, ast.List):
        return "[" + ", ".join(expr_to_symbolic(x, env, depth + 1) for x in node.elts) + "]"
    if isinstance(node, ast.Tuple):
        return "(" + ", ".join(expr_to_symbolic(x, env, depth + 1) for x in node.elts) + ")"
    if isinstance(node, ast.JoinedStr):
        parts = []
        for v in node.values:
            if isinstance(v, ast.Constant):
                parts.append(str(v.value))
            elif isinstance(v, ast.FormattedValue):
                parts.append("{" + expr_to_symbolic(v.value, env, depth + 1) + "}")
        return "f'" + "".join(parts) + "'"
    if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
        return expr_to_symbolic(node.left, env, depth + 1) + " + " + expr_to_symbolic(node.right, env, depth + 1)
    if isinstance(node, ast.Call):
        name = callable_name(node.func)
        args = ", ".join(expr_to_symbolic(a, env, depth + 1) for a in node.args)
        return f"{name}({args})"
    return type(node).__name__

def local_constant_env(
    text: str,
    fn: ast.FunctionDef | ast.AsyncFunctionDef,
) -> dict[str, str]:
    env = {}
    # Fixed-point over simple assignments in source order.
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
        env[target] = expr_to_symbolic(value, env)
    return env

def arg_names(fn: ast.FunctionDef | ast.AsyncFunctionDef) -> list[str]:
    return [
        a.arg for a in (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
    ]

def find_function(tree: ast.Module, symbol: str):
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return node
    return None

def parse_source(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)
    imports = import_map(tree)

    classes = {}
    functions = {}
    wrapper_instances = []
    wrapper_method_calls = []
    injected_seams = []
    subprocess_calls = []
    model_constructors = []
    model_predict_calls = []
    project_calls = []
    generic_executor_calls = []

    # Build class index and injection seams.
    for node in tree.body:
        if isinstance(node, ast.ClassDef):
            methods = {
                child.name: child
                for child in node.body
                if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
            }
            class_rec = {
                "symbol": node.name,
                "line": int(node.lineno),
                "methods": sorted(methods),
            }
            classes[node.name] = class_rec

            init = methods.get("__init__")
            if init is not None:
                init_args = set(arg_names(init)) - {"self"}
                attr_from_arg = {}
                for sub in ast.walk(init):
                    if not isinstance(sub, (ast.Assign, ast.AnnAssign)):
                        continue
                    if isinstance(sub, ast.Assign):
                        if len(sub.targets) != 1:
                            continue
                        target = sub.targets[0]
                        value = sub.value
                    else:
                        target = sub.target
                        value = sub.value
                    if (
                        isinstance(target, ast.Attribute)
                        and isinstance(target.value, ast.Name)
                        and target.value.id == "self"
                        and isinstance(value, ast.Name)
                        and value.id in init_args
                    ):
                        attr_from_arg[target.attr] = value.id

                for method_name, method in methods.items():
                    if method_name == "__init__":
                        continue
                    for call in ast.walk(method):
                        if not isinstance(call, ast.Call):
                            continue
                        if (
                            isinstance(call.func, ast.Attribute)
                            and isinstance(call.func.value, ast.Attribute)
                            and isinstance(call.func.value.value, ast.Name)
                            and call.func.value.value.id == "self"
                        ):
                            attr = call.func.value.attr
                            if attr in attr_from_arg:
                                param = attr_from_arg[attr]
                                if any(tok in param.lower() or tok in attr.lower() for tok in INJECTION_ARG_TOKENS):
                                    injected_seams.append({
                                        "path": str(path.relative_to(PROJECT)),
                                        "class": node.name,
                                        "constructor_param": param,
                                        "stored_attr": attr,
                                        "consumer_method": method_name,
                                        "call_method": call.func.attr,
                                        "line": int(call.lineno),
                                        "text": source_segment(text, call)[:1800],
                                    })

                        # Direct callable self.attr(...)
                        if (
                            isinstance(call.func, ast.Attribute)
                            and isinstance(call.func.value, ast.Name)
                            and call.func.value.id == "self"
                        ):
                            attr = call.func.attr
                            if attr in attr_from_arg:
                                param = attr_from_arg[attr]
                                if any(tok in param.lower() or tok in attr.lower() for tok in INJECTION_ARG_TOKENS):
                                    injected_seams.append({
                                        "path": str(path.relative_to(PROJECT)),
                                        "class": node.name,
                                        "constructor_param": param,
                                        "stored_attr": attr,
                                        "consumer_method": method_name,
                                        "call_method": "__call__",
                                        "line": int(call.lineno),
                                        "text": source_segment(text, call)[:1800],
                                    })

    # Functions and calls.
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            functions[node.name] = {
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": arg_names(node),
                "esmfold_related": any(tok in body.lower() or tok in node.name.lower() for tok in ESM_TOKENS),
                "forbidden_hits": [tok for tok in FORBIDDEN_RUNTIME if tok in body.lower()],
            }

            # Function-level callable injection.
            fn_args = set(arg_names(node))
            injected_args = {
                a for a in fn_args
                if any(tok in a.lower() for tok in INJECTION_ARG_TOKENS)
            }
            for call in ast.walk(node):
                if not isinstance(call, ast.Call):
                    continue
                if isinstance(call.func, ast.Name) and call.func.id in injected_args:
                    injected_seams.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": node.name,
                        "constructor_param": call.func.id,
                        "stored_attr": None,
                        "consumer_method": node.name,
                        "call_method": "__call__",
                        "line": int(call.lineno),
                        "text": source_segment(text, call)[:1800],
                    })

        if not isinstance(node, ast.Call):
            continue

        raw = callable_name(node.func)
        low = f"{raw} {source_segment(text, node)}".lower()
        fn_name = enclosing_function(node, parents)
        class_name = enclosing_class(node, parents)

        root = raw.split(".")[0] if raw else ""
        imp = imports.get(root)
        if imp and imp["module"].startswith("foldbindrl."):
            project_calls.append({
                "line": int(node.lineno),
                "function": fn_name,
                "class": class_name,
                "raw_name": raw,
                "import_module": imp["module"],
                "import_symbol": imp["symbol"],
                "text": source_segment(text, node)[:1800],
            })

        if raw in SUBPROCESS_NAMES:
            env = {}
            fn_node = find_function(tree, fn_name) if fn_name else None
            if fn_node is not None:
                env = local_constant_env(text, fn_node)
            symbolic_args = [
                expr_to_symbolic(arg, env) for arg in node.args
            ]
            record = {
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": fn_name,
                "raw_name": raw,
                "symbolic_args": symbolic_args,
                "text": source_segment(text, node)[:2400],
            }
            subprocess_calls.append(record)

        if any(marker.lower() in low for marker in MODEL_CONSTRUCTORS):
            model_constructors.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": fn_name,
                "raw_name": raw,
                "text": source_segment(text, node)[:2200],
            })

        method = raw.split(".")[-1] if raw else ""
        if method in MODEL_PREDICT_METHODS:
            model_predict_calls.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": fn_name,
                "raw_name": raw,
                "text": source_segment(text, node)[:2200],
            })

        if any(tok in raw.lower() for tok in GENERIC_EXECUTOR_TOKENS):
            generic_executor_calls.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": fn_name,
                "raw_name": raw,
                "text": source_segment(text, node)[:2200],
            })

    # Wrapper constructor assignment and arbitrary method use.
    class_names = set(classes)
    imported_class_names = {
        local for local, imp in imports.items()
        if imp["module"].startswith("foldbindrl.")
    }

    instance_types = {}
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Assign, ast.AnnAssign)):
            continue
        if isinstance(node, ast.Assign):
            if len(node.targets) != 1:
                continue
            target = node.targets[0]
            value = node.value
        else:
            target = node.target
            value = node.value
        if not isinstance(target, ast.Name) or not isinstance(value, ast.Call):
            continue

        callee = callable_name(value.func)
        tail = callee.split(".")[-1] if callee else ""
        if tail in class_names or tail in imported_class_names or any(tok in tail.lower() for tok in ESM_TOKENS):
            instance_types[target.id] = callee
            wrapper_instances.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": enclosing_function(node, parents),
                "variable": target.id,
                "constructor": callee,
                "text": source_segment(text, node)[:2200],
            })

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if not isinstance(node.func, ast.Attribute):
            continue
        receiver = callable_name(node.func.value)
        root = receiver.split(".")[0] if receiver else ""
        if root in instance_types:
            wrapper_method_calls.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "function": enclosing_function(node, parents),
                "variable": root,
                "constructor": instance_types[root],
                "method": node.func.attr,
                "text": source_segment(text, node)[:2200],
            })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_name(path),
        "imports": imports,
        "classes": classes,
        "functions": functions,
        "wrapper_instances": wrapper_instances,
        "wrapper_method_calls": wrapper_method_calls,
        "injected_seams": injected_seams,
        "subprocess_calls": subprocess_calls,
        "model_constructors": model_constructors,
        "model_predict_calls": model_predict_calls,
        "project_calls": project_calls,
        "generic_executor_calls": generic_executor_calls,
        "text": text,
        "tree": tree,
    }

# ------------------------------------------------------------------
# 1. Preconditions and frozen source identities.
# ------------------------------------------------------------------
require_sha(R27_SCRIPT, r27_script_sha, "R27_SCRIPT")
require_sha(ADAPTER, adapter_sha, "R24_ADAPTER")

r27 = load_json(R27_REPORT)
r24 = load_json(R24_REPORT)
r21 = load_json(R21_REPORT)

if r27.get("status") != "PASS":
    raise AuditError("R27_NOT_PASS")
if r27.get("execution_mode") != "UNRESOLVED_EXACT_SOURCE_PATH":
    raise AuditError(f"R27_EXECUTION_MODE_DIFFERS:{r27.get('execution_mode')}")
if r24.get("status") != "PASS":
    raise AuditError("R24_NOT_PASS")
if r24.get("referenced_core_unchanged") is not True:
    raise AuditError("R24_REFERENCED_CORE_CHANGED")
if r24.get("adapter_sha256") != adapter_sha:
    raise AuditError("R24_ADAPTER_SHA_DIFFERS")
if r21.get("status") != "PASS" or r21.get("alternate_safe_chain_complete") is not True:
    raise AuditError("R21_SAFE_CHAIN_NOT_READY")

core_before = r24.get("referenced_core_before")
if not isinstance(core_before, dict):
    raise AuditError("R24_REFERENCED_CORE_BEFORE_MISSING")
for rel, expected in core_before.items():
    path = PROJECT / rel
    if not path.is_file():
        raise AuditError(f"R24_CORE_PATH_MISSING:{rel}")
    require_sha(path, expected, f"R24_CORE:{rel}")

# ------------------------------------------------------------------
# 2. Audit R27-resolved paths plus selected safe roots and project imports.
# ------------------------------------------------------------------
seed_rel = set(r27.get("resolved_source_paths") or [])
for rec in r21.get("selected_safe_primitives") or []:
    if isinstance(rec, dict) and isinstance(rec.get("path"), str):
        seed_rel.add(rec["path"])

seed_paths = []
for rel in sorted(seed_rel):
    path = PROJECT / rel
    if path.is_file() and path.suffix == ".py":
        seed_paths.append(path.resolve())

profiles = {}
queue = deque((p, 0) for p in seed_paths)
seen = set()
MAX_DEPTH = 4

while queue:
    path, depth = queue.popleft()
    if path in seen or depth > MAX_DEPTH:
        continue
    seen.add(path)
    try:
        prof = parse_source(path)
    except Exception:
        continue
    profiles[prof["path"]] = prof

    for imp in prof["imports"].values():
        module = imp["module"]
        resolved = resolve_module(module)
        if resolved is not None and resolved not in seen:
            queue.append((resolved, depth + 1))

# ------------------------------------------------------------------
# 3. Resolve injected provider callsites.
# ------------------------------------------------------------------
# Build class/function symbol index.
class_index = defaultdict(list)
function_index = defaultdict(list)
module_index = {}

for rel, prof in profiles.items():
    if prof["module"]:
        module_index[prof["module"]] = rel
    for name, rec in prof["classes"].items():
        class_index[name].append((rel, rec))
    for name, rec in prof["functions"].items():
        function_index[name].append((rel, rec))

bound_providers = []
for rel, prof in profiles.items():
    tree = prof["tree"]
    text = prof["text"]
    imports = prof["imports"]

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue

        callee = callable_name(node.func)
        tail = callee.split(".")[-1] if callee else ""

        # Match project class/function constructor calls with injection seams.
        candidate_seams = [
            seam for p in profiles.values() for seam in p["injected_seams"]
            if seam.get("class") == tail or seam.get("function") == tail
        ]
        if not candidate_seams:
            continue

        for seam in candidate_seams:
            param = seam["constructor_param"]
            # Resolve keyword binding first.
            values = []
            for kw in node.keywords:
                if kw.arg == param:
                    values.append(source_segment(text, kw.value))

            # Positional mapping for local/imported class/function definitions.
            if not values:
                target_fn = None
                target_class = None
                target_profile = None
                for p_rel, p in profiles.items():
                    if tail in p["classes"]:
                        target_class = p["classes"][tail]
                        target_profile = p
                        break
                    if tail in p["functions"]:
                        target_fn = p["functions"][tail]
                        target_profile = p
                        break

                if target_class and target_profile:
                    # Need actual __init__ arg order from AST.
                    init_node = None
                    for sub in ast.walk(target_profile["tree"]):
                        if isinstance(sub, ast.ClassDef) and sub.name == tail:
                            init_node = next(
                                (
                                    x for x in sub.body
                                    if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))
                                    and x.name == "__init__"
                                ),
                                None,
                            )
                            break
                    if init_node is not None:
                        init_args = [a.arg for a in init_node.args.args if a.arg != "self"]
                        if param in init_args:
                            idx = init_args.index(param)
                            if idx < len(node.args):
                                values.append(source_segment(text, node.args[idx]))

                elif target_fn and target_profile:
                    fn_node = find_function(target_profile["tree"], tail)
                    if fn_node is not None:
                        fn_args = arg_names(fn_node)
                        if param in fn_args:
                            idx = fn_args.index(param)
                            if idx < len(node.args):
                                values.append(source_segment(text, node.args[idx]))

            for value in values:
                bound_providers.append({
                    "caller_path": rel,
                    "line": int(node.lineno),
                    "callee": callee,
                    "seam_owner_path": seam["path"],
                    "seam_owner_class": seam.get("class"),
                    "seam_owner_function": seam.get("function"),
                    "seam_param": param,
                    "consumer_method": seam["consumer_method"],
                    "provider_expression": value,
                    "provider_tail": value.split(".")[-1] if value else "",
                })

# ------------------------------------------------------------------
# 4. Resolve wrapper method flows to class methods.
# ------------------------------------------------------------------
wrapper_method_flows = []
for rel, prof in profiles.items():
    imports = prof["imports"]

    for call in prof["wrapper_method_calls"]:
        constructor = call["constructor"]
        tail = constructor.split(".")[-1] if constructor else ""
        method = call["method"]

        targets = []
        # Same-file class.
        if tail in prof["classes"] and method in prof["classes"][tail]["methods"]:
            targets.append({
                "target_path": rel,
                "target_class": tail,
                "target_method": method,
            })

        # Imported class.
        root = constructor.split(".")[0] if constructor else ""
        imp = imports.get(root)
        if imp:
            module = imp["module"]
            target_rel = module_index.get(module)
            if target_rel:
                tp = profiles[target_rel]
                symbol = imp["symbol"] or tail
                if symbol in tp["classes"] and method in tp["classes"][symbol]["methods"]:
                    targets.append({
                        "target_path": target_rel,
                        "target_class": symbol,
                        "target_method": method,
                    })

        wrapper_method_flows.append({
            **call,
            "resolved_targets": targets,
        })

# ------------------------------------------------------------------
# 5. Trace bound provider expressions to project functions.
# ------------------------------------------------------------------
resolved_bound_providers = []
for rec in bound_providers:
    expr = rec["provider_expression"].strip()
    tail = expr.split(".")[-1]

    matches = []
    # Unique function symbol match among audited profiles.
    for p_rel, fn in function_index.get(tail, []):
        matches.append({
            "path": p_rel,
            "symbol": tail,
            "line": fn["line"],
            "forbidden_hits": fn["forbidden_hits"],
        })

    resolved_bound_providers.append({
        **rec,
        "resolved_provider_matches": matches,
    })

# ------------------------------------------------------------------
# 6. Detect external command hidden behind variables/generic executors.
# ------------------------------------------------------------------
direct_subprocess = []
esmfold_symbolic_commands = []
generic_executor = []
inprocess_constructors = []
inprocess_predict = []
all_injected_seams = []
all_wrapper_instances = []

for rel, prof in profiles.items():
    direct_subprocess.extend(prof["subprocess_calls"])
    generic_executor.extend(prof["generic_executor_calls"])
    inprocess_constructors.extend(prof["model_constructors"])
    inprocess_predict.extend(prof["model_predict_calls"])
    all_injected_seams.extend(prof["injected_seams"])
    all_wrapper_instances.extend(prof["wrapper_instances"])

for rec in direct_subprocess:
    symbolic = " ".join(rec["symbolic_args"]).lower()
    raw = rec["text"].lower()
    if any(tok in symbolic or tok in raw for tok in ESM_TOKENS):
        esmfold_symbolic_commands.append(rec)

# ------------------------------------------------------------------
# 7. Identify root-to-execution evidence.
# ------------------------------------------------------------------
safe_roots = {
    (rec["path"], rec["symbol"])
    for rec in (r21.get("selected_safe_esmfold_primitives") or [])
    if isinstance(rec, dict)
}

# Direct root evidence.
root_execution_evidence = []
for rel, prof in profiles.items():
    for fn_name, fn in prof["functions"].items():
        if (rel, fn_name) not in safe_roots:
            continue

        # Function-specific calls from full AST.
        fn_node = find_function(prof["tree"], fn_name)
        if fn_node is None:
            continue
        fn_text = source_segment(prof["text"], fn_node)
        root_execution_evidence.append({
            "root": f"{rel}::{fn_name}",
            "has_inprocess_constructor": any(tok in fn_text.lower() for tok in ESM_TOKENS)
                and any(rec["function"] == fn_name for rec in prof["model_constructors"]),
            "has_model_predict": any(rec["function"] == fn_name for rec in prof["model_predict_calls"]),
            "has_subprocess": any(rec["function"] == fn_name for rec in prof["subprocess_calls"]),
            "has_injected_seam": any(
                seam.get("function") == fn_name
                or seam.get("consumer_method") == fn_name
                for seam in prof["injected_seams"]
            ),
            "project_calls": [
                rec for rec in prof["project_calls"] if rec["function"] == fn_name
            ],
        })

# ------------------------------------------------------------------
# 8. Classification.
# ------------------------------------------------------------------
resolved_provider_count = sum(
    1 for rec in resolved_bound_providers
    if len(rec["resolved_provider_matches"]) == 1
)
ambiguous_provider_count = sum(
    1 for rec in resolved_bound_providers
    if len(rec["resolved_provider_matches"]) != 1
)

external_leaf = bool(esmfold_symbolic_commands)
inprocess_leaf = bool(inprocess_constructors and inprocess_predict)
injected_seam_present = bool(all_injected_seams)
bound_provider_present = bool(bound_providers)

if external_leaf and not inprocess_leaf:
    execution_mode = "EXTERNAL_ESMFOLD_COMMAND_RESOLVED_BY_SYMBOLIC_COMMAND_FLOW"
    blockers = []
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_EXTERNAL_ESMFOLD_COMMAND_"
        "BATCH_LIFECYCLE_AND_PERSISTENT_OWNERSHIP_ADAPTER"
    )

elif inprocess_leaf and not external_leaf:
    execution_mode = "INPROCESS_ESMFOLD_CONSTRUCTOR_AND_PREDICT_LEAF_RESOLVED"
    blockers = []
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_EXACT_INPROCESS_ESMFOLD_"
        "CONSTRUCTOR_PREDICTOR_EXTRACTION_AND_ADAPTER_BINDING"
    )

elif injected_seam_present and bound_provider_present and resolved_provider_count > 0:
    execution_mode = "INJECTED_ESMFOLD_EXECUTION_SEAM_WITH_BOUND_PROJECT_PROVIDER_RESOLVED"
    blockers = []
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_BOUND_ESMFOLD_PROVIDER_"
        "IMPLEMENTATION_AND_RUN_SCOPED_ADAPTER_BINDING"
    )

elif injected_seam_present:
    execution_mode = "INJECTED_ESMFOLD_EXECUTION_SEAM_RESOLVED_PROVIDER_BINDING_INCOMPLETE"
    blockers = [
        "INJECTED_PROVIDER_BINDING_NOT_UNIQUELY_RESOLVED"
    ]
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_ESMFOLD_INJECTED_PROVIDER_"
        "CALLSITES_AND_CONCRETE_BINDINGS"
    )

elif wrapper_method_flows:
    execution_mode = "ESMFOLD_WRAPPER_INSTANCE_METHOD_FLOW_RESOLVED_EXECUTION_LEAF_INCOMPLETE"
    blockers = [
        "WRAPPER_METHOD_EXECUTION_LEAF_NOT_RESOLVED"
    ]
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_RESOLVED_ESMFOLD_WRAPPER_"
        "METHOD_IMPLEMENTATIONS_AND_BACKEND_BINDING"
    )

else:
    execution_mode = "DIRECT_SOURCE_SLICE_STILL_NO_EXECUTION_SEAM"
    blockers = [
        "NO_DIRECT_SUBPROCESS_OR_INPROCESS_OR_INJECTED_ESMFOLD_EXECUTION_SEAM"
    ]
    next_stage = (
        "120F30E_R9F_C3_R8C13_R29_AUDIT_ESMFOLD_ARTIFACT_PRODUCER_"
        "CALLGRAPH_FROM_STRUCTURE_OUTPUT_BACKWARD"
    )

classification = (
    "DIRECT_ESMFOLD_FUNCTION_SOURCE_SLICE_AUDIT_"
    + execution_mode
)

# Source modifications are still prohibited in this audit.
source_change_ready = bool(
    execution_mode in (
        "EXTERNAL_ESMFOLD_COMMAND_RESOLVED_BY_SYMBOLIC_COMMAND_FLOW",
        "INPROCESS_ESMFOLD_CONSTRUCTOR_AND_PREDICT_LEAF_RESOLVED",
        "INJECTED_ESMFOLD_EXECUTION_SEAM_WITH_BOUND_PROJECT_PROVIDER_RESOLVED",
    )
    and not blockers
)

# Even if execution seam is resolved, we only authorize the next exact binding
# audit; R28 itself never authorizes direct production execution.
production_execution_allowed = False

# ------------------------------------------------------------------
# 9. Reports.
# ------------------------------------------------------------------
compact_profiles = []
for rel, prof in sorted(profiles.items()):
    if not (
        prof["injected_seams"]
        or prof["wrapper_instances"]
        or prof["wrapper_method_calls"]
        or prof["subprocess_calls"]
        or prof["model_constructors"]
        or prof["model_predict_calls"]
        or prof["generic_executor_calls"]
    ):
        continue
    compact_profiles.append({
        "path": rel,
        "sha256": prof["sha256"],
        "module": prof["module"],
        "injected_seams": prof["injected_seams"],
        "wrapper_instances": prof["wrapper_instances"],
        "wrapper_method_calls": prof["wrapper_method_calls"],
        "subprocess_calls": prof["subprocess_calls"],
        "model_constructors": prof["model_constructors"],
        "model_predict_calls": prof["model_predict_calls"],
        "generic_executor_calls": prof["generic_executor_calls"],
    })

EXCERPTS.write_text(
    "######## ROOT EXECUTION EVIDENCE ########\n"
    + json.dumps(root_execution_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## INJECTED SEAMS ########\n"
    + json.dumps(all_injected_seams, indent=2, sort_keys=True, default=str)
    + "\n\n######## INJECTED PROVIDER BINDINGS ########\n"
    + json.dumps(resolved_bound_providers, indent=2, sort_keys=True, default=str)
    + "\n\n######## WRAPPER METHOD FLOWS ########\n"
    + json.dumps(wrapper_method_flows, indent=2, sort_keys=True, default=str)
    + "\n\n######## DIRECT SUBPROCESS ########\n"
    + json.dumps(direct_subprocess, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD SYMBOLIC COMMANDS ########\n"
    + json.dumps(esmfold_symbolic_commands, indent=2, sort_keys=True, default=str)
    + "\n\n######## INPROCESS CONSTRUCTORS ########\n"
    + json.dumps(inprocess_constructors, indent=2, sort_keys=True, default=str)
    + "\n\n######## INPROCESS PREDICT CALLS ########\n"
    + json.dumps(inprocess_predict, indent=2, sort_keys=True, default=str)
    + "\n\n######## COMPACT SOURCE PROFILES ########\n"
    + json.dumps(compact_profiles, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R28",
    "status": "PASS",
    "classification": classification,
    "audited_source_count": len(profiles),
    "safe_esmfold_root_count": len(safe_roots),
    "injected_seam_count": len(all_injected_seams),
    "injected_provider_binding_count": len(bound_providers),
    "resolved_injected_provider_count": resolved_provider_count,
    "ambiguous_injected_provider_count": ambiguous_provider_count,
    "wrapper_instance_count": len(all_wrapper_instances),
    "wrapper_method_flow_count": len(wrapper_method_flows),
    "direct_subprocess_call_count": len(direct_subprocess),
    "esmfold_symbolic_command_count": len(esmfold_symbolic_commands),
    "inprocess_constructor_count": len(inprocess_constructors),
    "inprocess_predict_count": len(inprocess_predict),
    "generic_executor_call_count": len(generic_executor),
    "root_execution_evidence": root_execution_evidence,
    "execution_mode": execution_mode,
    "blockers": blockers,
    "source_change_ready_for_next_binding_stage": source_change_ready,
    "production_execution_allowed": production_execution_allowed,
    "r24_adapter_generic_ownership_reusable": True,
    "source_modified": False,
    "adapter_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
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
        f"AUDITED_SOURCE_COUNT={len(profiles)}",
        f"SAFE_ESMFOLD_ROOT_COUNT={len(safe_roots)}",
        f"INJECTED_SEAM_COUNT={len(all_injected_seams)}",
        f"INJECTED_PROVIDER_BINDING_COUNT={len(bound_providers)}",
        f"RESOLVED_INJECTED_PROVIDER_COUNT={resolved_provider_count}",
        f"AMBIGUOUS_INJECTED_PROVIDER_COUNT={ambiguous_provider_count}",
        f"WRAPPER_INSTANCE_COUNT={len(all_wrapper_instances)}",
        f"WRAPPER_METHOD_FLOW_COUNT={len(wrapper_method_flows)}",
        f"DIRECT_SUBPROCESS_CALL_COUNT={len(direct_subprocess)}",
        f"ESMFOLD_SYMBOLIC_COMMAND_COUNT={len(esmfold_symbolic_commands)}",
        f"INPROCESS_CONSTRUCTOR_COUNT={len(inprocess_constructors)}",
        f"INPROCESS_PREDICT_COUNT={len(inprocess_predict)}",
        f"GENERIC_EXECUTOR_CALL_COUNT={len(generic_executor)}",
        f"EXECUTION_MODE={execution_mode}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        f"SOURCE_CHANGE_READY_FOR_NEXT_BINDING_STAGE={'true' if source_change_ready else 'false'}",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        "R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE=true",
        "SOURCE_MODIFIED=false",
        "ADAPTER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=false",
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
  echo "===== R8C13_R28 FAILURE ====="
  tail -320 "$LOG"
  fail "$rc" "DIRECT_ESMFOLD_FUNCTION_SOURCE_SLICE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUDITED_SOURCE_COUNT|SAFE_ESMFOLD_ROOT_COUNT|INJECTED_SEAM_COUNT|INJECTED_PROVIDER_BINDING_COUNT|RESOLVED_INJECTED_PROVIDER_COUNT|AMBIGUOUS_INJECTED_PROVIDER_COUNT|WRAPPER_INSTANCE_COUNT|WRAPPER_METHOD_FLOW_COUNT|DIRECT_SUBPROCESS_CALL_COUNT|ESMFOLD_SYMBOLIC_COMMAND_COUNT|INPROCESS_CONSTRUCTOR_COUNT|INPROCESS_PREDICT_COUNT|GENERIC_EXECUTOR_CALL_COUNT|EXECUTION_MODE|BLOCKERS|SOURCE_CHANGE_READY_FOR_NEXT_BINDING_STAGE|PRODUCTION_EXECUTION_ALLOWED|R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
