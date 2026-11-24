#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R26"
TMP_ROOT="/tmp/a_x"

R25_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R25_factory_predictor_integration.json"
R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"

R25_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R25_audit_exact_safe_esmfold_factory_predictor_integration.sh"
R25_SCRIPT_SHA="9cec6213cb8517f008341ecd38aa1eeb28570a252720bad63b64ba7f223cb249"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

ESMFOLD_BATCH="$PROJECT/src/foldbindrl/workers/esmfold_batch.py"
PORTFOLIO_BRIDGE="$PROJECT/src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
TERMINAL_ESMFOLD="$PROJECT/src/foldbindrl/workers/terminal_esmfold.py"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_object_flow_api_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_object_flow_api_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_object_flow_api_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_object_flow_api_audit_excerpts.txt"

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
  "$R25_REPORT" "$R24_REPORT" "$R25_SCRIPT" "$ADAPTER" \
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
  "$R25_REPORT" "$R24_REPORT" \
  "$R25_SCRIPT" "$R25_SCRIPT_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$ESMFOLD_BATCH" "$PORTFOLIO_BRIDGE" "$TERMINAL_ESMFOLD" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r25_report_s, r24_report_s,
    r25_script_s, r25_script_sha,
    adapter_s, adapter_sha,
    esmfold_batch_s, portfolio_bridge_s, terminal_esmfold_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R25_REPORT = Path(r25_report_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
R25_SCRIPT = Path(r25_script_s).resolve()
ADAPTER = Path(adapter_s).resolve()
MODULES = [
    Path(esmfold_batch_s).resolve(),
    Path(portfolio_bridge_s).resolve(),
    Path(terminal_esmfold_s).resolve(),
]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

# Constructor patterns are deliberately narrow. The previous R25 audit treated
# any occurrence of "esmfold" as a model load and therefore misclassified
# validate_sequence(). R26 requires an actual constructor call assigned to an
# object variable.
CONSTRUCTOR_PATTERNS = (
    "esm.pretrained.esmfold_v1",
    "pretrained.esmfold_v1",
    "esmfold_v1",
    "esmforproteinfolding.from_pretrained",
    "automodel.from_pretrained",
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
    "cpu",
    "half",
    "float",
    "set_chunk_size",
}

MODELISH_ARG_TOKENS = (
    "model",
    "backend",
    "esmfold",
    "folding_model",
)

REQUESTISH_ARG_TOKENS = (
    "sequence",
    "sequences",
    "request",
    "batch",
    "items",
    "candidates",
)

FORBIDDEN_SIDE_EFFECT_TOKENS = (
    "optimizer.step",
    ".backward(",
    "promotion",
    "promote",
    "registry",
    "stage17",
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
        raise BoundaryError(
            f"{label}_SHA_DIFFERS:{observed}:{expected}"
        )

def load_json(path: Path) -> dict[str, Any]:
    obj = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(obj, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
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

def target_names(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, (ast.Tuple, ast.List)):
        out = []
        for elt in node.elts:
            out.extend(target_names(elt))
        return out
    return []

def constructor_call(node: ast.AST) -> bool:
    if not isinstance(node, ast.Call):
        return False
    name = callable_name(node.func).lower()
    text = name
    return any(pattern in text for pattern in CONSTRUCTOR_PATTERNS)

def method_call_parts(node: ast.Call) -> tuple[str, str]:
    if isinstance(node.func, ast.Attribute):
        receiver = callable_name(node.func.value)
        return receiver, node.func.attr
    return "", callable_name(node.func)

def argument_records(
    text: str,
    fn: ast.FunctionDef | ast.AsyncFunctionDef,
) -> list[dict[str, Any]]:
    args = list(fn.args.posonlyargs) + list(fn.args.args)
    defaults = [None] * (len(args) - len(fn.args.defaults)) + list(fn.args.defaults)
    out = []
    for arg, default in zip(args, defaults):
        out.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation)
            if arg.annotation else None,
            "default": source_segment(text, default)
            if default is not None else None,
            "required": default is None,
            "kwonly": False,
        })
    for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults):
        out.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation)
            if arg.annotation else None,
            "default": source_segment(text, default)
            if default is not None else None,
            "required": default is None,
            "kwonly": True,
        })
    return out

