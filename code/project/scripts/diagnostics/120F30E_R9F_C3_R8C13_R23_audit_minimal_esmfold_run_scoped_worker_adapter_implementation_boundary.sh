#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R23"
TMP_ROOT="/tmp/a_x"

R22_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R22_esmfold_run_scoped_worker_boundary.json"
R22_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R22_audit_esmfold_run_scoped_worker_lifecycle_and_thin_adapter_boundary.sh"
R22_SCRIPT_SHA="a78b8d8edb7104dd07f0c5c2a9d7b9f72985bb91d1e6c1cbd1ccc90560bc321a"

R21_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R21_alternate_safe_terminal_primitive_chain.json"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_adapter_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_adapter_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_adapter_boundary.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_adapter_boundary_excerpts.txt"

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

for p in "$R22_REPORT" "$R22_SCRIPT" "$R21_REPORT" "$MINCFG_AUTH" "$PREEXEC_AUTH"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R22_REPORT" \
  "$R22_SCRIPT" "$R22_SCRIPT_SHA" \
  "$R21_REPORT" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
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
    r22_report_s,
    r22_script_s, r22_script_sha,
    r21_report_s,
    mincfg_s, mincfg_sha,
    preexec_s, preexec_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R22_REPORT = Path(r22_report_s).resolve()
R22_SCRIPT = Path(r22_script_s).resolve()
R21_REPORT = Path(r21_report_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PREEXEC = Path(preexec_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CANONICAL_PATHS = [
    PROJECT / "src/foldbindrl/workers/esmfold_batch.py",
    PROJECT / "src/foldbindrl/mcts/portfolio_esmfold_bridge.py",
    PROJECT / "src/foldbindrl/workers/terminal_esmfold.py",
]

ESMFOLD_TOKENS = ("esmfold", "esm_fold", "esm-fold")
MODEL_LOAD_TOKENS = (
    "from_pretrained",
    "load_model",
    "load_state_dict",
    "esmfold",
    "model.eval",
    "model.to",
)
PROCESS_START_NAMES = (
    "subprocess.Popen",
    "asyncio.create_subprocess_exec",
    "asyncio.create_subprocess_shell",
    "multiprocessing.Process",
)
PROCESS_RUN_NAMES = (
    "subprocess.run",
    "subprocess.check_call",
    "subprocess.check_output",
)
STOP_TOKENS = (
    ".terminate(",
    ".kill(",
    ".wait(",
    "shutdown",
    "cleanup",
    "close",
    "teardown",
)
SERVER_TOKENS = (
    "fastapi",
    "flask",
    "uvicorn",
    "http.server",
    "socketserver",
    "aiohttp.web",
)
CLIENT_TOKENS = (
    "requests.",
    "httpx.",
    "urllib.request",
    "aiohttp.client",
)
BROAD_KILL_TOKENS = (
    "pkill",
    "killall",
    "fuser -k",
    "kill -9",
    "taskkill",
)
PORT_TOKENS = ("port", "host", "endpoint", "url")
HEALTH_TOKENS = ("health", "ready", "ping", "status")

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
            # Stop at the containing callable.
            return False
        cur = parents.get(id(cur))
    return False

def containing_function(node: ast.AST, parents: dict[int, ast.AST]) -> str | None:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur.name
        cur = parents.get(id(cur))
    return None

def annotations(text: str, fn: ast.FunctionDef | ast.AsyncFunctionDef) -> dict[str, Any]:
    args = []
    pos = list(fn.args.posonlyargs) + list(fn.args.args)
    defaults = [None] * (len(pos) - len(fn.args.defaults)) + list(fn.args.defaults)
    for arg, default in zip(pos, defaults):
        args.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation) if arg.annotation else None,
            "default": source_segment(text, default) if default is not None else None,
            "kwonly": False,
        })
    for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults):
        args.append({
            "name": arg.arg,
            "annotation": source_segment(text, arg.annotation) if arg.annotation else None,
            "default": source_segment(text, default) if default is not None else None,
            "kwonly": True,
        })
    return {
        "arguments": args,
        "return_annotation": source_segment(text, fn.returns) if fn.returns else None,
    }

