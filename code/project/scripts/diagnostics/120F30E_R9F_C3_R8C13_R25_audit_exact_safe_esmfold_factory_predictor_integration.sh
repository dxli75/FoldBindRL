#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R25"
TMP_ROOT="/tmp/a_x"

R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"
R21_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R21_alternate_safe_terminal_primitive_chain.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
ADAPTER_TEST="$PROJECT/tests/unit/runtime/test_esmfold_run_scoped_adapter.py"
ADAPTER_TEST_SHA="5a8adce7e4c8a4f25c6b4cddea6b022b216208eb3f42217dcdc2e1eadc8e3f66"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

ESMFOLD_BATCH="$PROJECT/src/foldbindrl/workers/esmfold_batch.py"
PORTFOLIO_BRIDGE="$PROJECT/src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
TERMINAL_ESMFOLD="$PROJECT/src/foldbindrl/workers/terminal_esmfold.py"

REPORT="${TMP_ROOT}/${STAGE}_factory_predictor_integration.json"
DETAILS="${TMP_ROOT}/${STAGE}_factory_predictor_integration.txt"
LOG="${TMP_ROOT}/${STAGE}_factory_predictor_integration.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_factory_predictor_integration_excerpts.txt"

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
  "$R24_REPORT" "$R21_REPORT" \
  "$ADAPTER" "$ADAPTER_TEST" "$MINCFG_AUTH" \
  "$ESMFOLD_BATCH" "$PORTFOLIO_BRIDGE" "$TERMINAL_ESMFOLD"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R24_REPORT" "$R21_REPORT" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$ADAPTER_TEST" "$ADAPTER_TEST_SHA" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$ESMFOLD_BATCH" "$PORTFOLIO_BRIDGE" "$TERMINAL_ESMFOLD" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r24_report_s, r21_report_s,
    adapter_s, adapter_sha,
    adapter_test_s, adapter_test_sha,
    mincfg_s, mincfg_sha,
    esmfold_batch_s, portfolio_bridge_s, terminal_esmfold_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
R21_REPORT = Path(r21_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ADAPTER_TEST = Path(adapter_test_s).resolve()
MINCFG = Path(mincfg_s).resolve()
CANONICAL_MODULES = [
    Path(esmfold_batch_s).resolve(),
    Path(portfolio_bridge_s).resolve(),
    Path(terminal_esmfold_s).resolve(),
]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

MODEL_LOAD_TOKENS = (
    "from_pretrained",
    "esmfold_v1",
    "esmfold",
    "esm_fold",
    "load_model",
    "load_state_dict",
    "model.eval",
    "model.to",
    ".cuda(",
)

MODEL_PREDICT_TOKENS = (
    "infer_pdb",
    "infer_pdbs",
    ".infer(",
    ".predict(",
    ".fold(",
    "output_to_pdb",
)

MODEL_ARG_TOKENS = (
    "model",
    "backend",
    "esmfold",
    "folding_model",
    "worker",
)

REQUEST_ARG_TOKENS = (
    "sequence",
    "sequences",
    "batch",
    "request",
    "requests",
    "items",
    "candidates",
    "workplan",
)

DEVICE_ARG_TOKENS = (
    "device",
    "gpu",
    "cuda",
    "dtype",
    "chunk",
)

FORBIDDEN_TOKENS = (
    "optimizer.step",
    ".backward(",
    "stage17",
    "promotion",
    "promote",
    "registry",
)

class BoundaryError(RuntimeError):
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
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def callable_name(node: ast.AST) -> str | None:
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
    return None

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

def arg_records(text: str, fn: ast.FunctionDef | ast.AsyncFunctionDef) -> list[dict[str, Any]]:
    args = list(fn.args.posonlyargs) + list(fn.args.args)
    defaults = [None] * (len(args) - len(fn.args.defaults)) + list(fn.args.defaults)
    out = []
    for arg, default in zip(args, defaults):
        out.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation) if arg.annotation else None,
            "default": source_segment(text, default) if default is not None else None,
            "kwonly": False,
            "required": default is None,
        })
    for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults):
        out.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation) if arg.annotation else None,
            "default": source_segment(text, default) if default is not None else None,
            "kwonly": True,
            "required": default is None,
        })
    return out

def parent_map(tree: ast.AST) -> dict[int, ast.AST]:
    out = {}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[id(child)] = parent
    return out