def simple_alias_fixpoint(
    fn: ast.FunctionDef | ast.AsyncFunctionDef,
    seed: set[str],
) -> set[str]:
    aliases = set(seed)
    changed = True
    while changed:
        changed = False
        for node in ast.walk(fn):
            if not isinstance(node, ast.Assign):
                continue
            if len(node.targets) != 1:
                continue
            target = node.targets[0]
            if not isinstance(target, ast.Name):
                continue
            if isinstance(node.value, ast.Name) and node.value.id in aliases:
                if target.id not in aliases:
                    aliases.add(target.id)
                    changed = True
    return aliases

def parse_function(
    path: Path,
    text: str,
    fn: ast.FunctionDef | ast.AsyncFunctionDef,
) -> dict[str, Any]:
    args = argument_records(text, fn)
    arg_names = [a["name"] for a in args]
    model_args = {
        name for name in arg_names
        if any(tok in name.lower() for tok in MODELISH_ARG_TOKENS)
    }
    request_args = {
        name for name in arg_names
        if any(tok in name.lower() for tok in REQUESTISH_ARG_TOKENS)
    }

    constructor_assignments = []
    constructor_vars = set()
    return_records = []
    global_names = set()
    nonlocal_names = set()

    for node in ast.walk(fn):
        if isinstance(node, ast.Global):
            global_names.update(node.names)
        elif isinstance(node, ast.Nonlocal):
            nonlocal_names.update(node.names)
        elif isinstance(node, ast.Assign):
            if constructor_call(node.value):
                names = []
                for target in node.targets:
                    names.extend(target_names(target))
                constructor_vars.update(names)
                constructor_assignments.append({
                    "line": int(node.lineno),
                    "targets": names,
                    "constructor": callable_name(node.value.func),
                    "text": source_segment(text, node)[:1800],
                })
        elif isinstance(node, ast.AnnAssign):
            if node.value is not None and constructor_call(node.value):
                names = target_names(node.target)
                constructor_vars.update(names)
                constructor_assignments.append({
                    "line": int(node.lineno),
                    "targets": names,
                    "constructor": callable_name(node.value.func),
                    "text": source_segment(text, node)[:1800],
                })
        elif isinstance(node, ast.Return):
            return_records.append({
                "line": int(node.lineno),
                "text": source_segment(text, node.value)[:1600]
                if node.value is not None else "",
                "names": (
                    [node.value.id]
                    if isinstance(node.value, ast.Name)
                    else []
                ),
            })

    owned_model_vars = simple_alias_fixpoint(fn, constructor_vars)
    injected_model_vars = simple_alias_fixpoint(fn, model_args)
    all_model_vars = owned_model_vars | injected_model_vars

    setup_calls = []
    predict_calls = []
    other_model_calls = []
    model_arg_calls = []

    for node in ast.walk(fn):
        if not isinstance(node, ast.Call):
            continue
        receiver, method = method_call_parts(node)
        root = receiver.split(".")[0] if receiver else ""
        call_text = source_segment(text, node)

        if root in all_model_vars:
            rec = {
                "line": int(node.lineno),
                "receiver": receiver,
                "method": method,
                "text": call_text[:1800],
                "owned_model": root in owned_model_vars,
                "injected_model": root in injected_model_vars,
            }
            if method in MODEL_SETUP_METHODS:
                setup_calls.append(rec)
            elif method in PREDICT_METHODS:
                predict_calls.append(rec)
            else:
                other_model_calls.append(rec)

        # Detect helper(model, sequence) style, where model is passed as an arg
        # rather than used as a receiver.
        arg_names_used = [
            arg.id for arg in node.args if isinstance(arg, ast.Name)
        ]
        if any(name in all_model_vars for name in arg_names_used):
            model_arg_calls.append({
                "line": int(node.lineno),
                "call": callable_name(node.func),
                "model_args_used": sorted(
                    set(arg_names_used) & all_model_vars
                ),
                "text": call_text[:1800],
            })

    returns_owned_model = any(
        set(rec["names"]) & owned_model_vars for rec in return_records
    )
    returns_injected_model = any(
        set(rec["names"]) & injected_model_vars for rec in return_records
    )

    body = source_segment(text, fn)
    forbidden_hits = [
        tok for tok in FORBIDDEN_SIDE_EFFECT_TOKENS
        if tok in body.lower()
    ]

    factory_semantic = bool(
        constructor_assignments
        and returns_owned_model
        and not forbidden_hits
        and not global_names
        and not nonlocal_names
    )

    predictor_semantic = bool(
        injected_model_vars
        and predict_calls
        and not constructor_assignments
        and not forbidden_hits
    )

    monolithic_load_predict = bool(
        constructor_assignments
        and predict_calls
        and any(call["owned_model"] for call in predict_calls)
        and not forbidden_hits
    )

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_name(path),
        "symbol": fn.name,
        "line": int(fn.lineno),
        "end_line": int(getattr(fn, "end_lineno", fn.lineno)),
        "arguments": args,
        "model_args": sorted(model_args),
        "request_args": sorted(request_args),
        "constructor_assignments": constructor_assignments,
        "constructor_vars": sorted(constructor_vars),
        "owned_model_vars": sorted(owned_model_vars),
        "injected_model_vars": sorted(injected_model_vars),
        "setup_calls": setup_calls,
        "predict_calls": predict_calls,
        "other_model_calls": other_model_calls,
        "model_arg_calls": model_arg_calls,
        "returns": return_records,
        "returns_owned_model": returns_owned_model,
        "returns_injected_model": returns_injected_model,
        "global_names": sorted(global_names),
        "nonlocal_names": sorted(nonlocal_names),
        "forbidden_hits": forbidden_hits,
        "factory_semantic": factory_semantic,
        "predictor_semantic": predictor_semantic,
        "monolithic_load_predict": monolithic_load_predict,
    }