def parse_module(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)
    low_all = text.lower()

    functions = []
    classes = []
    calls = []
    module_assignments = []
    process_start = []
    process_run = []
    process_stop = []
    model_load = []
    server_surfaces = []
    client_surfaces = []
    health_surfaces = []
    broad_kill = []
    context_managers = []
    finally_blocks = []

    for node in tree.body:
        if isinstance(node, (ast.Assign, ast.AnnAssign)):
            txt = source_segment(text, node)
            module_assignments.append({
                "line": int(node.lineno),
                "text": txt[:1800],
                "esmfold_related": any(t in txt.lower() for t in ESMFOLD_TOKENS),
                "model_load_related": any(t in txt.lower() for t in MODEL_LOAD_TOKENS),
            })

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            low = body.lower()
            sig = annotations(text, node)
            rec = {
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                **sig,
                "esmfold_related": any(t in low or t in node.name.lower() for t in ESMFOLD_TOKENS),
                "port_related": any(t in low or t in node.name.lower() for t in PORT_TOKENS),
                "health_related": any(t in low or t in node.name.lower() for t in HEALTH_TOKENS),
                "has_loop": any(isinstance(x, (ast.For, ast.While, ast.AsyncFor)) for x in ast.walk(node)),
                "has_finally": any(isinstance(x, ast.Try) and x.finalbody for x in ast.walk(node)),
            }
            functions.append(rec)

            decs = [source_segment(text, d) for d in node.decorator_list]
            if any("contextmanager" in d.lower() for d in decs):
                context_managers.append({
                    "symbol": node.name,
                    "line": int(node.lineno),
                    "decorators": decs,
                })

            if rec["health_related"]:
                health_surfaces.append(rec)

        elif isinstance(node, ast.ClassDef):
            body = source_segment(text, node)
            classes.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "esmfold_related": any(t in body.lower() or t in node.name.lower() for t in ESMFOLD_TOKENS),
                "methods": [
                    x.name for x in node.body
                    if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))
                ],
            })

        elif isinstance(node, ast.Try) and node.finalbody:
            finally_blocks.append({
                "line": int(node.lineno),
                "function": containing_function(node, parents),
                "finalbody": [source_segment(text, x)[:1400] for x in node.finalbody],
            })

        if not isinstance(node, ast.Call):
            continue

        name = callable_name(node.func) or ""
        txt = source_segment(text, node)
        low = f"{name} {txt}".lower()
        rec = {
            "line": int(node.lineno),
            "function": containing_function(node, parents),
            "inside_loop": inside_loop(node, parents),
            "name": name,
            "text": txt[:2000],
            "esmfold_related": any(t in low for t in ESMFOLD_TOKENS),
        }
        calls.append(rec)

        if any(name == n or name.endswith(n) for n in PROCESS_START_NAMES):
            process_start.append(rec)
        if any(name == n or name.endswith(n) for n in PROCESS_RUN_NAMES):
            process_run.append(rec)
        if any(t in low for t in STOP_TOKENS):
            process_stop.append(rec)
        if any(t in low for t in MODEL_LOAD_TOKENS):
            model_load.append(rec)
        if any(t in low for t in SERVER_TOKENS):
            server_surfaces.append(rec)
        if any(t in low for t in CLIENT_TOKENS):
            client_surfaces.append(rec)
        if any(t in low for t in BROAD_KILL_TOKENS):
            broad_kill.append(rec)

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "text": text,
        "low_text": low_all,
        "tree": tree,
        "functions": functions,
        "classes": classes,
        "calls": calls,
        "module_assignments": module_assignments,
        "process_start_calls": process_start,
        "process_run_calls": process_run,
        "process_stop_calls": process_stop,
        "model_load_calls": model_load,
        "server_surfaces": server_surfaces,
        "client_surfaces": client_surfaces,
        "health_surfaces": health_surfaces,
        "broad_kill_hits": broad_kill,
        "context_managers": context_managers,
        "finally_blocks": finally_blocks,
    }

