#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"

STAGE="120F30E_R9F_C3_R8C13_R30"
TMP_ROOT="/tmp/a_x"

R29_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R29_external_esmfold_batch_and_worker_boundary.json"
R29_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R29_audit_external_esmfold_command_batch_lifecycle_and_persistent_worker_boundary.sh"
R29_SCRIPT_SHA="e21c322a3c337232e0c9250eb314fabdae3743f2c8dc16285389814a0602d869"

R28_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams.json"
R28_EXCERPTS="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams_excerpts.txt"

R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"
ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_package_model_load_predict_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_package_model_load_predict_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_package_model_load_predict_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_package_model_load_predict_contract_excerpts.txt"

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

for p in \
  "$R29_REPORT" "$R29_SCRIPT" "$R28_REPORT" "$R28_EXCERPTS" \
  "$R24_REPORT" "$ADAPTER" "$ESMFOLD_BIN"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R29_REPORT" "$R29_SCRIPT" "$R29_SCRIPT_SHA" \
  "$R28_REPORT" "$R28_EXCERPTS" \
  "$R24_REPORT" "$ADAPTER" "$ADAPTER_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import subprocess
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r29_report_s, r29_script_s, r29_script_sha,
    r28_report_s, r28_excerpts_s,
    r24_report_s, adapter_s, adapter_sha,
    esmfold_python_s, esmfold_bin_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R29_REPORT = Path(r29_report_s).resolve()