def parse_module(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    functions = []
    module_constructor_assignments = []

    for node in tree.body:
        if isinstance(node, ast.Assign) and constructor_call(node.value):
            names = []
            for target in node.targets:
                names.extend(target_names(target))
            module_constructor_assignments.append({
                "line": int(node.lineno),
                "targets": names,
                "constructor": callable_name(node.value.func),
                "text": source_segment(text, node)[:1800],
            })
        elif isinstance(node, ast.AnnAssign):
            if node.value is not None and constructor_call(node.value):
                module_constructor_assignments.append({
                    "line": int(node.lineno),
                    "targets": target_names(node.target),
                    "constructor": callable_name(node.value.func),
                    "text": source_segment(text, node)[:1800],
                })

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            functions.append(parse_function(path, text, node))

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_name(path),
        "module_constructor_assignments": module_constructor_assignments,
        "functions": functions,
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
    for path in PY_FILES:
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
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
            name = callable_name(node.func)
            tail = name.split(".")[-1] if name else ""
            if tail != symbol and tail not in local_names:
                continue
            out.append({
                "path": str(path.relative_to(PROJECT)),
                "line": int(node.lineno),
                "call_name": name,
                "arg_count": len(node.args),
                "keyword_names": sorted(
                    kw.arg for kw in node.keywords if kw.arg
                ),
                "text": source_segment(text, node)[:2000],
            })
    return out

def tests_for(module: str | None, symbol: str) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []
    hits = []
    for path in root.rglob("*.py"):
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        if symbol not in text and (not module or module not in text):
            continue
        assertions = [
            line.strip()
            for line in text.splitlines()
            if line.strip().startswith("assert ")
            or "pytest.raises" in line
        ]
        hits.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:25],
        })
    return hits

# ------------------------------------------------------------------
# 1. Exact prerequisites.
# ------------------------------------------------------------------
require_sha(R25_SCRIPT, r25_script_sha, "R25_SCRIPT")
require_sha(ADAPTER, adapter_sha, "RUN_SCOPED_ADAPTER")

r25 = load_json(R25_REPORT)
r24 = load_json(R24_REPORT)

if r25.get("status") != "PASS":
    raise BoundaryError("R25_NOT_PASS")
if r25.get("predictor_resolved") is not False:
    raise BoundaryError("R25_PREDICTOR_UNEXPECTEDLY_RESOLVED")
if r25.get("integration_ready") is not False:
    raise BoundaryError("R25_INTEGRATION_UNEXPECTEDLY_READY")
if r24.get("status") != "PASS":
    raise BoundaryError("R24_NOT_PASS")
if r24.get("adapter_sha256") != adapter_sha:
    raise BoundaryError("R24_ADAPTER_SHA_DIFFERS")
if r24.get("referenced_core_unchanged") is not True:
    raise BoundaryError("R24_REFERENCED_CORE_NOT_UNCHANGED")