def relevant_tests(paths: list[Path]) -> list[dict[str, Any]]:
    needles = set()
    for p in paths:
        needles.add(p.stem)
        try:
            rel = p.relative_to(PROJECT)
            if rel.parts and rel.parts[0] == "src":
                needles.add(".".join(rel.with_suffix("").parts[1:]))
        except Exception:
            pass

    hits = []
    root = PROJECT / "tests"
    if not root.exists():
        return hits

    for p in root.rglob("*.py"):
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        matched = sorted(n for n in needles if n and n in text)
        if not matched:
            continue
        assertions = [
            line.strip()
            for line in text.splitlines()
            if line.strip().startswith("assert ") or "pytest.raises" in line
        ]
        hits.append({
            "path": str(p.relative_to(PROJECT)),
            "sha256": sha256_file(p),
            "matched": matched,
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:30],
        })
    return hits

def history_files() -> list[Path]:
    roots = [PROJECT / "scripts", PROJECT / "docs", PROJECT / "tests"]
    out = []
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if p.is_file() and p.suffix.lower() in (".py", ".sh", ".md", ".txt"):
                try:
                    if p.stat().st_size <= 2_500_000:
                        out.append(p)
                except Exception:
                    pass
    return out

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
require_sha(R22_SCRIPT, r22_script_sha, "R22_SCRIPT")
require_sha(MINCFG, mincfg_sha, "MINCFG_AUTHORITY")
require_sha(PREEXEC, preexec_sha, "PREEXEC_AUTHORITY")

r22 = load_json(R22_REPORT)
r21 = load_json(R21_REPORT)
mincfg = load_json(MINCFG)
preexec = load_json(PREEXEC)

if r22.get("status") != "PASS":
    raise BoundaryError("R22_NOT_PASS")
if r22.get("exact_run_scoped_stack", {}).get("ready") is not False:
    raise BoundaryError("R22_EXACT_STACK_UNEXPECTEDLY_READY")
if r22.get("project_run_scoped_stack", {}).get("ready") is not False:
    raise BoundaryError("R22_PROJECT_STACK_UNEXPECTEDLY_READY")
if r22.get("thin_adapter_required") is not True:
    raise BoundaryError("R22_THIN_ADAPTER_NOT_REQUIRED")
if r22.get("adapter_target") != "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py":
    raise BoundaryError(f"R22_ADAPTER_TARGET_DIFFERS:{r22.get('adapter_target')}")
if r21.get("status") != "PASS" or r21.get("alternate_safe_chain_complete") is not True:
    raise BoundaryError("R21_SAFE_CHAIN_NOT_READY")
if mincfg.get("contract") != "minimal-terminal-config-authority-v1":
    raise BoundaryError("MINCFG_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if preexec.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("PREEXEC_DATAFLOW_NOT_PROVEN")

# ------------------------------------------------------------------
# 2. Freeze selected safe ESMFold primitive callsites.
# ------------------------------------------------------------------
selected_esmfold = r21.get("selected_safe_esmfold_primitives")
if not isinstance(selected_esmfold, list) or not selected_esmfold:
    raise BoundaryError("R21_SELECTED_SAFE_ESMFOLD_PRIMITIVES_MISSING")

safe_esmfold_records = []
for rec in selected_esmfold:
    if not isinstance(rec, dict):
        raise BoundaryError("R21_SELECTED_ESMFOLD_RECORD_INVALID")
    rel = rec.get("path")
    sha = rec.get("sha256")
    symbol = rec.get("symbol")
    if not all(isinstance(v, str) for v in (rel, sha, symbol)):
        raise BoundaryError("R21_SELECTED_ESMFOLD_FIELDS_INVALID")
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"R21_SELECTED_ESMFOLD_PATH_MISSING:{rel}")
    require_sha(path, sha, f"SELECTED_ESMFOLD_PRIMITIVE:{rel}")
    safe_esmfold_records.append({
        "path": rel,
        "sha256": sha,
        "symbol": symbol,
        "esmfold_calls": rec.get("esmfold_calls") or [],
    })