R29_SCRIPT = Path(r29_script_s).resolve()
R28_REPORT = Path(r28_report_s).resolve()
R28_EXCERPTS = Path(r28_excerpts_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CONSTRUCTOR_MARKERS = (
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
NETWORK_MARKERS = (
    "load_state_dict_from_url",
    "download_url_to_file",
    "urlopen",
    "requests.get",
    "requests.post",
    "http://",
    "https://",
)
BROAD_KILL_MARKERS = (
    "pkill",
    "killall",
    "fuser -k",
    "kill -9",
    "taskkill",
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

def loop_ancestors(node: ast.AST, parents: dict[int, ast.AST], text: str) -> list[dict[str, Any]]:
    out = []
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.For, ast.AsyncFor)):
            out.append({
                "kind": type(cur).__name__,
                "line": int(cur.lineno),
                "target": source_segment(text, cur.target)[:500],
                "iter": source_segment(text, cur.iter)[:1200],
            })
        elif isinstance(cur, ast.While):
            out.append({
                "kind": "While",
                "line": int(cur.lineno),
                "test": source_segment(text, cur.test)[:1200],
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

def parse_json_section(text: str, start_marker: str, end_marker: str) -> Any:
    start = text.find(start_marker)
    if start < 0:
        raise AuditError(f"SECTION_START_NOT_FOUND:{start_marker}")
    start += len(start_marker)
    end = text.find(end_marker, start)
    if end < 0:
        raise AuditError(f"SECTION_END_NOT_FOUND:{end_marker}")
    return json.loads(text[start:end].strip())

def parse_entry_script(path: Path) -> dict[str, Any]:
    raw = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(raw)
    imports = []
    calls = []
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
    aliases = import_aliases(tree)
    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            raw_name = callable_name(node.func)
            calls.append({
                "line": int(node.lineno),
                "raw_name": raw_name,
                "normalized_name": normalize_name(raw_name, aliases),
                "text": source_segment(raw, node)[:1200],
            })
    return {
        "path": str(path),
        "sha256": sha256_file(path),
        "shebang": raw.splitlines()[0].strip() if raw.splitlines() else "",
        "imports": imports,
        "calls": calls,
        "text_head": "\n".join(raw.splitlines()[:120]),
    }

def python_env_discovery(python: Path, top_roots: list[str]) -> dict[str, Any]:
    code = r'''
import importlib.util, json, site, sys
roots = __ROOTS__
out = {
    "executable": sys.executable,
    "version": sys.version,
    "sys_path": sys.path,
    "site_packages": site.getsitepackages() if hasattr(site, "getsitepackages") else [],
    "user_site": site.getusersitepackages() if hasattr(site, "getusersitepackages") else None,
    "specs": {},
}
for root in roots:
    try:
        spec = importlib.util.find_spec(root)
    except Exception as exc:
        out["specs"][root] = {"error": repr(exc)}
        continue
    if spec is None:
        out["specs"][root] = None
        continue
    out["specs"][root] = {
        "origin": spec.origin,
        "submodule_search_locations": list(spec.submodule_search_locations or []),
    }
print(json.dumps(out, sort_keys=True))
'''.replace("__ROOTS__", repr(top_roots))
    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = ""
    proc = subprocess.run(
        [str(python), "-c", code],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )
    if proc.returncode != 0:
        raise AuditError(
            "ESMFOLD_PYTHON_ENV_DISCOVERY_FAILED:"
            + proc.stderr[-3000:]
        )
    return json.loads(proc.stdout.strip())

def resolve_dotted_module(module: str, specs: dict[str, Any]) -> Path | None:
    parts = module.split(".")
    top = parts[0]
    spec = specs.get(top)
    if not isinstance(spec, dict):
        return None
    search = spec.get("submodule_search_locations") or []
    if search:
        base = Path(search[0])
    else:
        origin = spec.get("origin")
        if not isinstance(origin, str) or not origin:
            return None
        base = Path(origin).parent
    rel_parts = parts[1:]
    if not rel_parts:
        init = base / "__init__.py"
        return init.resolve() if init.is_file() else None
    py = base.joinpath(*rel_parts).with_suffix(".py")
    if py.is_file():
        return py.resolve()
    init = base.joinpath(*rel_parts, "__init__.py")
    if init.is_file():
        return init.resolve()
    return None

def assigned_constructor_targets(
    tree: ast.Module,
    text: str,
    aliases: dict[str, str],
) -> list[dict[str, Any]]:
    out = []
    parents = parent_map(tree)
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Assign, ast.AnnAssign)):
            continue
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

        constructor_calls = []
        for sub in ast.walk(value):
            if not isinstance(sub, ast.Call):
                continue
            raw_name = callable_name(sub.func)
            norm = normalize_name(raw_name, aliases)
            low = f"{raw_name} {norm} {source_segment(text, sub)}".lower()
            if any(marker in low for marker in CONSTRUCTOR_MARKERS):
                constructor_calls.append({
                    "raw_name": raw_name,
                    "normalized_name": norm,
                    "text": source_segment(text, sub)[:1800],
                })

        if constructor_calls:
            out.append({
                "line": int(node.lineno),
                "function": enclosing_function(node, parents),
                "target": target,
                "constructors": constructor_calls,
                "loop_ancestors": loop_ancestors(node, parents, text),
                "text": source_segment(text, node)[:2400],
            })
    return out

def parse_fold_module(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    aliases = import_aliases(tree)
    parents = parent_map(tree)
    constructors = assigned_constructor_targets(tree, text, aliases)

    model_vars_by_function = defaultdict(set)
    for rec in constructors:
        model_vars_by_function[rec["function"]].add(rec["target"])

    predict_calls = []
    setup_calls = []
    parser_args = []
    broad_kill_hits = []
    network_hits = []

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        raw_name = callable_name(node.func)
        norm = normalize_name(raw_name, aliases)
        call_text = source_segment(text, node)
        low = f"{raw_name} {norm} {call_text}".lower()
        fn = enclosing_function(node, parents)

        if raw_name.endswith("add_argument"):
            opts = [
                arg.value for arg in node.args
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str)
            ]
            parser_args.append({
                "line": int(node.lineno),
                "options": opts,
                "text": call_text[:1600],
            })

        if isinstance(node.func, ast.Attribute):
            receiver = callable_name(node.func.value)
            root = receiver.split(".")[0] if receiver else ""
            method = node.func.attr
            if root in model_vars_by_function.get(fn, set()):
                rec = {
                    "line": int(node.lineno),
                    "function": fn,
                    "receiver": receiver,
                    "method": method,
                    "loop_ancestors": loop_ancestors(node, parents, text),
                    "text": call_text[:2200],
                }
                if method in PREDICT_METHODS:
                    predict_calls.append(rec)
                if method in MODEL_SETUP_METHODS:
                    setup_calls.append(rec)

        if any(marker in low for marker in BROAD_KILL_MARKERS):
            broad_kill_hits.append({
                "line": int(node.lineno),
                "function": fn,
                "text": call_text[:1600],
            })
        if any(marker in low for marker in NETWORK_MARKERS):
            network_hits.append({
                "line": int(node.lineno),
                "function": fn,
                "text": call_text[:1600],
            })

    batch_pairs = []
    for c in constructors:
        if c["loop_ancestors"]:
            continue
        for p in predict_calls:
            if p["function"] != c["function"]:
                continue
            if p["receiver"].split(".")[0] != c["target"]:
                continue
            if not p["loop_ancestors"]:
                continue
            batch_pairs.append({
                "function": c["function"],
                "model_var": c["target"],
                "constructor_line": c["line"],
                "predict_line": p["line"],
                "predict_loop": p["loop_ancestors"],
            })

    return {
        "path": str(path),
        "sha256": sha256_file(path),
        "constructors": constructors,
        "setup_calls": setup_calls,
        "predict_calls": predict_calls,
        "parser_args": parser_args,
        "broad_kill_hits": broad_kill_hits,
        "network_hits": network_hits,
        "batch_load_once_pairs": batch_pairs,
        "batch_load_once_per_process_proven": bool(batch_pairs),
        "full_text": text,
    }

def local_function_map(tree: ast.Module) -> dict[str, ast.AST]:
    out = {}
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            out[node.name] = node
    return out

def trace_local_constructor_dependency(
    module_path: Path,
    root_symbol: str,
    max_depth: int = 5,
) -> dict[str, Any]:
    text = module_path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    funcs = local_function_map(tree)
    if root_symbol not in funcs:
        return {
            "path": str(module_path),
            "sha256": sha256_file(module_path),
            "root_symbol": root_symbol,
            "resolved": False,
            "visited_functions": [],
            "network_hits": [],
            "string_literals": [],
        }

    visited = set()
    queue = deque([(root_symbol, 0)])
    network_hits = []
    strings = []

    while queue:
        symbol, depth = queue.popleft()
        if symbol in visited or depth > max_depth:
            continue
        fn = funcs.get(symbol)
        if fn is None:
            continue
        visited.add(symbol)
        body = source_segment(text, fn)
        low = body.lower()

        for marker in NETWORK_MARKERS:
            if marker in low:
                network_hits.append({
                    "function": symbol,
                    "line": int(fn.lineno),
                    "marker": marker,
                })

        for sub in ast.walk(fn):
            if isinstance(sub, ast.Constant) and isinstance(sub.value, str):
                strings.append(sub.value)
            elif isinstance(sub, ast.Call):
                name = callable_name(sub.func)
                tail = name.split(".")[-1] if name else ""
                if tail in funcs and tail not in visited:
                    queue.append((tail, depth + 1))

    return {
        "path": str(module_path),
        "sha256": sha256_file(module_path),
        "root_symbol": root_symbol,
        "resolved": True,
        "visited_functions": sorted(visited),
        "network_hits": network_hits,
        "string_literals": sorted(set(strings)),
    }

def find_pretrained_module(package_dir: Path) -> Path | None:
    for rel in (
        Path("pretrained.py"),
        Path("esmfold/v1/pretrained.py"),
    ):
        candidate = package_dir / rel
        if candidate.is_file():
            return candidate.resolve()
    return None

def cache_candidates() -> list[dict[str, Any]]:
    roots = []
    torch_home = os.environ.get("TORCH_HOME")
    if torch_home:
        roots.append(Path(torch_home) / "hub/checkpoints")
    roots.append(Path.home() / ".cache/torch/hub/checkpoints")
    roots.append(Path.home() / ".cache/torch/hub")

    seen = set()
    out = []
    for root in roots:
        root = root.expanduser()
        if not root.exists():
            continue
        for path in root.rglob("*"):
            try:
                if not path.is_file():
                    continue
            except Exception:
                continue
            low = path.name.lower()
            if "esmfold" not in low and "esmfold_3b" not in low:
                continue
            resolved = path.resolve()
            if resolved in seen:
                continue
            seen.add(resolved)
            try:
                out.append({
                    "path": str(resolved),
                    "size": resolved.stat().st_size,
                    "sha256": sha256_file(resolved),
                })
            except Exception:
                pass
    return sorted(out, key=lambda x: x["path"])

# 1. Frozen prerequisites.
require_sha(R29_SCRIPT, r29_script_sha, "R29_SCRIPT")
require_sha(ADAPTER, adapter_sha, "R24_ADAPTER")

r29 = load_json(R29_REPORT)
r28 = load_json(R28_REPORT)
r24 = load_json(R24_REPORT)

if r29.get("status") != "PASS":
    raise AuditError("R29_NOT_PASS")
if r29.get("importable_worker_api_ready") is not False:
    raise AuditError("R29_WORKER_API_UNEXPECTEDLY_READY")
if r28.get("status") != "PASS":
    raise AuditError("R28_NOT_PASS")
if r28.get("execution_mode") != "EXTERNAL_ESMFOLD_COMMAND_RESOLVED_BY_SYMBOLIC_COMMAND_FLOW":
    raise AuditError("R28_EXECUTION_MODE_DIFFERS")
if r24.get("status") != "PASS":
    raise AuditError("R24_NOT_PASS")
if r24.get("adapter_sha256") != adapter_sha:
    raise AuditError("R24_ADAPTER_SHA_DIFFERS")
if r24.get("referenced_core_unchanged") is not True:
    raise AuditError("R24_REFERENCED_CORE_CHANGED")

# 2. Recover exact R28 symbolic command records.
r28_text = R28_EXCERPTS.read_text(encoding="utf-8", errors="ignore")
r28_symbolic = parse_json_section(
    r28_text,
    "######## ESMFOLD SYMBOLIC COMMANDS ########",
    "######## INPROCESS CONSTRUCTORS ########",
)
if not isinstance(r28_symbolic, list):
    raise AuditError("R28_SYMBOLIC_COMMAND_SECTION_NOT_LIST")

expected_r28_count = int(r28.get("esmfold_symbolic_command_count", 0))
if len(r28_symbolic) != expected_r28_count:
    raise AuditError(
        f"R28_SYMBOLIC_COMMAND_COUNT_DIFFERS:{len(r28_symbolic)}:{expected_r28_count}"
    )

symbolic_source_records = []
for rec in r28_symbolic:
    rel = rec.get("path")
    if not isinstance(rel, str):
        continue
    path = PROJECT / rel
    if not path.is_file():
        raise AuditError(f"R28_SYMBOLIC_SOURCE_MISSING:{rel}")
    symbolic_source_records.append({
        "path": rel,
        "sha256": sha256_file(path),
        "line": rec.get("line"),
        "function": rec.get("function"),
        "raw_name": rec.get("raw_name"),
        "symbolic_args": rec.get("symbolic_args"),
        "text": rec.get("text"),
    })

r29_project_subprocess_false_negative = bool(
    expected_r28_count > 0
    and r29.get("project_esmfold_subprocess_call_count") == 0
    and len(symbolic_source_records) == expected_r28_count
)

# 3. Parse console entry and discover actual package location using ESMFold Python.
entry = parse_entry_script(ESMFOLD_BIN)
candidate_entry_imports = [
    imp for imp in entry["imports"]
    if isinstance(imp.get("module"), str)
    and imp["module"].split(".")[0] not in {
        "sys", "re", "os", "pathlib", "importlib", "pkg_resources"
    }
]
top_roots = sorted(set(
    imp["module"].split(".")[0]
    for imp in candidate_entry_imports
))
env_info = python_env_discovery(ESMFOLD_PYTHON, top_roots)

entry_targets = []
for imp in candidate_entry_imports:
    module = imp["module"]
    resolved = resolve_dotted_module(module, env_info.get("specs", {}))
    entry_targets.append({
        **imp,
        "resolved_path": str(resolved) if resolved else None,
        "resolved_sha256": sha256_file(resolved) if resolved and resolved.is_file() else None,
    })

main_target = None
for target in entry_targets:
    if target.get("symbol") == "main" and target.get("resolved_path"):
        main_target = target
        break
if main_target is None:
    for target in entry_targets:
        if target.get("resolved_path"):
            main_target = target
            break
if main_target is None:
    raise AuditError(
        "CONSOLE_ENTRY_TARGET_MODULE_NOT_RESOLVED:"
        + json.dumps(entry_targets, sort_keys=True)
    )

fold_path = Path(main_target["resolved_path"]).resolve()
fold_profile = parse_fold_module(fold_path)

# 4. Resolve constructor dependency and local cache.
constructor_dependency = None
package_dir = None
for _, spec in env_info.get("specs", {}).items():
    if not isinstance(spec, dict):
        continue
    search = spec.get("submodule_search_locations") or []
    if search:
        package_dir = Path(search[0]).resolve()
        break

if package_dir is not None:
    pretrained_path = find_pretrained_module(package_dir)
    if pretrained_path is not None:
        constructor_dependency = trace_local_constructor_dependency(
            pretrained_path,
            "esmfold_v1",
            max_depth=6,
        )

cache_records = cache_candidates()

# 5. Exact contract conclusions.
constructor_count = len(fold_profile["constructors"])
predict_count = len(fold_profile["predict_calls"])
load_once_proven = bool(fold_profile["batch_load_once_per_process_proven"])
multi_sequence_reuse_proven = bool(load_once_proven and predict_count > 0)

input_option_hits = []
output_option_hits = []
for rec in fold_profile["parser_args"]:
    options = rec.get("options") or []
    low_opts = [x.lower() for x in options]
    if any(
        any(tok in opt for tok in ("fasta", "input", "sequence"))
        for opt in low_opts
    ):
        input_option_hits.append(rec)
    if any(
        any(tok in opt for tok in ("output", "out", "pdb"))
        for opt in low_opts
    ):
        output_option_hits.append(rec)

fold_text_low = fold_profile["full_text"].lower()
batch_input_surface_proven = bool(
    input_option_hits or "fasta" in fold_text_low
)
output_surface_proven = bool(
    output_option_hits or "pdb" in fold_text_low or "output" in fold_text_low
)

network_capable_constructor_path = bool(
    constructor_dependency
    and constructor_dependency.get("network_hits")
)
local_model_cache_present = len(cache_records) > 0

blockers = []
if constructor_count < 1:
    blockers.append("CONSOLE_TARGET_MODEL_CONSTRUCTOR_NOT_FOUND")
if predict_count < 1:
    blockers.append("CONSOLE_TARGET_MODEL_PREDICT_NOT_FOUND")
if not load_once_proven:
    blockers.append("LOAD_ONCE_PER_PROCESS_NOT_PROVEN")
if not batch_input_surface_proven:
    blockers.append("BATCH_INPUT_SURFACE_NOT_PROVEN")
if not output_surface_proven:
    blockers.append("STRUCTURE_OUTPUT_SURFACE_NOT_PROVEN")
if fold_profile["broad_kill_hits"]:
    blockers.append("ESMFOLD_CLI_SOURCE_HAS_BROAD_KILL_SURFACE")

worker_contract_ready = len(blockers) == 0

worker_contract = {
    "source_of_truth": {
        "console_entry": str(ESMFOLD_BIN),
        "console_entry_sha256": entry["sha256"],
        "target_module": main_target["module"],
        "target_symbol": main_target.get("symbol"),
        "target_source_path": str(fold_path),
        "target_source_sha256": fold_profile["sha256"],
    },
    "semantics": {
        "model_constructor_count": constructor_count,
        "predict_call_count": predict_count,
        "load_once_per_process_proven": load_once_proven,
        "multi_sequence_reuse_proven": multi_sequence_reuse_proven,
        "batch_input_surface_proven": batch_input_surface_proven,
        "structure_output_surface_proven": output_surface_proven,
    },
    "future_resident_worker": {
        "python": str(ESMFOLD_PYTHON),
        "worker_target": "scripts/workers/esmfold_resident_jsonl_worker.py",
        "client_target": "src/foldbindrl/runtime/esmfold_resident_worker_client.py",
        "protocol": "JSONL_STDIN_STDOUT_V1",
        "model_load_once_before_request_loop": True,
        "multiple_round_requests_per_worker": True,
        "one_response_per_request": True,
        "explicit_close_or_stdin_eof": True,
        "only_owned_process_may_be_terminated": True,
        "broad_kill_forbidden": True,
        "silent_network_download_forbidden": True,
        "local_model_cache_preflight_required":
            network_capable_constructor_path,
    },
    "r24_adapter": {
        "generic_ownership_semantics_reusable": True,
        "backend_becomes_worker_client": True,
        "adapter_source_change_not_required_yet": True,
    },
}

if worker_contract_ready:
    classification = (
        "ESMFOLD_PACKAGE_SOURCE_RESOLVED_R29_PROJECT_SUBPROCESS_REPRODUCTION_"
        "CONFIRMED_FALSE_NEGATIVE_CONSOLE_TARGET_PROVES_MODEL_LOAD_ONCE_"
        "AND_MULTI_SEQUENCE_PREDICT_READY_TO_FREEZE_RESIDENT_WORKER_PROTOCOL"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R31_FREEZE_EXACT_ESMFOLD_RESIDENT_WORKER_"
        "REQUEST_RESPONSE_MODEL_CACHE_AND_PROCESS_OWNERSHIP_CONTRACT"
    )
else:
    classification = (
        "ESMFOLD_PACKAGE_SOURCE_RESOLVED_BUT_REQUIRED_MODEL_LOAD_PREDICT_"
        "OR_IO_SEMANTICS_STILL_INCOMPLETE_REQUIRES_FOCUSED_SOURCE_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R31_AUDIT_REMAINING_ESMFOLD_PACKAGE_"
        "MODEL_LOAD_PREDICT_IO_GAPS"
    )

# 6. Reports.
EXCERPTS.write_text(
    "######## R28 SYMBOLIC COMMAND EVIDENCE ########\n"
    + json.dumps(symbolic_source_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD CONSOLE ENTRY ########\n"
    + json.dumps(entry, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD PYTHON ENV DISCOVERY ########\n"
    + json.dumps(env_info, indent=2, sort_keys=True, default=str)
    + "\n\n######## ENTRY TARGETS ########\n"
    + json.dumps(entry_targets, indent=2, sort_keys=True, default=str)
    + "\n\n######## FOLD MODULE PROFILE ########\n"
    + json.dumps(
        {k: v for k, v in fold_profile.items() if k != "full_text"},
        indent=2, sort_keys=True, default=str
    )
    + "\n\n######## CONSTRUCTOR DEPENDENCY ########\n"
    + json.dumps(constructor_dependency, indent=2, sort_keys=True, default=str)
    + "\n\n######## LOCAL MODEL CACHE CANDIDATES ########\n"
    + json.dumps(cache_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## WORKER CONTRACT ########\n"
    + json.dumps(worker_contract, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R30",
    "status": "PASS",
    "classification": classification,
    "r28_symbolic_command_record_count": len(symbolic_source_records),
    "r29_project_subprocess_false_negative":
        r29_project_subprocess_false_negative,
    "esmfold_bin": str(ESMFOLD_BIN),
    "esmfold_bin_sha256": entry["sha256"],
    "esmfold_python": str(ESMFOLD_PYTHON),
    "esmfold_python_runtime_executable": env_info.get("executable"),
    "console_entry_target_module": main_target["module"],
    "console_entry_target_symbol": main_target.get("symbol"),
    "console_entry_target_path": str(fold_path),
    "console_entry_target_sha256": fold_profile["sha256"],
    "model_constructor_count": constructor_count,
    "predict_call_count": predict_count,
    "load_once_per_process_proven": load_once_proven,
    "multi_sequence_reuse_proven": multi_sequence_reuse_proven,
    "batch_input_surface_proven": batch_input_surface_proven,
    "structure_output_surface_proven": output_surface_proven,
    "network_capable_constructor_path": network_capable_constructor_path,
    "local_model_cache_present": local_model_cache_present,
    "local_model_cache_candidate_count": len(cache_records),
    "local_model_cache_candidates": cache_records,
    "worker_contract_ready": worker_contract_ready,
    "worker_contract": worker_contract,
    "blockers": blockers,
    "source_modified": False,
    "adapter_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "production_execution_allowed": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"R28_SYMBOLIC_COMMAND_RECORD_COUNT={len(symbolic_source_records)}",
        f"R29_PROJECT_SUBPROCESS_FALSE_NEGATIVE={'true' if r29_project_subprocess_false_negative else 'false'}",
        f"ESMFOLD_BIN={ESMFOLD_BIN}",
        f"ESMFOLD_BIN_SHA256={entry['sha256']}",
        f"ESMFOLD_PYTHON={ESMFOLD_PYTHON}",
        f"ESMFOLD_PYTHON_RUNTIME_EXECUTABLE={env_info.get('executable')}",
        f"CONSOLE_ENTRY_TARGET_MODULE={main_target['module']}",
        f"CONSOLE_ENTRY_TARGET_SYMBOL={main_target.get('symbol') or ''}",
        f"CONSOLE_ENTRY_TARGET_PATH={fold_path}",
        f"CONSOLE_ENTRY_TARGET_SHA256={fold_profile['sha256']}",
        f"MODEL_CONSTRUCTOR_COUNT={constructor_count}",
        f"PREDICT_CALL_COUNT={predict_count}",
        f"LOAD_ONCE_PER_PROCESS_PROVEN={'true' if load_once_proven else 'false'}",
        f"MULTI_SEQUENCE_REUSE_PROVEN={'true' if multi_sequence_reuse_proven else 'false'}",
        f"BATCH_INPUT_SURFACE_PROVEN={'true' if batch_input_surface_proven else 'false'}",
        f"STRUCTURE_OUTPUT_SURFACE_PROVEN={'true' if output_surface_proven else 'false'}",
        f"NETWORK_CAPABLE_CONSTRUCTOR_PATH={'true' if network_capable_constructor_path else 'false'}",
        f"LOCAL_MODEL_CACHE_PRESENT={'true' if local_model_cache_present else 'false'}",
        f"LOCAL_MODEL_CACHE_CANDIDATE_COUNT={len(cache_records)}",
        f"WORKER_CONTRACT_READY={'true' if worker_contract_ready else 'false'}",
        "WORKER_PROTOCOL=JSONL_STDIN_STDOUT_V1",
        "WORKER_TARGET=scripts/workers/esmfold_resident_jsonl_worker.py",
        "WORKER_CLIENT_TARGET=src/foldbindrl/runtime/esmfold_resident_worker_client.py",
        "R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE=true",
        "SILENT_NETWORK_DOWNLOAD_FORBIDDEN=true",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        "SOURCE_MODIFIED=false",
        "ADAPTER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R30 FAILURE ====="
  tail -360 "$LOG"
  fail "$rc" "ESMFOLD_PACKAGE_MODEL_LOAD_PREDICT_GAP_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R28_SYMBOLIC_COMMAND_RECORD_COUNT|R29_PROJECT_SUBPROCESS_FALSE_NEGATIVE|ESMFOLD_BIN|ESMFOLD_BIN_SHA256|ESMFOLD_PYTHON|ESMFOLD_PYTHON_RUNTIME_EXECUTABLE|CONSOLE_ENTRY_TARGET_MODULE|CONSOLE_ENTRY_TARGET_SYMBOL|CONSOLE_ENTRY_TARGET_PATH|CONSOLE_ENTRY_TARGET_SHA256|MODEL_CONSTRUCTOR_COUNT|PREDICT_CALL_COUNT|LOAD_ONCE_PER_PROCESS_PROVEN|MULTI_SEQUENCE_REUSE_PROVEN|BATCH_INPUT_SURFACE_PROVEN|STRUCTURE_OUTPUT_SURFACE_PROVEN|NETWORK_CAPABLE_CONSTRUCTOR_PATH|LOCAL_MODEL_CACHE_PRESENT|LOCAL_MODEL_CACHE_CANDIDATE_COUNT|WORKER_CONTRACT_READY|WORKER_PROTOCOL|WORKER_TARGET|WORKER_CLIENT_TARGET|R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE|SILENT_NETWORK_DOWNLOAD_FORBIDDEN|BLOCKERS|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