# Freeze current source identities to R24's audited pre-change source set.
core_before = r24.get("referenced_core_before")
if not isinstance(core_before, dict):
    raise BoundaryError("R24_REFERENCED_CORE_BEFORE_MISSING")
for rel, expected in core_before.items():
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"R24_CORE_PATH_MISSING:{rel}")
    require_sha(path, expected, f"R24_CORE:{rel}")

# ------------------------------------------------------------------
# 2. Prove R25's resolved factory is a false positive or real constructor.
# ------------------------------------------------------------------
r25_factory = r25.get("resolved_factory")
r25_factory_semantic = None
if isinstance(r25_factory, dict):
    rel = r25_factory.get("path")
    symbol = r25_factory.get("symbol")
    if isinstance(rel, str) and isinstance(symbol, str):
        path = PROJECT / rel
        if path.is_file():
            profile = parse_module(path)
            for fn in profile["functions"]:
                if fn["symbol"] == symbol:
                    r25_factory_semantic = fn
                    break

r25_factory_false_positive = bool(
    r25_factory_semantic is not None
    and not r25_factory_semantic["factory_semantic"]
)

# ------------------------------------------------------------------
# 3. Object-flow analysis for exact APIs.
# ------------------------------------------------------------------
profiles = [parse_module(path) for path in MODULES]

factory_candidates = []
predictor_candidates = []
monolithic_candidates = []
module_global_model_loads = []

for profile in profiles:
    module_global_model_loads.extend(
        {
            "path": profile["path"],
            "sha256": profile["sha256"],
            **rec,
        }
        for rec in profile["module_constructor_assignments"]
    )

    for fn in profile["functions"]:
        enriched = {
            **fn,
            "callsites": callsites(fn["module"], fn["symbol"]),
            "tests": tests_for(fn["module"], fn["symbol"]),
        }
        if fn["factory_semantic"]:
            factory_candidates.append(enriched)
        if fn["predictor_semantic"]:
            predictor_candidates.append(enriched)
        if fn["monolithic_load_predict"]:
            monolithic_candidates.append(enriched)

# Rank exact candidates only after semantic proof.
def factory_rank(rec: dict[str, Any]) -> tuple[Any, ...]:
    return (
        0 if rec["path"] == "src/foldbindrl/workers/esmfold_batch.py" else 1,
        0 if rec["tests"] else 1,
        0 if rec["callsites"] else 1,
        len([a for a in rec["arguments"] if a["required"]]),
        rec["symbol"],
    )

def predictor_rank(rec: dict[str, Any]) -> tuple[Any, ...]:
    return (
        0 if rec["path"] == "src/foldbindrl/workers/esmfold_batch.py" else 1,
        0 if rec["tests"] else 1,
        0 if rec["callsites"] else 1,
        len([a for a in rec["arguments"] if a["required"]]),
        rec["symbol"],
    )

factory_candidates.sort(key=factory_rank)
predictor_candidates.sort(key=predictor_rank)

def unique_best(candidates, rank_fn):
    if not candidates:
        return None
    if len(candidates) == 1:
        return candidates[0]
    if rank_fn(candidates[0]) < rank_fn(candidates[1]):
        return candidates[0]
    return None

resolved_factory = unique_best(factory_candidates, factory_rank)
resolved_predictor = unique_best(predictor_candidates, predictor_rank)

factory_resolved = resolved_factory is not None
predictor_resolved = resolved_predictor is not None

# ------------------------------------------------------------------
# 4. If no separated API exists, identify exact monolithic refactor boundary.
# ------------------------------------------------------------------
refactor_candidates = []
for rec in monolithic_candidates:
    constructor_lines = sorted(
        item["line"] for item in rec["constructor_assignments"]
    )
    predict_lines = sorted(
        item["line"] for item in rec["predict_calls"]
        if item["owned_model"]
    )

    refactor_candidates.append({
        "path": rec["path"],
        "sha256": rec["sha256"],
        "module": rec["module"],
        "symbol": rec["symbol"],
        "line": rec["line"],
        "end_line": rec["end_line"],
        "arguments": rec["arguments"],
        "constructor_assignments": rec["constructor_assignments"],
        "setup_calls": rec["setup_calls"],
        "predict_calls": rec["predict_calls"],
        "returns": rec["returns"],
        "constructor_lines": constructor_lines,
        "predict_lines": predict_lines,
        "callsites": rec["callsites"],
        "tests": rec["tests"],
        "forbidden_hits": rec["forbidden_hits"],
        "safe_to_refactor": not rec["forbidden_hits"],
    })