# ------------------------------------------------------------------
# 3. Exact canonical module audit.
# ------------------------------------------------------------------
canonical_profiles = []
for path in CANONICAL_PATHS:
    if path.is_file():
        canonical_profiles.append(parse_module(path))

if not canonical_profiles:
    raise BoundaryError("NO_CANONICAL_ESMFOLD_MODULES_FOUND")

# Include exact R22 profile paths that exist and are not canonical.
extra_paths = set()
for key in (
    "exact_run_scoped_stack",
    "project_run_scoped_stack",
):
    stack = r22.get(key)
    if not isinstance(stack, dict):
        continue
    for field in (
        "start_modules", "stop_modules", "predict_modules",
        "model_load_modules", "health_modules",
    ):
        for rel in stack.get(field, []) or []:
            if isinstance(rel, str):
                p = PROJECT / rel
                if p.is_file() and p not in CANONICAL_PATHS:
                    extra_paths.add(p.resolve())

extra_profiles = [parse_module(p) for p in sorted(extra_paths)]
profiles = canonical_profiles + extra_profiles

# ------------------------------------------------------------------
# 4. Classify current execution mode.
# ------------------------------------------------------------------
per_call_spawn_records = []
batch_spawn_records = []
persistent_protocol_records = []
inprocess_model_load_records = []
owned_cleanup_records = []
unsafe_cleanup_records = []

for prof in profiles:
    for rec in prof["process_start_calls"] + prof["process_run_calls"]:
        if rec["esmfold_related"]:
            if rec["inside_loop"]:
                per_call_spawn_records.append({
                    "path": prof["path"],
                    **rec,
                })
            else:
                batch_spawn_records.append({
                    "path": prof["path"],
                    **rec,
                })

    if prof["server_surfaces"] or prof["client_surfaces"]:
        persistent_protocol_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            "server_surface_count": len(prof["server_surfaces"]),
            "client_surface_count": len(prof["client_surfaces"]),
            "health_surface_count": len(prof["health_surfaces"]),
        })

    if prof["model_load_calls"]:
        inprocess_model_load_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            "model_load_calls": prof["model_load_calls"],
        })

    if prof["process_stop_calls"] or prof["finally_blocks"] or prof["context_managers"]:
        owned_cleanup_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            "process_stop_calls": prof["process_stop_calls"],
            "finally_blocks": prof["finally_blocks"],
            "context_managers": prof["context_managers"],
        })

    if prof["broad_kill_hits"]:
        unsafe_cleanup_records.append({
            "path": prof["path"],
            "sha256": prof["sha256"],
            "broad_kill_hits": prof["broad_kill_hits"],
        })

persistent_protocol_present = bool(
    any(r["server_surface_count"] for r in persistent_protocol_records)
    and any(r["client_surface_count"] for r in persistent_protocol_records)
)

direct_inprocess_model_api_present = bool(
    inprocess_model_load_records
    and any(
        fn["esmfold_related"]
        and any(t in fn["symbol"].lower() for t in ("predict", "infer", "fold"))
        for prof in profiles
        for fn in prof["functions"]
    )
)

# If only subprocess.run/CLI is present and no process handle is retained,
# model residency cannot survive across terminal evaluation rounds.
cli_batch_only = bool(
    batch_spawn_records
    and not persistent_protocol_present
    and not direct_inprocess_model_api_present
)

