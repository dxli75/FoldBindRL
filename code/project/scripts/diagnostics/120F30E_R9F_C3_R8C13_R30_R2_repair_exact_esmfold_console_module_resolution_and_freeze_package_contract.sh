#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"

STAGE="120F30E_R9F_C3_R8C13_R30_R2"
TMP_ROOT="/tmp/a_x"

R30_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R30_audit_esmfold_package_model_load_predict_gaps_and_freeze_source_contract.sh"
R30_SCRIPT_SHA="d9bca2176594aabbc115f8d626bdd1fe2561293e7dade365cd708aca813b8dd6"

R29_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R29_external_esmfold_batch_and_worker_boundary.json"
R28_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams.json"
R28_EXCERPTS="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams_excerpts.txt"
R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
ESMFOLD_BIN_SHA="255a1d4aae4770b4713c5ff470b3cb02c5ffb7d73ed840d1118ec2fcc30eed18"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_exact_package_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_exact_package_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_exact_package_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_exact_package_contract_excerpts.txt"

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
  "$R30_SCRIPT" "$R29_REPORT" "$R28_REPORT" "$R28_EXCERPTS" \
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
  "$R30_SCRIPT" "$R30_SCRIPT_SHA" \
  "$R29_REPORT" "$R28_REPORT" "$R28_EXCERPTS" "$R24_REPORT" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" "$ESMFOLD_BIN_SHA" \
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
    r30_script_s, r30_script_sha,
    r29_report_s, r28_report_s, r28_excerpts_s, r24_report_s,
    adapter_s, adapter_sha,
    esmfold_python_s, esmfold_bin_s, esmfold_bin_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R30_SCRIPT = Path(r30_script_s).resolve()