# Prefer canonical batch implementation with tests/callsites.
refactor_candidates.sort(
    key=lambda rec: (
        0 if rec["path"] == "src/foldbindrl/workers/esmfold_batch.py" else 1,
        0 if rec["tests"] else 1,
        0 if rec["callsites"] else 1,
        rec["symbol"],
    )
)

resolved_refactor = refactor_candidates[0] if refactor_candidates else None

# We only authorize a future minimal core refactor if the monolithic function is
# exact, tested, has real constructor+predict dataflow, and has no forbidden
# training/promotion/registry semantics.
refactor_boundary_ready = bool(
    resolved_refactor
    and resolved_refactor["safe_to_refactor"]
    and resolved_refactor["constructor_lines"]
    and resolved_refactor["predict_lines"]
    and resolved_refactor["tests"]
)

# ------------------------------------------------------------------
# 5. Decision.
# ------------------------------------------------------------------
if factory_resolved and predictor_resolved:
    classification = (
        "OBJECT_FLOW_AUDIT_RESOLVED_TRUE_ESMFOLD_FACTORY_AND_MODEL_INJECTED_"
        "NO_RELOAD_PREDICTOR_R25_FACTORY_FALSE_POSITIVE_CORRECTED_READY_FOR_"
        "TERMINAL_ONLY_ENTRYPOINT_INTEGRATION"
    )
    core_refactor_required = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R27_BACKUP_AND_IMPLEMENT_MINIMAL_CONTROLLED_"
        "TERMINAL_ONLY_ENTRYPOINT_WITH_EXACT_ESMFOLD_FACTORY_PREDICTOR"
    )

elif refactor_boundary_ready:
    classification = (
        "R25_FACTORY_CONFIRMED_FALSE_POSITIVE_NO_SEPARATED_MODEL_INJECTED_"
        "PREDICTOR_EXISTS_TRUE_ESMFOLD_LOAD_AND_PREDICT_ARE_MONOLITHIC_"
        "MINIMAL_BEHAVIOR_PRESERVING_ESMFOLD_BATCH_REFACTOR_BOUNDARY_READY"
    )
    core_refactor_required = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R27_BACKUP_AND_REFACTOR_ESMFOLD_BATCH_INTO_"
        "LOAD_BACKEND_AND_PREDICT_WITH_BACKEND_WITH_REGRESSION_TESTS"
    )

else:
    classification = (
        "R25_FACTORY_CONFIRMED_FALSE_POSITIVE_AND_NO_SAFE_EXACT_SEPARATED_"
        "OR_MONOLITHIC_ESMFOLD_OBJECT_FLOW_BOUNDARY_PROVEN_REQUIRES_FOCUSED_"
        "SOURCE_EXCERPT_AUDIT"
    )
    core_refactor_required = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R27_AUDIT_EXACT_ESMFOLD_MODEL_CONSTRUCTION_"
        "AND_PREDICTION_SOURCE_EXCERPTS"
    )

# ------------------------------------------------------------------
# 6. Compact summaries.
# ------------------------------------------------------------------
def summarize(rec: dict[str, Any] | None) -> dict[str, Any] | None:
    if rec is None:
        return None
    return {
        "path": rec["path"],
        "sha256": rec["sha256"],
        "module": rec["module"],
        "symbol": rec["symbol"],
        "line": rec["line"],
        "end_line": rec["end_line"],
        "arguments": rec["arguments"],
        "constructor_assignments": rec.get("constructor_assignments", []),
        "predict_calls": rec.get("predict_calls", []),
        "returns": rec.get("returns", []),
    }