# ------------------------------------------------------------------
# 5. Historical "run-scoped" usage audit: determine what it really did.
# ------------------------------------------------------------------
history = []
for p in history_files():
    try:
        text = p.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        continue
    low = text.lower()
    if not any(t in low for t in ESMFOLD_TOKENS):
        continue
    if not (
        "resident" in low
        or "worker" in low
        or "trap " in low
        or "finally" in low
        or "run-scoped" in low
        or "run_scoped" in low
    ):
        continue

    mentions_canonical = [
        prof["path"] for prof in profiles
        if Path(prof["path"]).stem in text
        or prof["path"] in text
    ]
    subprocess_semantics = any(t in low for t in ("subprocess", "popen", "nohup", "&"))
    stop_semantics = any(t in low for t in ("terminate", "shutdown", "cleanup", "trap ", "finally", "kill"))
    reuse_semantics = any(t in low for t in ("reuse", "resident", "worker", "multiple", "batch"))

    history.append({
        "path": str(p.relative_to(PROJECT)),
        "sha256": sha256_file(p),
        "mentions_canonical": mentions_canonical,
        "subprocess_semantics": subprocess_semantics,
        "stop_semantics": stop_semantics,
        "reuse_semantics": reuse_semantics,
    })

strong_historical = [
    r for r in history
    if r["subprocess_semantics"] and r["stop_semantics"] and r["reuse_semantics"]
]

# ------------------------------------------------------------------
# 6. Adapter design boundary.
# ------------------------------------------------------------------
# The adapter should be as thin as possible and should NOT alter ESMFold model
# logic. Choose among:
# A) wrap an existing persistent protocol,
# B) own an in-process model object,
# C) create an owned worker subprocess protocol around existing batch code.
if persistent_protocol_present:
    adapter_kind = "WRAP_EXISTING_PERSISTENT_ESMFOLD_PROTOCOL"
elif direct_inprocess_model_api_present:
    adapter_kind = "OWN_INPROCESS_ESMFOLD_MODEL_OBJECT_PER_CONTROLLED_RUN"
elif cli_batch_only:
    adapter_kind = "OWN_LONG_LIVED_WORKER_PROCESS_AROUND_EXISTING_ESMFOLD_BATCH_API"
else:
    adapter_kind = "MINIMAL_OWNED_WORKER_PROCESS_WITH_REQUEST_RESPONSE_PROTOCOL"

# Required adapter API contract.
adapter_contract = {
    "module": "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py",
    "class_or_factory": "RunScopedESMFoldAdapter",
    "required_surfaces": [
        "start_once",
        "predict_many_or_request",
        "health_or_ready",
        "close_owned_worker",
        "context_manager_enter_exit",
    ],
    "ownership": {
        "must_store_owned_process_handle": True,
        "may_terminate_only_owned_process": True,
        "broad_process_kill_forbidden": True,
        "external_process_termination_forbidden": True,
    },
    "lifecycle": {
        "model_load_once_per_controlled_multi_round_run": True,
        "reuse_across_multiple_terminal_evaluation_rounds": True,
        "stop_at_run_end": True,
        "release_gpu_at_run_end": True,
    },
    "integration": {
        "core_esmfold_model_code_change_required": False,
        "terminal_primitive_change_required": False,
        "future_terminal_only_runner_owns_adapter": True,
        "whole_learning_cycle_config_forbidden": True,
    },
}

# Proposed tests.
test_contract = {
    "unit_test": "tests/unit/runtime/test_esmfold_run_scoped_adapter.py",
    "terminal_runner_test": "tests/unit/run/test_controlled_terminal_only_evaluation.py",
    "required_tests": [
        "start_is_idempotent",
        "predict_reuses_same_owned_worker",
        "two_terminal_rounds_do_not_reload_worker",
        "close_is_idempotent",
        "context_manager_closes_on_exception",
        "only_owned_process_is_terminated",
        "broad_kill_commands_are_rejected",
        "health_failure_fails_closed",
        "whole_learning_cycle_config_is_not_loaded",
    ],
}

# We still need exact worker protocol implementation details before source
# modification unless an existing persistent/in-process API is already present.
protocol_ready_for_source_change = bool(
    persistent_protocol_present or direct_inprocess_model_api_present
)