def inside_loop(node: ast.AST, parents: dict[int, ast.AST]) -> bool:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.For, ast.While, ast.AsyncFor)):
            return True
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
            return False
        cur = parents.get(id(cur))
    return False

def parse_module(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)

    functions = []
    classes = []
    imports = {}
    module_globals = []
    module_model_loads = []

    for node in tree.body:
        if isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                imports[alias.asname or alias.name] = {
                    "module": node.module,
                    "symbol": alias.name,
                }
        elif isinstance(node, ast.Import):
            for alias in node.names:
                imports[alias.asname or alias.name] = {
                    "module": alias.name,
                    "symbol": None,
                }
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            txt = source_segment(text, node)
            low = txt.lower()
            module_globals.append({
                "line": int(node.lineno),
                "text": txt[:1800],
                "model_related": any(tok in low for tok in MODEL_LOAD_TOKENS),
            })
            if any(tok in low for tok in MODEL_LOAD_TOKENS):
                module_model_loads.append({
                    "line": int(node.lineno),
                    "text": txt[:1800],
                })

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            low_body = body.lower()
            calls = []
            returns = []
            assigns = []
            global_names = []
            nonlocal_names = []

            for inner in ast.walk(node):
                if isinstance(inner, ast.Global):
                    global_names.extend(inner.names)
                elif isinstance(inner, ast.Nonlocal):
                    nonlocal_names.extend(inner.names)
                elif isinstance(inner, (ast.Assign, ast.AnnAssign)):
                    assigns.append({
                        "line": int(inner.lineno),
                        "text": source_segment(text, inner)[:1600],
                    })
                elif isinstance(inner, ast.Return):
                    returns.append({
                        "line": int(inner.lineno),
                        "text": source_segment(text, inner.value)[:1600] if inner.value else "",
                        "kind": type(inner.value).__name__ if inner.value is not None else "None",
                    })
                elif isinstance(inner, ast.Call):
                    name = callable_name(inner.func) or ""
                    txt = source_segment(text, inner)
                    low = f"{name} {txt}".lower()
                    calls.append({
                        "line": int(inner.lineno),
                        "name": name,
                        "text": txt[:2000],
                        "inside_loop": inside_loop(inner, parents),
                        "model_load": any(tok in low for tok in MODEL_LOAD_TOKENS),
                        "model_predict": any(tok in low for tok in MODEL_PREDICT_TOKENS),
                    })

            args = arg_records(text, node)
            arg_names = [a["name"] for a in args]
            model_args = [
                a["name"] for a in args
                if any(tok in a["name"].lower() for tok in MODEL_ARG_TOKENS)
            ]
            request_args = [
                a["name"] for a in args
                if any(tok in a["name"].lower() for tok in REQUEST_ARG_TOKENS)
            ]
            device_args = [
                a["name"] for a in args
                if any(tok in a["name"].lower() for tok in DEVICE_ARG_TOKENS)
            ]

            model_load_calls = [c for c in calls if c["model_load"]]
            model_predict_calls = [c for c in calls if c["model_predict"]]

            functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "arguments": args,
                "model_args": model_args,
                "request_args": request_args,
                "device_args": device_args,
                "return_annotation": source_segment(text, node.returns) if node.returns else None,
                "returns": returns,
                "calls": calls,
                "model_load_calls": model_load_calls,
                "model_predict_calls": model_predict_calls,
                "model_load_count": len(model_load_calls),
                "model_predict_count": len(model_predict_calls),
                "predict_inside_loop_count": sum(1 for c in model_predict_calls if c["inside_loop"]),
                "load_inside_loop_count": sum(1 for c in model_load_calls if c["inside_loop"]),
                "global_names": sorted(set(global_names)),
                "nonlocal_names": sorted(set(nonlocal_names)),
                "forbidden_hits": [tok for tok in FORBIDDEN_TOKENS if tok in low_body],
                "has_loop": any(isinstance(x, (ast.For, ast.While, ast.AsyncFor)) for x in ast.walk(node)),
            })

        elif isinstance(node, ast.ClassDef):
            body = source_segment(text, node)
            classes.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "methods": [
                    child.name for child in node.body
                    if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
                ],
                "model_related": any(tok in body.lower() for tok in MODEL_LOAD_TOKENS + MODEL_PREDICT_TOKENS),
            })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_name(path),
        "text": text,
        "tree": tree,
        "imports": imports,
        "module_globals": module_globals,
        "module_model_loads": module_model_loads,
        "functions": functions,
        "classes": classes,
    }