EXCERPTS.write_text(
    "######## R25 RESOLVED FACTORY SEMANTIC RECHECK ########\n"
    + json.dumps(r25_factory_semantic, indent=2, sort_keys=True, default=str)
    + "\n\n######## MODULE OBJECT-FLOW PROFILES ########\n"
    + json.dumps(profiles, indent=2, sort_keys=True, default=str)
    + "\n\n######## TRUE FACTORY CANDIDATES ########\n"
    + json.dumps(factory_candidates, indent=2, sort_keys=True, default=str)
    + "\n\n######## TRUE PREDICTOR CANDIDATES ########\n"
    + json.dumps(predictor_candidates, indent=2, sort_keys=True, default=str)
    + "\n\n######## MONOLITHIC LOAD+PREDICT CANDIDATES ########\n"
    + json.dumps(refactor_candidates, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R26",
    "status": "PASS",
    "classification": classification,
    "r25_factory_false_positive": r25_factory_false_positive,
    "r25_factory_semantic_recheck": r25_factory_semantic,
    "module_global_model_load_count": len(module_global_model_loads),
    "module_global_model_loads": module_global_model_loads,
    "true_factory_candidate_count": len(factory_candidates),
    "factory_resolved": factory_resolved,
    "resolved_factory": resolved_factory,
    "true_predictor_candidate_count": len(predictor_candidates),
    "predictor_resolved": predictor_resolved,
    "resolved_predictor": resolved_predictor,
    "monolithic_load_predict_count": len(refactor_candidates),
    "monolithic_load_predict_candidates": refactor_candidates,
    "refactor_boundary_ready": refactor_boundary_ready,
    "resolved_refactor_boundary": resolved_refactor,
    "core_esmfold_refactor_required": core_refactor_required,
    "adapter_source_modified": False,
    "core_source_modified": False,
    "execution_started": False,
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
        f"R25_FACTORY_FALSE_POSITIVE={'true' if r25_factory_false_positive else 'false'}",
        f"MODULE_GLOBAL_MODEL_LOAD_COUNT={len(module_global_model_loads)}",
        f"TRUE_FACTORY_CANDIDATE_COUNT={len(factory_candidates)}",
        f"FACTORY_RESOLVED={'true' if factory_resolved else 'false'}",
        "RESOLVED_FACTORY="
        + json.dumps(summarize(resolved_factory), sort_keys=True, separators=(",", ":")),
        f"TRUE_PREDICTOR_CANDIDATE_COUNT={len(predictor_candidates)}",
        f"PREDICTOR_RESOLVED={'true' if predictor_resolved else 'false'}",
        "RESOLVED_PREDICTOR="
        + json.dumps(summarize(resolved_predictor), sort_keys=True, separators=(",", ":")),
        f"MONOLITHIC_LOAD_PREDICT_COUNT={len(refactor_candidates)}",
        "RESOLVED_MONOLITHIC_BOUNDARY="
        + json.dumps(
            {
                "path": resolved_refactor["path"],
                "sha256": resolved_refactor["sha256"],
                "module": resolved_refactor["module"],
                "symbol": resolved_refactor["symbol"],
                "line": resolved_refactor["line"],
                "end_line": resolved_refactor["end_line"],
                "constructor_lines": resolved_refactor["constructor_lines"],
                "predict_lines": resolved_refactor["predict_lines"],
                "test_count": len(resolved_refactor["tests"]),
                "callsite_count": len(resolved_refactor["callsites"]),
            }
            if resolved_refactor else None,
            sort_keys=True,
            separators=(",", ":"),
        ),
        f"REFACTOR_BOUNDARY_READY={'true' if refactor_boundary_ready else 'false'}",
        f"CORE_ESMFOLD_REFACTOR_REQUIRED={'true' if core_refactor_required else 'false'}",
        "ADAPTER_SOURCE_MODIFIED=false",
        "CORE_SOURCE_MODIFIED=false",
        "EXECUTION_STARTED=false",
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
  echo "===== R8C13_R26 FAILURE ====="
  tail -320 "$LOG"
  fail "$rc" "ESMFOLD_OBJECT_FLOW_API_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R25_FACTORY_FALSE_POSITIVE|MODULE_GLOBAL_MODEL_LOAD_COUNT|TRUE_FACTORY_CANDIDATE_COUNT|FACTORY_RESOLVED|RESOLVED_FACTORY|TRUE_PREDICTOR_CANDIDATE_COUNT|PREDICTOR_RESOLVED|RESOLVED_PREDICTOR|MONOLITHIC_LOAD_PREDICT_COUNT|RESOLVED_MONOLITHIC_BOUNDARY|REFACTOR_BOUNDARY_READY|CORE_ESMFOLD_REFACTOR_REQUIRED|ADAPTER_SOURCE_MODIFIED|CORE_SOURCE_MODIFIED|EXECUTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