if protocol_ready_for_source_change and not unsafe_cleanup_records:
    classification = (
        "MINIMAL_ESMFOLD_RUN_SCOPED_ADAPTER_BOUNDARY_RESOLVED_USING_EXISTING_"
        "PERSISTENT_OR_INPROCESS_API_READY_FOR_BACKUP_AND_SOURCE_CHANGE"
    )
    source_change_ready = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R24_BACKUP_AND_IMPLEMENT_ESMFOLD_RUN_SCOPED_"
        "ADAPTER_AND_MINIMAL_TERMINAL_ONLY_ENTRYPOINT"
    )
elif cli_batch_only and not unsafe_cleanup_records:
    classification = (
        "CURRENT_ESMFOLD_PATH_IS_CLI_BATCH_ONLY_NO_CROSS_ROUND_RESIDENCY_"
        "MINIMAL_OWNED_WORKER_PROTOCOL_REQUIRED_REQUIRES_EXACT_WORKER_"
        "REQUEST_RESPONSE_CONTRACT_AUDIT_BEFORE_SOURCE_CHANGE"
    )
    source_change_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R24_AUDIT_MINIMAL_ESMFOLD_OWNED_WORKER_"
        "REQUEST_RESPONSE_PROTOCOL_AND_PROCESS_OWNERSHIP_CONTRACT"
    )
else:
    classification = (
        "ESMFOLD_EXECUTION_MODE_REMAINS_INCOMPLETE_OR_CLEANUP_UNSAFE_"
        "REQUIRES_FOCUSED_WORKER_PROTOCOL_AND_OWNERSHIP_AUDIT"
    )
    source_change_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R24_AUDIT_ESMFOLD_WORKER_PROTOCOL_AND_"
        "OWNED_PROCESS_CLEANUP_GAPS"
    )

# ------------------------------------------------------------------
# 7. Reports.
# ------------------------------------------------------------------
tests = relevant_tests(
    [PROJECT / prof["path"] for prof in profiles]
)