def all_project_py() -> list[Path]:
    out = []
    for root in (PROJECT / "src", PROJECT / "scripts", PROJECT / "tests"):
        if root.exists():
            out.extend(p for p in root.rglob("*.py") if p.is_file())
    return sorted(set(out))

PY_FILES = all_project_py()

def callsites(module: str | None, symbol: str) -> list[dict[str, Any]]:
    out = []
    for p in PY_FILES:
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue

        local_names = set()
        if module:
            for node in tree.body:
                if isinstance(node, ast.ImportFrom) and node.module == module:
                    for alias in node.names:
                        if alias.name == symbol:
                            local_names.add(alias.asname or alias.name)

        for node in ast.walk(tree):
            if not isinstance(node, ast.Call):
                continue
            name = callable_name(node.func) or ""
            tail = name.split(".")[-1] if name else ""
            if tail != symbol and tail not in local_names:
                continue
            out.append({
                "path": str(p.relative_to(PROJECT)),
                "line": int(node.lineno),
                "call_name": name,
                "arg_count": len(node.args),
                "keyword_names": sorted(kw.arg for kw in node.keywords if kw.arg),
                "text": source_segment(text, node)[:2200],
            })
    return out

def relevant_tests(module: str | None, symbol: str) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []
    out = []
    for p in root.rglob("*.py"):
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        if symbol not in text and (not module or module not in text):
            continue
        assertions = [
            line.strip() for line in text.splitlines()
            if line.strip().startswith("assert ") or "pytest.raises" in line
        ]
        out.append({
            "path": str(p.relative_to(PROJECT)),
            "sha256": sha256_file(p),
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:30],
        })
    return out

def function_key(profile: dict[str, Any], fn: dict[str, Any]) -> str:
    return f"{profile['path']}::{fn['symbol']}"

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
require_sha(ADAPTER, adapter_sha, "RUN_SCOPED_ADAPTER")
require_sha(ADAPTER_TEST, adapter_test_sha, "RUN_SCOPED_ADAPTER_TEST")
require_sha(MINCFG, mincfg_sha, "MINIMAL_TERMINAL_CONFIG_AUTHORITY")

r24 = load_json(R24_REPORT)
r21 = load_json(R21_REPORT)
mincfg = load_json(MINCFG)

if r24.get("status") != "PASS":
    raise BoundaryError("R24_NOT_PASS")
if r24.get("adapter_sha256") != adapter_sha:
    raise BoundaryError("R24_ADAPTER_SHA_DIFFERS")
if r24.get("adapter_test_sha256") != adapter_test_sha:
    raise BoundaryError("R24_ADAPTER_TEST_SHA_DIFFERS")
if r24.get("referenced_core_unchanged") is not True:
    raise BoundaryError("R24_REFERENCED_CORE_CHANGED")
if r24.get("adapter_kind") != "OWN_INPROCESS_ESMFOLD_MODEL_OBJECT_PER_CONTROLLED_RUN":
    raise BoundaryError("R24_ADAPTER_KIND_DIFFERS")
if r21.get("status") != "PASS" or r21.get("alternate_safe_chain_complete") is not True:
    raise BoundaryError("R21_SAFE_CHAIN_NOT_READY")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")

# Freeze the four R21 selected safe primitives.
selected_safe = r21.get("selected_safe_primitives")
if not isinstance(selected_safe, list) or len(selected_safe) != 4:
    raise BoundaryError("R21_SELECTED_SAFE_PRIMITIVES_DIFFERS")

selected_paths = []
for rec in selected_safe:
    rel = rec.get("path")
    sha = rec.get("sha256")
    if not isinstance(rel, str) or not isinstance(sha, str):
        raise BoundaryError("R21_SELECTED_SAFE_PRIMITIVE_INVALID")
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"SELECTED_SAFE_PRIMITIVE_MISSING:{rel}")
    require_sha(path, sha, f"SELECTED_SAFE_PRIMITIVE:{rel}")
    selected_paths.append(path.resolve())

# R24 core source identities must still match the R24 report.
core_before = r24.get("referenced_core_before")
if not isinstance(core_before, dict):
    raise BoundaryError("R24_REFERENCED_CORE_BEFORE_MISSING")