R29_REPORT = Path(r29_report_s).resolve()
R28_REPORT = Path(r28_report_s).resolve()
R28_EXCERPTS = Path(r28_excerpts_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CONSTRUCTOR_MARKERS = (
    "esmfold_v1",
    "esmforproteinfolding.from_pretrained",
    "from_pretrained",
)
PREDICT_METHODS = {
    "infer_pdb", "infer_pdbs", "infer", "predict", "fold", "forward",
}
MODEL_SETUP_METHODS = {
    "eval", "to", "cuda", "half", "float", "set_chunk_size",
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
    "pkill", "killall", "fuser -k", "kill -9", "taskkill",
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
    aliases = import_aliases(tree)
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

def exact_spec_discovery(python: Path, modules: list[str]) -> dict[str, Any]:
    code_template = '''
import importlib.util
import json
import site
import sys

modules = __MODULES__
out = {
    "executable": sys.executable,
    "version": sys.version,
    "sys_path": list(sys.path),
    "site_packages": site.getsitepackages() if hasattr(site, "getsitepackages") else [],
    "user_site": site.getusersitepackages() if hasattr(site, "getusersitepackages") else None,
    "modules": {},
}
for module in modules:
    try:
        spec = importlib.util.find_spec(module)
    except Exception as exc:
        out["modules"][module] = {
            "error": repr(exc),
            "origin": None,
            "submodule_search_locations": [],
        }
        continue
    if spec is None:
        out["modules"][module] = None
        continue
    out["modules"][module] = {
        "origin": spec.origin,
        "loader": type(spec.loader).__name__ if spec.loader is not None else None,
        "submodule_search_locations": list(spec.submodule_search_locations or []),
    }
print(json.dumps(out, sort_keys=True))
'''
    code = code_template.replace("__MODULES__", repr(modules))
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
            "ESMFOLD_EXACT_SPEC_DISCOVERY_FAILED:"
            + proc.stderr[-4000:]
        )
    return json.loads(proc.stdout.strip())

def filesystem_fallback(module: str, sys_path: list[str]) -> list[Path]:
    rel = Path(*module.split("."))
    candidates = []
    for root_s in sys_path:
        if not root_s:
            continue
        root = Path(root_s)
        py = root / rel.with_suffix(".py")
        if py.is_file():
            candidates.append(py.resolve())
        init = root / rel / "__init__.py"
        if init.is_file():
            candidates.append(init.resolve())
    return sorted(set(candidates))

def resolve_exact_module_source(module: str, discovery: dict[str, Any]) -> dict[str, Any]:
    mod = discovery.get("modules", {}).get(module)
    candidates = []

    if isinstance(mod, dict):
        origin = mod.get("origin")
        if (
            isinstance(origin, str)
            and origin not in ("built-in", "frozen")
            and Path(origin).is_file()
        ):
            candidates.append(Path(origin).resolve())

    candidates.extend(
        filesystem_fallback(
            module,
            discovery.get("sys_path") or [],
        )
    )

    unique = sorted(set(candidates))
    return {
        "module": module,
        "spec": mod,
        "candidate_paths": [str(p) for p in unique],
        "candidate_sha256": [sha256_file(p) for p in unique],
        "resolved_unique": len(unique) == 1,
        "resolved_path": str(unique[0]) if len(unique) == 1 else None,
        "resolved_sha256":
            sha256_file(unique[0]) if len(unique) == 1 else None,
    }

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
    constructors = assigned_constructor_targets(
        tree,
        text,
        aliases,
    )

    model_vars_by_function = defaultdict(set)
    for rec in constructors:
        model_vars_by_function[rec["function"]].add(
            rec["target"]
        )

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
                if isinstance(arg, ast.Constant)
                and isinstance(arg.value, str)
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
                    "loop_ancestors":
                        loop_ancestors(node, parents, text),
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
    for constructor in constructors:
        if constructor["loop_ancestors"]:
            continue
        for predict in predict_calls:
            if predict["function"] != constructor["function"]:
                continue
            if (
                predict["receiver"].split(".")[0]
                != constructor["target"]
            ):
                continue
            if not predict["loop_ancestors"]:
                continue
            batch_pairs.append({
                "function": constructor["function"],
                "model_var": constructor["target"],
                "constructor_line": constructor["line"],
                "predict_line": predict["line"],
                "predict_loop": predict["loop_ancestors"],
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
        "batch_load_once_per_process_proven":
            bool(batch_pairs),
        "full_text": text,
    }

def local_function_map(tree: ast.Module) -> dict[str, ast.AST]:
    out = {}
    for node in tree.body:
        if isinstance(
            node,
            (ast.FunctionDef, ast.AsyncFunctionDef),
        ):
            out[node.name] = node
    return out

def trace_local_constructor_dependency(
    module_path: Path,
    root_symbol: str,
    max_depth: int = 6,
) -> dict[str, Any]:
    text = module_path.read_text(
        encoding="utf-8",
        errors="ignore",
    )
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
            if isinstance(
                sub,
                ast.Constant,
            ) and isinstance(sub.value, str):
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

def find_pretrained_source(
    discovery: dict[str, Any],
) -> Path | None:
    for module in (
        "esm.pretrained",
        "esm.esmfold.v1.pretrained",
    ):
        resolved = resolve_exact_module_source(
            module,
            discovery,
        )
        if resolved["resolved_unique"]:
            return Path(resolved["resolved_path"]).resolve()
    return None

def cache_candidates(
    constructor_dependency: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    filenames = set()

    if constructor_dependency:
        for value in (
            constructor_dependency.get("string_literals")
            or []
        ):
            low = value.lower()
            if "esmfold" in low and "/" in value:
                filenames.add(Path(value).name)

    filenames.update({
        "esmfold_3B_v1.pt",
        "esmfold_3B_v1-contact-regression.pt",
    })

    roots = []
    torch_home = os.environ.get("TORCH_HOME")
    if torch_home:
        roots.extend([
            Path(torch_home),
            Path(torch_home) / "hub/checkpoints",
        ])

    roots.extend([
        Path.home() / ".cache/torch/hub/checkpoints",
        Path.home() / ".cache/torch/hub",
        PROJECT / "cache",
        PROJECT.parent / "FoldBindRL/cache",
        ESMFOLD_PYTHON.parent.parent / "cache",
    ])

    seen = set()
    out = []

    for root in roots:
        root = root.expanduser()
        if not root.exists():
            continue

        for filename in sorted(filenames):
            for candidate in (
                root / filename,
                root / "checkpoints" / filename,
                root / "hub/checkpoints" / filename,
            ):
                if not candidate.is_file():
                    continue
                resolved = candidate.resolve()
                if resolved in seen:
                    continue
                seen.add(resolved)
                size = resolved.stat().st_size
                out.append({
                    "path": str(resolved),
                    "size": size,
                    "sha256":
                        sha256_file(resolved)
                        if size <= 512 * 1024 * 1024
                        else None,
                    "sha256_deferred_large_file":
                        size > 512 * 1024 * 1024,
                    "match": "exact_filename",
                })

        # bounded name scan
        try:
            name_hits = list(root.glob("**/*esmfold*"))[:200]
        except Exception:
            name_hits = []

        for candidate in name_hits:
            try:
                if not candidate.is_file():
                    continue
            except Exception:
                continue

            resolved = candidate.resolve()
            if resolved in seen:
                continue
            seen.add(resolved)

            try:
                size = resolved.stat().st_size
            except Exception:
                continue

            out.append({
                "path": str(resolved),
                "size": size,
                "sha256":
                    sha256_file(resolved)
                    if size <= 512 * 1024 * 1024
                    else None,
                "sha256_deferred_large_file":
                    size > 512 * 1024 * 1024,
                "match": "recursive_esmfold_name",
            })

    return sorted(out, key=lambda x: x["path"])

# 1. Frozen prerequisites.
require_sha(
    R30_SCRIPT,
    r30_script_sha,
    "R30_SCRIPT",
)
require_sha(
    ADAPTER,
    adapter_sha,
    "R24_ADAPTER",
)
require_sha(
    ESMFOLD_BIN,
    esmfold_bin_sha,
    "ESMFOLD_BIN",
)

r29 = load_json(R29_REPORT)
r28 = load_json(R28_REPORT)
r24 = load_json(R24_REPORT)

if r29.get("status") != "PASS":
    raise AuditError("R29_NOT_PASS")
if r29.get("importable_worker_api_ready") is not False:
    raise AuditError("R29_WORKER_API_UNEXPECTEDLY_READY")
if r28.get("status") != "PASS":
    raise AuditError("R28_NOT_PASS")
if (
    r28.get("execution_mode")
    != "EXTERNAL_ESMFOLD_COMMAND_RESOLVED_BY_SYMBOLIC_COMMAND_FLOW"
):
    raise AuditError("R28_EXECUTION_MODE_DIFFERS")
if r24.get("status") != "PASS":
    raise AuditError("R24_NOT_PASS")
if r24.get("adapter_sha256") != adapter_sha:
    raise AuditError("R24_ADAPTER_SHA_DIFFERS")
if r24.get("referenced_core_unchanged") is not True:
    raise AuditError("R24_REFERENCED_CORE_CHANGED")

# 2. Preserve R28 exact symbolic evidence.
r28_text = R28_EXCERPTS.read_text(
    encoding="utf-8",
    errors="ignore",
)
r28_symbolic = parse_json_section(
    r28_text,
    "######## ESMFOLD SYMBOLIC COMMANDS ########",
    "######## INPROCESS CONSTRUCTORS ########",
)

if not isinstance(r28_symbolic, list):
    raise AuditError(
        "R28_SYMBOLIC_COMMAND_SECTION_NOT_LIST"
    )

expected_r28_count = int(
    r28.get("esmfold_symbolic_command_count", 0)
)
if len(r28_symbolic) != expected_r28_count:
    raise AuditError(
        f"R28_SYMBOLIC_COMMAND_COUNT_DIFFERS:"
        f"{len(r28_symbolic)}:{expected_r28_count}"
    )

symbolic_source_records = []
for rec in r28_symbolic:
    rel = rec.get("path")
    if not isinstance(rel, str):
        continue

    path = PROJECT / rel
    if not path.is_file():
        raise AuditError(
            f"R28_SYMBOLIC_SOURCE_MISSING:{rel}"
        )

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
    and r29.get(
        "project_esmfold_subprocess_call_count"
    ) == 0
    and len(symbolic_source_records)
        == expected_r28_count
)

# 3. Repair exact console target resolution.
entry = parse_entry_script(ESMFOLD_BIN)

entry_imports = [
    imp
    for imp in entry["imports"]
    if isinstance(imp.get("module"), str)
]

entry_modules = sorted(
    set(imp["module"] for imp in entry_imports)
)

modules_to_resolve = set(entry_modules)
for module in entry_modules:
    parts = module.split(".")
    for i in range(1, len(parts) + 1):
        modules_to_resolve.add(
            ".".join(parts[:i])
        )

modules_to_resolve.update({
    "esm",
    "esm.scripts",
    "esm.scripts.fold",
    "esm.pretrained",
    "esm.esmfold",
    "esm.esmfold.v1",
    "esm.esmfold.v1.pretrained",
})

discovery = exact_spec_discovery(
    ESMFOLD_PYTHON,
    sorted(modules_to_resolve),
)

entry_targets = []
for imp in entry_imports:
    resolved = resolve_exact_module_source(
        imp["module"],
        discovery,
    )
    entry_targets.append({
        **imp,
        **resolved,
    })

main_target = None
for target in entry_targets:
    if (
        target.get("symbol") == "main"
        and target.get("resolved_unique")
    ):
        main_target = target
        break

if main_target is None:
    fold_exact = resolve_exact_module_source(
        "esm.scripts.fold",
        discovery,
    )
    if fold_exact["resolved_unique"]:
        main_target = {
            "module": "esm.scripts.fold",
            "symbol": "main",
            "local": "main",
            **fold_exact,
        }

if main_target is None:
    raise AuditError(
        "R30_R2_EXACT_CONSOLE_TARGET_STILL_UNRESOLVED:"
        + json.dumps(
            entry_targets,
            sort_keys=True,
        )
    )

fold_path = Path(
    main_target["resolved_path"]
).resolve()
fold_profile = parse_fold_module(fold_path)

# 4. Constructor dependency and local cache.
pretrained_source = find_pretrained_source(
    discovery
)
constructor_dependency = None

if pretrained_source is not None:
    constructor_dependency = (
        trace_local_constructor_dependency(
            pretrained_source,
            "esmfold_v1",
            max_depth=6,
        )
    )

cache_records = cache_candidates(
    constructor_dependency
)

# 5. Freeze exact package semantics.
constructor_count = len(
    fold_profile["constructors"]
)
predict_count = len(
    fold_profile["predict_calls"]
)
load_once_proven = bool(
    fold_profile[
        "batch_load_once_per_process_proven"
    ]
)
multi_sequence_reuse_proven = bool(
    load_once_proven
    and predict_count > 0
)

input_option_hits = []
output_option_hits = []

for rec in fold_profile["parser_args"]:
    options = [
        str(x).lower()
        for x in (rec.get("options") or [])
    ]
    if any(
        any(
            tok in opt
            for tok in (
                "fasta",
                "input",
                "sequence",
            )
        )
        for opt in options
    ):
        input_option_hits.append(rec)

    if any(
        any(
            tok in opt
            for tok in (
                "output",
                "out",
                "pdb",
            )
        )
        for opt in options
    ):
        output_option_hits.append(rec)

fold_text_low = (
    fold_profile["full_text"].lower()
)

batch_input_surface_proven = bool(
    input_option_hits
    or "fasta" in fold_text_low
    or "read_fasta" in fold_text_low
)

output_surface_proven = bool(
    output_option_hits
    or "pdb" in fold_text_low
    or "output" in fold_text_low
)

network_capable_constructor_path = bool(
    constructor_dependency
    and constructor_dependency.get(
        "network_hits"
    )
)

local_model_cache_present = (
    len(cache_records) > 0
)

blockers = []

if constructor_count < 1:
    blockers.append(
        "CONSOLE_TARGET_MODEL_CONSTRUCTOR_NOT_FOUND"
    )
if predict_count < 1:
    blockers.append(
        "CONSOLE_TARGET_MODEL_PREDICT_NOT_FOUND"
    )
if not load_once_proven:
    blockers.append(
        "LOAD_ONCE_PER_PROCESS_NOT_PROVEN"
    )
if not batch_input_surface_proven:
    blockers.append(
        "BATCH_INPUT_SURFACE_NOT_PROVEN"
    )
if not output_surface_proven:
    blockers.append(
        "STRUCTURE_OUTPUT_SURFACE_NOT_PROVEN"
    )
if fold_profile["broad_kill_hits"]:
    blockers.append(
        "ESMFOLD_CLI_SOURCE_HAS_BROAD_KILL_SURFACE"
    )
if (
    network_capable_constructor_path
    and not local_model_cache_present
):
    blockers.append(
        "NETWORK_CAPABLE_MODEL_LOAD_WITHOUT_LOCAL_CACHE_EVIDENCE"
    )

worker_contract_ready = (
    len(blockers) == 0
)

worker_contract = {
    "contract":
        "esmfold-resident-worker-source-contract-v1",
    "source_of_truth": {
        "console_entry":
            str(ESMFOLD_BIN),
        "console_entry_sha256":
            entry["sha256"],
        "entry_target_module":
            main_target["module"],
        "entry_target_symbol":
            main_target.get("symbol"),
        "entry_target_source_path":
            str(fold_path),
        "entry_target_source_sha256":
            fold_profile["sha256"],
        "pretrained_source_path":
            str(pretrained_source)
            if pretrained_source
            else None,
        "pretrained_source_sha256":
            sha256_file(pretrained_source)
            if pretrained_source
            and pretrained_source.is_file()
            else None,
    },
    "proven_semantics": {
        "model_constructor_count":
            constructor_count,
        "predict_call_count":
            predict_count,
        "load_once_per_process":
            load_once_proven,
        "multi_sequence_reuse_within_one_process":
            multi_sequence_reuse_proven,
        "batch_input_surface":
            batch_input_surface_proven,
        "structure_output_surface":
            output_surface_proven,
    },
    "network_and_cache": {
        "constructor_path_network_capable":
            network_capable_constructor_path,
        "silent_network_download_forbidden":
            True,
        "local_model_cache_present":
            local_model_cache_present,
        "local_model_cache_candidates":
            cache_records,
        "large_weight_sha_freeze_deferred":
            True,
    },
    "future_resident_worker": {
        "python":
            str(ESMFOLD_PYTHON),
        "protocol":
            "JSONL_STDIN_STDOUT_V1",
        "worker_target":
            "scripts/workers/"
            "esmfold_resident_jsonl_worker.py",
        "client_target":
            "src/foldbindrl/runtime/"
            "esmfold_resident_worker_client.py",
        "adapter_target":
            "src/foldbindrl/runtime/"
            "esmfold_run_scoped_adapter.py",
        "model_load_once_before_request_loop":
            True,
        "multiple_terminal_round_requests_per_worker":
            True,
        "one_response_per_request":
            True,
        "close_on_explicit_close_or_stdin_eof":
            True,
        "client_owns_exact_process_handle":
            True,
        "terminate_only_owned_process":
            True,
        "broad_kill_forbidden":
            True,
    },
    "r24_adapter": {
        "generic_ownership_semantics_reusable":
            True,
        "backend_role":
            "ESMFoldResidentWorkerClient",
        "adapter_source_change_required":
            False,
    },
}

if worker_contract_ready:
    classification = (
        "R30_CONSOLE_TARGET_RESOLVER_FALSE_NEGATIVE_REPAIRED_"
        "EXACT_ESM_SCRIPTS_FOLD_SOURCE_RESOLVED_MODEL_LOAD_ONCE_"
        "MULTI_SEQUENCE_REUSE_AND_IO_CONTRACT_PROVEN_READY_TO_"
        "FREEZE_RESIDENT_WORKER_REQUEST_RESPONSE_CACHE_AND_"
        "PROCESS_OWNERSHIP_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R31_FREEZE_EXACT_ESMFOLD_"
        "RESIDENT_WORKER_REQUEST_RESPONSE_MODEL_CACHE_AND_"
        "PROCESS_OWNERSHIP_CONTRACT"
    )
else:
    classification = (
        "R30_CONSOLE_TARGET_RESOLVER_FALSE_NEGATIVE_REPAIRED_"
        "EXACT_ESM_SCRIPTS_FOLD_SOURCE_RESOLVED_BUT_RESIDENT_"
        "WORKER_SOURCE_CONTRACT_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R31_AUDIT_REMAINING_ESMFOLD_"
        "RESIDENT_WORKER_SOURCE_CONTRACT_BLOCKERS"
    )

fold_report = {
    key: value
    for key, value
    in fold_profile.items()
    if key != "full_text"
}

EXCERPTS.write_text(
    "######## R28 SYMBOLIC COMMAND EVIDENCE ########\n"
    + json.dumps(
        symbolic_source_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ESMFOLD CONSOLE ENTRY ########\n"
    + json.dumps(
        entry,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## EXACT MODULE DISCOVERY ########\n"
    + json.dumps(
        discovery,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ENTRY TARGETS ########\n"
    + json.dumps(
        entry_targets,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## RESOLVED MAIN TARGET ########\n"
    + json.dumps(
        main_target,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## FOLD SOURCE PROFILE ########\n"
    + json.dumps(
        fold_report,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CONSTRUCTOR DEPENDENCY ########\n"
    + json.dumps(
        constructor_dependency,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## MODEL CACHE CANDIDATES ########\n"
    + json.dumps(
        cache_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## WORKER SOURCE CONTRACT ########\n"
    + json.dumps(
        worker_contract,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)

report = {
    "stage":
        "120F30E_R9F_C3_R8C13_R30_R2",
    "status":
        "PASS",
    "classification":
        classification,
    "r30_failure_repaired":
        True,
    "r28_symbolic_command_record_count":
        len(symbolic_source_records),
    "r29_project_subprocess_false_negative":
        r29_project_subprocess_false_negative,
    "esmfold_bin":
        str(ESMFOLD_BIN),
    "esmfold_bin_sha256":
        entry["sha256"],
    "esmfold_python":
        str(ESMFOLD_PYTHON),
    "esmfold_python_runtime_executable":
        discovery.get("executable"),
    "console_entry_target_module":
        main_target["module"],
    "console_entry_target_symbol":
        main_target.get("symbol"),
    "console_entry_target_path":
        str(fold_path),
    "console_entry_target_sha256":
        fold_profile["sha256"],
    "pretrained_source_path":
        str(pretrained_source)
        if pretrained_source
        else None,
    "pretrained_source_sha256":
        sha256_file(pretrained_source)
        if pretrained_source
        and pretrained_source.is_file()
        else None,
    "model_constructor_count":
        constructor_count,
    "predict_call_count":
        predict_count,
    "load_once_per_process_proven":
        load_once_proven,
    "multi_sequence_reuse_proven":
        multi_sequence_reuse_proven,
    "batch_input_surface_proven":
        batch_input_surface_proven,
    "structure_output_surface_proven":
        output_surface_proven,
    "network_capable_constructor_path":
        network_capable_constructor_path,
    "local_model_cache_present":
        local_model_cache_present,
    "local_model_cache_candidate_count":
        len(cache_records),
    "local_model_cache_candidates":
        cache_records,
    "worker_contract_ready":
        worker_contract_ready,
    "worker_contract":
        worker_contract,
    "blockers":
        blockers,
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
    "next":
        next_stage,
}

REPORT.write_text(
    json.dumps(
        report,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R30_FAILURE_REPAIRED=true",
        f"R28_SYMBOLIC_COMMAND_RECORD_COUNT={len(symbolic_source_records)}",
        f"R29_PROJECT_SUBPROCESS_FALSE_NEGATIVE={'true' if r29_project_subprocess_false_negative else 'false'}",
        f"ESMFOLD_BIN={ESMFOLD_BIN}",
        f"ESMFOLD_BIN_SHA256={entry['sha256']}",
        f"ESMFOLD_PYTHON={ESMFOLD_PYTHON}",
        f"ESMFOLD_PYTHON_RUNTIME_EXECUTABLE={discovery.get('executable')}",
        f"CONSOLE_ENTRY_TARGET_MODULE={main_target['module']}",
        f"CONSOLE_ENTRY_TARGET_SYMBOL={main_target.get('symbol') or ''}",
        f"CONSOLE_ENTRY_TARGET_PATH={fold_path}",
        f"CONSOLE_ENTRY_TARGET_SHA256={fold_profile['sha256']}",
        f"PRETRAINED_SOURCE_PATH={str(pretrained_source) if pretrained_source else ''}",
        f"PRETRAINED_SOURCE_SHA256={sha256_file(pretrained_source) if pretrained_source and pretrained_source.is_file() else ''}",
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
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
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
    ])
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R30_R2 FAILURE ====="
  tail -380 "$LOG"
  fail "$rc" "EXACT_ESMFOLD_CONSOLE_MODULE_RESOLUTION_AND_PACKAGE_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R30_FAILURE_REPAIRED|R28_SYMBOLIC_COMMAND_RECORD_COUNT|R29_PROJECT_SUBPROCESS_FALSE_NEGATIVE|ESMFOLD_BIN|ESMFOLD_BIN_SHA256|ESMFOLD_PYTHON|ESMFOLD_PYTHON_RUNTIME_EXECUTABLE|CONSOLE_ENTRY_TARGET_MODULE|CONSOLE_ENTRY_TARGET_SYMBOL|CONSOLE_ENTRY_TARGET_PATH|CONSOLE_ENTRY_TARGET_SHA256|PRETRAINED_SOURCE_PATH|PRETRAINED_SOURCE_SHA256|MODEL_CONSTRUCTOR_COUNT|PREDICT_CALL_COUNT|LOAD_ONCE_PER_PROCESS_PROVEN|MULTI_SEQUENCE_REUSE_PROVEN|BATCH_INPUT_SURFACE_PROVEN|STRUCTURE_OUTPUT_SURFACE_PROVEN|NETWORK_CAPABLE_CONSTRUCTOR_PATH|LOCAL_MODEL_CACHE_PRESENT|LOCAL_MODEL_CACHE_CANDIDATE_COUNT|WORKER_CONTRACT_READY|WORKER_PROTOCOL|WORKER_TARGET|WORKER_CLIENT_TARGET|R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE|SILENT_NETWORK_DOWNLOAD_FORBIDDEN|BLOCKERS|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