EXCERPTS.write_text(
    "######## SAFE ESMFOLD PRIMITIVES ########\n"
    + json.dumps(safe_esmfold_records, indent=2, sort_keys=True)
    + "\n\n######## MODULE PROFILES ########\n"
    + json.dumps(
        [
            {k: v for k, v in prof.items() if k not in ("text", "tree", "low_text")}
            for prof in profiles
        ],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PER-CALL SPAWN ########\n"
    + json.dumps(per_call_spawn_records, indent=2, sort_keys=True)
    + "\n\n######## BATCH SPAWN ########\n"
    + json.dumps(batch_spawn_records, indent=2, sort_keys=True)
    + "\n\n######## PERSISTENT PROTOCOL ########\n"
    + json.dumps(persistent_protocol_records, indent=2, sort_keys=True)
    + "\n\n######## MODEL LOAD ########\n"
    + json.dumps(inprocess_model_load_records, indent=2, sort_keys=True)
    + "\n\n######## OWNED CLEANUP ########\n"
    + json.dumps(owned_cleanup_records, indent=2, sort_keys=True)
    + "\n\n######## UNSAFE CLEANUP ########\n"
    + json.dumps(unsafe_cleanup_records, indent=2, sort_keys=True)
    + "\n\n######## HISTORICAL RUN-SCOPED USAGE ########\n"
    + json.dumps(strong_historical, indent=2, sort_keys=True)
    + "\n\n######## ADAPTER CONTRACT ########\n"
    + json.dumps(adapter_contract, indent=2, sort_keys=True)
    + "\n\n######## TEST CONTRACT ########\n"
    + json.dumps(test_contract, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R23",
    "status": "PASS",
    "classification": classification,
    "safe_esmfold_primitive_count": len(safe_esmfold_records),
    "canonical_module_count": len(canonical_profiles),
    "extra_profile_count": len(extra_profiles),
    "per_call_spawn_count": len(per_call_spawn_records),
    "batch_spawn_count": len(batch_spawn_records),
    "persistent_protocol_present": persistent_protocol_present,
    "direct_inprocess_model_api_present": direct_inprocess_model_api_present,
    "cli_batch_only": cli_batch_only,
    "owned_cleanup_surface_count": len(owned_cleanup_records),
    "unsafe_cleanup_surface_count": len(unsafe_cleanup_records),
    "historical_run_scoped_usage_count": len(strong_historical),
    "adapter_kind": adapter_kind,
    "adapter_contract": adapter_contract,
    "test_contract": test_contract,
    "relevant_test_count": len(tests),
    "relevant_tests": tests,
    "source_change_ready": source_change_ready,
    "core_esmfold_source_modification_required": False,
    "core_terminal_source_modification_required": False,
    "proposed_adapter":
        "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py",
    "proposed_adapter_test":
        "tests/unit/runtime/test_esmfold_run_scoped_adapter.py",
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
    "cache_modified": False,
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
        f"SAFE_ESMFOLD_PRIMITIVE_COUNT={len(safe_esmfold_records)}",
        f"CANONICAL_ESMFOLD_MODULE_COUNT={len(canonical_profiles)}",
        f"EXTRA_ESMFOLD_PROFILE_COUNT={len(extra_profiles)}",
        f"PER_CALL_PROCESS_SPAWN_COUNT={len(per_call_spawn_records)}",
        f"BATCH_PROCESS_SPAWN_COUNT={len(batch_spawn_records)}",
        f"PERSISTENT_PROTOCOL_PRESENT={'true' if persistent_protocol_present else 'false'}",
        f"DIRECT_INPROCESS_MODEL_API_PRESENT={'true' if direct_inprocess_model_api_present else 'false'}",
        f"CLI_BATCH_ONLY={'true' if cli_batch_only else 'false'}",
        f"OWNED_CLEANUP_SURFACE_COUNT={len(owned_cleanup_records)}",
        f"UNSAFE_CLEANUP_SURFACE_COUNT={len(unsafe_cleanup_records)}",
        f"HISTORICAL_RUN_SCOPED_USAGE_COUNT={len(strong_historical)}",
        f"ADAPTER_KIND={adapter_kind}",
        "ADAPTER_TARGET=src/foldbindrl/runtime/esmfold_run_scoped_adapter.py",
        "ADAPTER_TEST=tests/unit/runtime/test_esmfold_run_scoped_adapter.py",
        "TERMINAL_ENTRYPOINT_TARGET=scripts/run/run_controlled_terminal_only_evaluation.py",
        "TERMINAL_ENTRYPOINT_TEST=tests/unit/run/test_controlled_terminal_only_evaluation.py",
        f"RELEVANT_TEST_COUNT={len(tests)}",
        f"SOURCE_CHANGE_READY={'true' if source_change_ready else 'false'}",
        "CORE_ESMFOLD_SOURCE_MODIFICATION_REQUIRED=false",
        "CORE_TERMINAL_SOURCE_MODIFICATION_REQUIRED=false",
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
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
  echo "===== R8C13_R23 FAILURE ====="
  tail -280 "$LOG"
  fail "$rc" "ESMFOLD_ADAPTER_IMPLEMENTATION_BOUNDARY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SAFE_ESMFOLD_PRIMITIVE_COUNT|CANONICAL_ESMFOLD_MODULE_COUNT|EXTRA_ESMFOLD_PROFILE_COUNT|PER_CALL_PROCESS_SPAWN_COUNT|BATCH_PROCESS_SPAWN_COUNT|PERSISTENT_PROTOCOL_PRESENT|DIRECT_INPROCESS_MODEL_API_PRESENT|CLI_BATCH_ONLY|OWNED_CLEANUP_SURFACE_COUNT|UNSAFE_CLEANUP_SURFACE_COUNT|HISTORICAL_RUN_SCOPED_USAGE_COUNT|ADAPTER_KIND|ADAPTER_TARGET|ADAPTER_TEST|TERMINAL_ENTRYPOINT_TARGET|TERMINAL_ENTRYPOINT_TEST|RELEVANT_TEST_COUNT|SOURCE_CHANGE_READY|CORE_ESMFOLD_SOURCE_MODIFICATION_REQUIRED|CORE_TERMINAL_SOURCE_MODIFICATION_REQUIRED|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