for rel, expected in core_before.items():
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"R24_CORE_PATH_MISSING:{rel}")
    require_sha(path, expected, f"R24_REFERENCED_CORE:{rel}")

# ------------------------------------------------------------------
# 2. Parse canonical ESMFold modules and selected safe primitives.
# ------------------------------------------------------------------
profiles = [parse_module(path) for path in CANONICAL_MODULES]
safe_profiles = [parse_module(path) for path in selected_paths]

all_profiles = profiles + safe_profiles

# ------------------------------------------------------------------
# 3. Exact candidate factory functions.
# ------------------------------------------------------------------
factory_candidates = []
for profile in all_profiles:
    for fn in profile["functions"]:
        if fn["forbidden_hits"]:
            continue
        if fn["model_load_count"] <= 0:
            continue

        returns_something = any(
            ret["kind"] not in ("None", "Constant")
            or (ret["text"] and ret["text"] not in ("None", "True", "False"))
            for ret in fn["returns"]
        )
        no_global_ownership = not fn["global_names"] and not fn["nonlocal_names"]

        candidate = {
            "key": function_key(profile, fn),
            "path": profile["path"],
            "sha256": profile["sha256"],
            "module": profile["module"],
            "symbol": fn["symbol"],
            "arguments": fn["arguments"],
            "device_args": fn["device_args"],
            "model_load_count": fn["model_load_count"],
            "load_inside_loop_count": fn["load_inside_loop_count"],
            "returns_something": returns_something,
            "no_global_ownership": no_global_ownership,
            "return_annotation": fn["return_annotation"],
            "returns": fn["returns"],
            "model_load_calls": fn["model_load_calls"],
            "callsites": callsites(profile["module"], fn["symbol"]),
            "tests": relevant_tests(profile["module"], fn["symbol"]),
        }
        candidate["factory_compatible"] = bool(
            returns_something
            and no_global_ownership
            and fn["load_inside_loop_count"] == 0
        )
        factory_candidates.append(candidate)

compatible_factories = [
    c for c in factory_candidates if c["factory_compatible"]
]

# ------------------------------------------------------------------
# 4. Exact candidate predictor functions.
# ------------------------------------------------------------------
predictor_candidates = []
for profile in all_profiles:
    for fn in profile["functions"]:
        if fn["forbidden_hits"]:
            continue
        if fn["model_predict_count"] <= 0:
            continue

        model_injected = bool(fn["model_args"])
        request_surface = bool(fn["request_args"]) or len(fn["arguments"]) >= 2
        no_reload = fn["model_load_count"] == 0
        returns_something = bool(fn["returns"] or fn["return_annotation"])

        candidate = {
            "key": function_key(profile, fn),
            "path": profile["path"],
            "sha256": profile["sha256"],
            "module": profile["module"],
            "symbol": fn["symbol"],
            "arguments": fn["arguments"],
            "model_args": fn["model_args"],
            "request_args": fn["request_args"],
            "device_args": fn["device_args"],
            "model_predict_count": fn["model_predict_count"],
            "predict_inside_loop_count": fn["predict_inside_loop_count"],
            "model_load_count": fn["model_load_count"],
            "model_injected": model_injected,
            "request_surface": request_surface,
            "no_reload": no_reload,
            "returns_something": returns_something,
            "return_annotation": fn["return_annotation"],
            "returns": fn["returns"],
            "model_predict_calls": fn["model_predict_calls"],
            "callsites": callsites(profile["module"], fn["symbol"]),
            "tests": relevant_tests(profile["module"], fn["symbol"]),
        }
        candidate["predictor_compatible"] = bool(
            model_injected
            and request_surface
            and no_reload
            and returns_something
        )
        predictor_candidates.append(candidate)

compatible_predictors = [
    c for c in predictor_candidates if c["predictor_compatible"]
]

# ------------------------------------------------------------------
# 5. Inspect safe primitive ESMFold calls for injection/reload behavior.
# ------------------------------------------------------------------
safe_esmfold_calls = []
safe_primitives_reloading_model = []
safe_primitives_with_injected_model = []

for profile in safe_profiles:
    for fn in profile["functions"]:
        esm_calls = [
            c for c in fn["calls"]
            if c["model_predict"] or c["model_load"]
        ]
        if not esm_calls:
            continue

        rec = {
            "path": profile["path"],
            "sha256": profile["sha256"],
            "symbol": fn["symbol"],
            "arguments": fn["arguments"],
            "model_args": fn["model_args"],
            "request_args": fn["request_args"],
            "model_load_count": fn["model_load_count"],
            "model_predict_count": fn["model_predict_count"],
            "calls": esm_calls,
        }
        safe_esmfold_calls.append(rec)
        if fn["model_load_count"] > 0:
            safe_primitives_reloading_model.append(
                f"{profile['path']}::{fn['symbol']}"
            )
        if fn["model_args"]:
            safe_primitives_with_injected_model.append(
                f"{profile['path']}::{fn['symbol']}"
            )

# ------------------------------------------------------------------
# 6. Resolve unique factory/predictor using evidence quality.
#
# Prefer:
# - canonical src/foldbindrl/workers/esmfold_batch.py
# - exact callsites/tests
# - zero model reload in predictor
# - explicit model/backend argument
# ------------------------------------------------------------------
def factory_rank(c: dict[str, Any]) -> tuple[Any, ...]:
    canonical = 0 if c["path"] == "src/foldbindrl/workers/esmfold_batch.py" else 1
    return (
        canonical,
        0 if c["tests"] else 1,
        0 if c["callsites"] else 1,
        len([a for a in c["arguments"] if a["required"]]),
        c["key"],
    )

def predictor_rank(c: dict[str, Any]) -> tuple[Any, ...]:
    canonical = 0 if c["path"] == "src/foldbindrl/workers/esmfold_batch.py" else 1
    return (
        canonical,
        0 if c["tests"] else 1,
        0 if c["callsites"] else 1,
        len(c["arguments"]),
        c["key"],
    )

compatible_factories = sorted(compatible_factories, key=factory_rank)
compatible_predictors = sorted(compatible_predictors, key=predictor_rank)

# "Unique" means one top-ranked candidate is strictly better than the next.
def uniquely_best(candidates: list[dict[str, Any]], rank_fn) -> dict[str, Any] | None:
    if not candidates:
        return None
    if len(candidates) == 1:
        return candidates[0]
    first = rank_fn(candidates[0])
    second = rank_fn(candidates[1])
    if first < second:
        return candidates[0]
    return None

resolved_factory = uniquely_best(compatible_factories, factory_rank)
resolved_predictor = uniquely_best(compatible_predictors, predictor_rank)

factory_resolved = resolved_factory is not None
predictor_resolved = resolved_predictor is not None

# ------------------------------------------------------------------
# 7. Adapter compatibility.
# ------------------------------------------------------------------
factory_required_args = []
predictor_required_args = []

if resolved_factory:
    factory_required_args = [
        a for a in resolved_factory["arguments"] if a["required"]
    ]
if resolved_predictor:
    predictor_required_args = [
        a for a in resolved_predictor["arguments"] if a["required"]
    ]

# Adapter backend_factory is zero-arg by contract. Required factory args are okay
# only through a closure in the future terminal-only runner; this is a thin
# runner responsibility, not a core modification.
factory_closure_required = bool(factory_required_args)

# Adapter predictor signature is predictor(backend, request). An existing
# predictor with >2 required args can still be closure-bound if exactly one
# required arg is model-like and at least one is request-like; remaining args
# must be defaulted or explicit authority inputs in the future runner.
predictor_required_names = [
    a["name"] for a in predictor_required_args
]
predictor_model_required = [
    n for n in predictor_required_names
    if any(tok in n.lower() for tok in MODEL_ARG_TOKENS)
]
predictor_request_required = [
    n for n in predictor_required_names
    if any(tok in n.lower() for tok in REQUEST_ARG_TOKENS)
]
predictor_extra_required = [
    n for n in predictor_required_names
    if n not in predictor_model_required
    and n not in predictor_request_required
]

predictor_direct_adapter_compatible = bool(
    resolved_predictor
    and predictor_model_required
    and predictor_request_required
    and not predictor_extra_required
)

predictor_closure_required = bool(
    resolved_predictor and predictor_extra_required
)

# ------------------------------------------------------------------
# 8. Determine whether safe primitives can use adapter without editing core.
# ------------------------------------------------------------------
# If safe script mains load/reload ESMFold internally, the future terminal-only
# runner must bypass those ESMFold-loading portions and invoke lower-level
# factory/predictor APIs itself. This does not require modifying those scripts.
safe_main_reload_present = bool(safe_primitives_reloading_model)

core_change_required = False

integration_ready = bool(
    factory_resolved
    and predictor_resolved
    and resolved_predictor["no_reload"]
)

if integration_ready:
    integration_mode = (
        "TERMINAL_RUNNER_OWNS_ADAPTER_AND_BINDS_EXISTING_FACTORY_PREDICTOR_"
        "VIA_CLOSURES_NO_CORE_SOURCE_CHANGE"
    )
else:
    integration_mode = "UNRESOLVED"

# ------------------------------------------------------------------
# 9. Tests and source-change boundary for next stage.
# ------------------------------------------------------------------
integration_test_requirements = [
    "factory_is_called_exactly_once_across_two_terminal_rounds",
    "predictor_receives_same_backend_identity_across_two_terminal_rounds",
    "predictor_does_not_reload_esmfold_model",
    "terminal_runner_does_not_call_run_production_learning_cycle_main",
    "terminal_runner_does_not_load_learning_cycle_config",
    "terminal_runner_writes_terminal_evaluations_artifact",
    "adapter_is_closed_in_finally_or_context_manager",
    "no_mcts_backup_training_or_promotion_inside_terminal_runner",
]

if integration_ready:
    classification = (
        "EXACT_SAFE_ESMFOLD_FACTORY_AND_NO_RELOAD_PREDICTOR_RESOLVED_"
        "RUN_SCOPED_ADAPTER_INTEGRATION_READY_WITH_CLOSURE_BINDING_"
        "NO_CORE_SOURCE_CHANGE_REQUIRED"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R26_BACKUP_AND_IMPLEMENT_MINIMAL_CONTROLLED_"
        "TERMINAL_ONLY_ENTRYPOINT_WITH_RUN_SCOPED_ESMFOLD_ADAPTER"
    )
else:
    missing = []
    if not factory_resolved:
        missing.append("FACTORY")
    if not predictor_resolved:
        missing.append("PREDICTOR")
    classification = (
        "SAFE_ESMFOLD_FACTORY_PREDICTOR_INTEGRATION_REMAINS_AMBIGUOUS_"
        "REQUIRES_FOCUSED_LOWER_LEVEL_API_AUDIT_"
        + "_".join(missing)
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R26_AUDIT_AMBIGUOUS_ESMFOLD_FACTORY_"
        "PREDICTOR_CANDIDATES"
    )

# ------------------------------------------------------------------
# 10. Output.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## MODULE PROFILES ########\n"
    + json.dumps(
        [
            {
                "path": p["path"],
                "sha256": p["sha256"],
                "module": p["module"],
                "module_model_loads": p["module_model_loads"],
                "functions": p["functions"],
                "classes": p["classes"],
            }
            for p in profiles
        ],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SAFE PRIMITIVE PROFILES ########\n"
    + json.dumps(
        [
            {
                "path": p["path"],
                "sha256": p["sha256"],
                "module": p["module"],
                "functions": p["functions"],
            }
            for p in safe_profiles
        ],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## FACTORY CANDIDATES ########\n"
    + json.dumps(factory_candidates, indent=2, sort_keys=True, default=str)
    + "\n\n######## PREDICTOR CANDIDATES ########\n"
    + json.dumps(predictor_candidates, indent=2, sort_keys=True, default=str)
    + "\n\n######## SAFE ESMFOLD CALLS ########\n"
    + json.dumps(safe_esmfold_calls, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R25",
    "status": "PASS",
    "classification": classification,
    "adapter_sha256": adapter_sha,
    "adapter_test_sha256": adapter_test_sha,
    "canonical_module_count": len(profiles),
    "selected_safe_primitive_count": len(safe_profiles),
    "factory_candidate_count": len(factory_candidates),
    "compatible_factory_count": len(compatible_factories),
    "factory_resolved": factory_resolved,
    "resolved_factory": resolved_factory,
    "predictor_candidate_count": len(predictor_candidates),
    "compatible_predictor_count": len(compatible_predictors),
    "predictor_resolved": predictor_resolved,
    "resolved_predictor": resolved_predictor,
    "factory_closure_required": factory_closure_required,
    "predictor_direct_adapter_compatible": predictor_direct_adapter_compatible,
    "predictor_closure_required": predictor_closure_required,
    "predictor_extra_required_args": predictor_extra_required,
    "safe_primitives_reloading_model": safe_primitives_reloading_model,
    "safe_primitives_with_injected_model": safe_primitives_with_injected_model,
    "safe_main_reload_present": safe_main_reload_present,
    "integration_ready": integration_ready,
    "integration_mode": integration_mode,
    "core_source_change_required": core_change_required,
    "integration_test_requirements": integration_test_requirements,
    "proposed_terminal_entrypoint":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
    "proposed_terminal_test":
        "tests/unit/run/test_controlled_terminal_only_evaluation.py",
    "execution_started": False,
    "source_modified": False,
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

def small_callable(rec: dict[str, Any] | None) -> dict[str, Any] | None:
    if rec is None:
        return None
    return {
        "path": rec["path"],
        "sha256": rec["sha256"],
        "module": rec["module"],
        "symbol": rec["symbol"],
        "arguments": rec["arguments"],
        "return_annotation": rec["return_annotation"],
    }

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"ADAPTER_SHA256={adapter_sha}",
        f"CANONICAL_MODULE_COUNT={len(profiles)}",
        f"SELECTED_SAFE_PRIMITIVE_COUNT={len(safe_profiles)}",
        f"FACTORY_CANDIDATE_COUNT={len(factory_candidates)}",
        f"COMPATIBLE_FACTORY_COUNT={len(compatible_factories)}",
        f"FACTORY_RESOLVED={'true' if factory_resolved else 'false'}",
        "RESOLVED_FACTORY="
        + json.dumps(small_callable(resolved_factory), sort_keys=True, separators=(",", ":")),
        f"PREDICTOR_CANDIDATE_COUNT={len(predictor_candidates)}",
        f"COMPATIBLE_PREDICTOR_COUNT={len(compatible_predictors)}",
        f"PREDICTOR_RESOLVED={'true' if predictor_resolved else 'false'}",
        "RESOLVED_PREDICTOR="
        + json.dumps(small_callable(resolved_predictor), sort_keys=True, separators=(",", ":")),
        f"FACTORY_CLOSURE_REQUIRED={'true' if factory_closure_required else 'false'}",
        f"PREDICTOR_DIRECT_ADAPTER_COMPATIBLE={'true' if predictor_direct_adapter_compatible else 'false'}",
        f"PREDICTOR_CLOSURE_REQUIRED={'true' if predictor_closure_required else 'false'}",
        "PREDICTOR_EXTRA_REQUIRED_ARGS="
        + json.dumps(predictor_extra_required, separators=(",", ":")),
        f"SAFE_MAIN_RELOAD_PRESENT={'true' if safe_main_reload_present else 'false'}",
        "SAFE_PRIMITIVES_RELOADING_MODEL="
        + json.dumps(safe_primitives_reloading_model, separators=(",", ":")),
        f"INTEGRATION_READY={'true' if integration_ready else 'false'}",
        f"INTEGRATION_MODE={integration_mode}",
        "CORE_SOURCE_CHANGE_REQUIRED=false",
        "TERMINAL_ENTRYPOINT_TARGET=scripts/run/run_controlled_terminal_only_evaluation.py",
        "TERMINAL_ENTRYPOINT_TEST=tests/unit/run/test_controlled_terminal_only_evaluation.py",
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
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
  echo "===== R8C13_R25 FAILURE ====="
  tail -300 "$LOG"
  fail "$rc" "SAFE_ESMFOLD_FACTORY_PREDICTOR_INTEGRATION_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ADAPTER_SHA256|CANONICAL_MODULE_COUNT|SELECTED_SAFE_PRIMITIVE_COUNT|FACTORY_CANDIDATE_COUNT|COMPATIBLE_FACTORY_COUNT|FACTORY_RESOLVED|RESOLVED_FACTORY|PREDICTOR_CANDIDATE_COUNT|COMPATIBLE_PREDICTOR_COUNT|PREDICTOR_RESOLVED|RESOLVED_PREDICTOR|FACTORY_CLOSURE_REQUIRED|PREDICTOR_DIRECT_ADAPTER_COMPATIBLE|PREDICTOR_CLOSURE_REQUIRED|PREDICTOR_EXTRA_REQUIRED_ARGS|SAFE_MAIN_RELOAD_PRESENT|SAFE_PRIMITIVES_RELOADING_MODEL|INTEGRATION_READY|INTEGRATION_MODE|CORE_SOURCE_CHANGE_REQUIRED|TERMINAL_ENTRYPOINT_TARGET|TERMINAL_ENTRYPOINT_TEST|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
