#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R22"
TMP_ROOT="/tmp/a_x"

R21_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R21_alternate_safe_terminal_primitive_chain.json"
R21_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R21_audit_alternate_safe_terminal_primitive_chain.sh"
R21_SCRIPT_SHA="15cbed369ac242cfd54c02ba8bafc0703a34362151716f122fe9b2e889bdb595"

R20_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R20_unsafe_primitive_and_esmfold_lifecycle.json"
R19_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R19_primitive_signature_output_test_boundary.json"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_run_scoped_worker_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_run_scoped_worker_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_run_scoped_worker_boundary.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_run_scoped_worker_boundary_excerpts.txt"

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
  "$R21_REPORT" "$R21_SCRIPT" "$R20_REPORT" "$R19_REPORT" \
  "$MINCFG_AUTH" "$PREEXEC_AUTH"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R21_REPORT" \
  "$R21_SCRIPT" "$R21_SCRIPT_SHA" \
  "$R20_REPORT" "$R19_REPORT" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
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
    r21_report_s,
    r21_script_s, r21_script_sha,
    r20_report_s, r19_report_s,
    mincfg_s, mincfg_sha,
    preexec_s, preexec_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R21_REPORT = Path(r21_report_s).resolve()
R21_SCRIPT = Path(r21_script_s).resolve()
R20_REPORT = Path(r20_report_s).resolve()
R19_REPORT = Path(r19_report_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PREEXEC = Path(preexec_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

ESMFOLD_TOKENS = ("esmfold", "esm_fold", "esm-fold")
START_TOKENS = (
    "start", "launch", "spawn", "boot", "ensure",
    "resident", "worker", "server", "serve", "initialize",
)
STOP_TOKENS = (
    "stop", "shutdown", "terminate", "close",
    "cleanup", "release", "teardown",
)
PREDICT_TOKENS = (
    "predict", "infer", "fold", "evaluate",
    "request", "submit", "client",
)
HEALTH_TOKENS = ("health", "ready", "ping", "status")
PORT_TOKENS = ("port", "host", "url", "endpoint")
MODEL_LOAD_TOKENS = (
    "from_pretrained", "load_model", "load_state_dict",
    "esmfold", "esm_fold", "model.eval",
)
BROAD_KILL_TOKENS = (
    "pkill", "killall", "nvidia-smi", "fuser -k",
    "kill -9", "taskkill",
)
PROCESS_START_CALLS = (
    "subprocess.Popen", "asyncio.create_subprocess_exec",
    "asyncio.create_subprocess_shell", "multiprocessing.Process",
)
PROCESS_STOP_METHODS = (
    ".terminate(", ".kill(", ".wait(", ".communicate(",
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

def module_for_path(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    if len(rel.parts) >= 3 and rel.parts[0] == "src":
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

def parse_module(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    imports = {}
    functions = []
    classes = []
    calls = []
    broad_kill_hits = []
    finally_blocks = []
    context_managers = []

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

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            low_body = body.lower()
            decorators = [source_segment(text, d) for d in node.decorator_list]
            rec = {
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [a.arg for a in node.args.args] + [
                    a.arg for a in node.args.kwonlyargs
                ],
                "async": isinstance(node, ast.AsyncFunctionDef),
                "decorators": decorators,
                "esmfold_related": any(t in low_body or t in node.name.lower() for t in ESMFOLD_TOKENS),
                "start_like": any(t in node.name.lower() for t in START_TOKENS),
                "stop_like": any(t in node.name.lower() for t in STOP_TOKENS),
                "predict_like": any(t in node.name.lower() for t in PREDICT_TOKENS),
                "health_like": any(t in node.name.lower() for t in HEALTH_TOKENS),
                "port_like": any(t in low_body for t in PORT_TOKENS),
                "model_load_like": any(t in low_body for t in MODEL_LOAD_TOKENS),
                "has_loop": any(
                    isinstance(x, (ast.For, ast.While, ast.AsyncFor))
                    for x in ast.walk(node)
                ),
                "has_finally": any(isinstance(x, ast.Try) and x.finalbody for x in ast.walk(node)),
            }
            functions.append(rec)
            if any("contextmanager" in d.lower() for d in decorators):
                context_managers.append(rec)

        if isinstance(node, ast.ClassDef):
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

        if isinstance(node, ast.Try) and node.finalbody:
            finally_blocks.append({
                "line": int(node.lineno),
                "finalbody": [
                    source_segment(text, x)[:1400]
                    for x in node.finalbody
                ],
            })

        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func) or ""
        txt = source_segment(text, node)
        low = f"{name} {txt}".lower()

        calls.append({
            "line": int(node.lineno),
            "name": name,
            "text": txt[:1800],
        })

        if any(t in low for t in BROAD_KILL_TOKENS):
            broad_kill_hits.append({
                "line": int(node.lineno),
                "name": name,
                "text": txt[:1800],
            })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_for_path(path),
        "text": text,
        "tree": tree,
        "imports": imports,
        "functions": functions,
        "classes": classes,
        "calls": calls,
        "broad_kill_hits": broad_kill_hits,
        "finally_blocks": finally_blocks,
        "context_managers": context_managers,
    }

def function_node(parsed: dict[str, Any], symbol: str):
    for node in ast.walk(parsed["tree"]):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return node
    return None

def function_dependency_modules(path: Path, symbol: str) -> list[dict[str, Any]]:
    parsed = parse_module(path)
    fn = function_node(parsed, symbol)
    if fn is None:
        return []

    used_roots = set()
    call_records = []
    for node in ast.walk(fn):
        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func) or ""
        root = name.split(".")[0] if name else ""
        if root:
            used_roots.add(root)
        call_records.append({
            "line": int(node.lineno),
            "name": name,
            "text": source_segment(parsed["text"], node)[:1600],
            "esmfold_related": any(
                t in f"{name} {source_segment(parsed['text'], node)}".lower()
                for t in ESMFOLD_TOKENS
            ),
        })

    deps = []
    for root in sorted(used_roots):
        imp = parsed["imports"].get(root)
        if not imp:
            continue
        module = imp["module"]
        resolved = resolve_module(module)
        if resolved is None:
            continue
        deps.append({
            "local_name": root,
            "module": module,
            "symbol": imp.get("symbol"),
            "resolved_path": str(resolved.relative_to(PROJECT)),
            "resolved_sha256": sha256_file(resolved),
        })

    return [
        {
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "symbol": symbol,
            "dependencies": deps,
            "calls": call_records,
        }
    ]

def reachable_project_modules(seed_paths: list[Path], max_depth: int = 5) -> dict[str, dict[str, Any]]:
    seen = set()
    queue = deque((p.resolve(), 0) for p in seed_paths)
    records = {}

    while queue:
        path, depth = queue.popleft()
        if path in seen or depth > max_depth:
            continue
        seen.add(path)

        try:
            parsed = parse_module(path)
        except Exception:
            continue

        rel = parsed["path"]
        records[rel] = {
            "sha256": parsed["sha256"],
            "module": parsed["module"],
            "depth": depth,
        }

        for imp in parsed["imports"].values():
            resolved = resolve_module(imp["module"])
            if resolved is not None and resolved not in seen:
                queue.append((resolved, depth + 1))

    return records

def lifecycle_profile(path: Path, reason: str, reachable: bool) -> dict[str, Any]:
    parsed = parse_module(path)
    low_all = parsed["text"].lower()
    esmfold_related = any(t in low_all or t in path.name.lower() for t in ESMFOLD_TOKENS)

    start_surfaces = []
    stop_surfaces = []
    predict_surfaces = []
    health_surfaces = []
    model_load_surfaces = []
    process_start_calls = []
    process_stop_calls = []
    client_request_calls = []
    port_surfaces = []

    for fn in parsed["functions"]:
        if not esmfold_related and not fn["esmfold_related"]:
            continue
        if fn["start_like"]:
            start_surfaces.append(fn)
        if fn["stop_like"]:
            stop_surfaces.append(fn)
        if fn["predict_like"]:
            predict_surfaces.append(fn)
        if fn["health_like"]:
            health_surfaces.append(fn)
        if fn["port_like"]:
            port_surfaces.append(fn)
        if fn["model_load_like"]:
            model_load_surfaces.append(fn)

    for call in parsed["calls"]:
        low = f"{call['name']} {call['text']}".lower()
        if any(t.lower() in low for t in PROCESS_START_CALLS):
            process_start_calls.append(call)
        if any(t in low for t in PROCESS_STOP_METHODS):
            process_stop_calls.append(call)
        if any(t in low for t in ("requests.post", "requests.get", "httpx.", "urllib.request", "aiohttp")):
            if any(t in low for t in ESMFOLD_TOKENS) or esmfold_related:
                client_request_calls.append(call)

    # Composite lifecycle capabilities can be split across functions/classes
    # inside one module. "predict" may be an HTTP client or direct function.
    start_ready = bool(start_surfaces or process_start_calls or parsed["context_managers"])
    stop_ready = bool(stop_surfaces or process_stop_calls or parsed["context_managers"])
    predict_ready = bool(predict_surfaces or client_request_calls)
    model_load_ready = bool(model_load_surfaces) or (
        esmfold_related and any(t in low_all for t in ("from_pretrained", "model.eval", "esmfold"))
    )

    return {
        "path": parsed["path"],
        "sha256": parsed["sha256"],
        "module": parsed["module"],
        "reason": reason,
        "reachable_from_safe_primitives": reachable,
        "esmfold_related": esmfold_related,
        "start_ready": start_ready,
        "stop_ready": stop_ready,
        "predict_ready": predict_ready,
        "model_load_ready": model_load_ready,
        "start_surfaces": start_surfaces,
        "stop_surfaces": stop_surfaces,
        "predict_surfaces": predict_surfaces,
        "health_surfaces": health_surfaces,
        "port_surfaces": port_surfaces,
        "model_load_surfaces": model_load_surfaces,
        "process_start_calls": process_start_calls,
        "process_stop_calls": process_stop_calls,
        "client_request_calls": client_request_calls,
        "context_managers": parsed["context_managers"],
        "finally_blocks": parsed["finally_blocks"],
        "broad_kill_hits": parsed["broad_kill_hits"],
        "owned_process_cleanup_safe": not parsed["broad_kill_hits"],
    }

def relevant_tests_for_paths(paths: list[Path]) -> list[dict[str, Any]]:
    if not paths:
        return []
    needles = set()
    for path in paths:
        needles.add(path.stem)
        module = module_for_path(path)
        if module:
            needles.add(module)

    hits = []
    test_root = PROJECT / "tests"
    if not test_root.exists():
        return hits

    for p in test_root.rglob("*.py"):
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
            if line.strip().startswith("assert ")
            or "pytest.raises" in line
        ]
        hits.append({
            "path": str(p.relative_to(PROJECT)),
            "sha256": sha256_file(p),
            "matched": matched,
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:25],
        })
    return hits

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
require_sha(R21_SCRIPT, r21_script_sha, "R21_SCRIPT")
require_sha(MINCFG, mincfg_sha, "MINCFG_AUTHORITY")
require_sha(PREEXEC, preexec_sha, "PREEXEC_AUTHORITY")

r21 = load_json(R21_REPORT)
r20 = load_json(R20_REPORT)
r19 = load_json(R19_REPORT)
mincfg = load_json(MINCFG)
preexec = load_json(PREEXEC)

if r21.get("status") != "PASS":
    raise BoundaryError("R21_NOT_PASS")
if r21.get("alternate_safe_chain_complete") is not True:
    raise BoundaryError("R21_SAFE_CHAIN_NOT_COMPLETE")
if r21.get("missing_safe_pairs") != []:
    raise BoundaryError("R21_MISSING_SAFE_PAIRS_PRESENT")
if r21.get("esmfold_lifecycle_still_blocking") is not True:
    raise BoundaryError("R21_ESMFOLD_NOT_BLOCKING_UNEXPECTEDLY")
if r20.get("forbidden_primitive_actual_side_effect") is not True:
    raise BoundaryError("R20_UNSAFE_PRIMITIVE_NOT_CONFIRMED")
if r19.get("output_contract_unresolved_count") != 0:
    raise BoundaryError("R19_OUTPUT_CONTRACT_REGRESSED")
if mincfg.get("contract") != "minimal-terminal-config-authority-v1":
    raise BoundaryError("MINCFG_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if preexec.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("PREEXEC_ADJACENT_DATAFLOW_NOT_PROVEN")

# ------------------------------------------------------------------
# 2. Freeze exact selected safe primitive identities from R21.
# ------------------------------------------------------------------
selected = r21.get("selected_safe_primitives")
if not isinstance(selected, list) or not selected:
    raise BoundaryError("R21_SELECTED_SAFE_PRIMITIVES_MISSING")

safe_primitive_paths = []
safe_primitive_records = []
for rec in selected:
    if not isinstance(rec, dict):
        raise BoundaryError("R21_SELECTED_SAFE_PRIMITIVE_RECORD_INVALID")
    rel = rec.get("path")
    sha = rec.get("sha256")
    symbol = rec.get("symbol")
    if not all(isinstance(x, str) for x in (rel, sha, symbol)):
        raise BoundaryError("R21_SELECTED_SAFE_PRIMITIVE_FIELDS_INVALID")
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"SELECTED_SAFE_PRIMITIVE_MISSING:{rel}")
    require_sha(path, sha, f"SELECTED_SAFE_PRIMITIVE:{rel}")
    safe_primitive_paths.append(path.resolve())
    safe_primitive_records.extend(function_dependency_modules(path, symbol))

selected_esmfold = r21.get("selected_safe_esmfold_primitives")
if not isinstance(selected_esmfold, list):
    raise BoundaryError("R21_SELECTED_ESMFOLD_PRIMITIVES_INVALID")

# ------------------------------------------------------------------
# 3. Reachability closure from selected safe primitives.
# ------------------------------------------------------------------
reachable = reachable_project_modules(safe_primitive_paths, max_depth=5)
reachable_paths = {
    (PROJECT / rel).resolve()
    for rel in reachable
    if (PROJECT / rel).is_file()
}

# Exact ESMFold-related modules reachable from the safe chain.
exact_candidate_paths = set()
for path in reachable_paths:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore").lower()
    except Exception:
        continue
    if any(t in text or t in path.name.lower() for t in ESMFOLD_TOKENS):
        exact_candidate_paths.add(path)

# Also include R20 exact dependency candidates, but tag reachability separately.
for rec in r20.get("esmfold_exact_ready_modules", []) or []:
    if isinstance(rec, dict) and isinstance(rec.get("path"), str):
        p = PROJECT / rec["path"]
        if p.is_file():
            exact_candidate_paths.add(p.resolve())

# Project-wide ESMFold resident/worker candidates.
project_candidate_paths = set(exact_candidate_paths)
src_root = PROJECT / "src" / "foldbindrl"
for path in src_root.rglob("*.py"):
    try:
        text = path.read_text(encoding="utf-8", errors="ignore").lower()
    except Exception:
        continue
    if not any(t in text or t in path.name.lower() for t in ESMFOLD_TOKENS):
        continue
    if any(t in text or t in path.name.lower() for t in ("resident", "worker", "server", "client")):
        project_candidate_paths.add(path.resolve())

profiles = []
for path in sorted(project_candidate_paths):
    reachable_flag = path in reachable_paths
    reason = (
        "REACHABLE_FROM_SELECTED_SAFE_TERMINAL_PRIMITIVE"
        if reachable_flag
        else "PROJECT_ESMFOLD_RESIDENT_WORKER_CANDIDATE"
    )
    profiles.append(lifecycle_profile(path, reason, reachable_flag))

exact_profiles = [p for p in profiles if p["reachable_from_safe_primitives"]]
project_only_profiles = [p for p in profiles if not p["reachable_from_safe_primitives"]]

# ------------------------------------------------------------------
# 4. Composite lifecycle across multiple modules.
#
# A valid run-scoped stack may be split as:
#   launcher/worker (start + model load + stop)
#   client (predict + health)
# Therefore do not require one module to expose everything.
# ------------------------------------------------------------------
def stack_capabilities(items: list[dict[str, Any]]) -> dict[str, Any]:
    start = [p["path"] for p in items if p["start_ready"]]
    stop = [p["path"] for p in items if p["stop_ready"]]
    predict = [p["path"] for p in items if p["predict_ready"]]
    model_load = [p["path"] for p in items if p["model_load_ready"]]
    health = [p["path"] for p in items if p["health_surfaces"]]
    unsafe_cleanup = [
        {
            "path": p["path"],
            "broad_kill_hits": p["broad_kill_hits"],
        }
        for p in items if p["broad_kill_hits"]
    ]

    ready = bool(
        start
        and stop
        and predict
        and model_load
        and not unsafe_cleanup
    )

    return {
        "ready": ready,
        "start_modules": sorted(start),
        "stop_modules": sorted(stop),
        "predict_modules": sorted(predict),
        "model_load_modules": sorted(model_load),
        "health_modules": sorted(health),
        "unsafe_cleanup_modules": unsafe_cleanup,
    }

exact_stack = stack_capabilities(exact_profiles)
project_stack = stack_capabilities(profiles)

# Is the selected safe ESMFold primitive already using an exact client/predict
# surface, even if start/stop are outside its dependency closure?
selected_esmfold_call_records = []
for rec in safe_primitive_records:
    if not isinstance(rec, dict):
        continue
    for call in rec.get("calls", []):
        if call.get("esmfold_related"):
            selected_esmfold_call_records.append({
                "primitive_path": rec["path"],
                "primitive_symbol": rec["symbol"],
                **call,
            })

safe_primitive_client_integrated = bool(
    selected_esmfold_call_records
    and exact_stack["predict_modules"]
)

# ------------------------------------------------------------------
# 5. Audit historical run-scoped usage of candidate lifecycle modules.
# ------------------------------------------------------------------
historical_usage = []
script_roots = [
    PROJECT / "scripts",
    PROJECT / "tests",
    PROJECT / "docs",
]
profile_needles = set()
for p in profiles:
    profile_needles.add(Path(p["path"]).stem)
    if p["module"]:
        profile_needles.add(p["module"])

for root in script_roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in (".py", ".sh", ".md", ".txt"):
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        matched = sorted(n for n in profile_needles if n and n in text)
        if not matched:
            continue
        low = text.lower()
        has_start = any(t in low for t in START_TOKENS)
        has_stop = any(t in low for t in STOP_TOKENS)
        has_finally = "finally" in low or "trap " in low
        historical_usage.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha256_file(path),
            "matched_modules": matched,
            "has_start_semantics": has_start,
            "has_stop_semantics": has_stop,
            "has_finally_or_trap": has_finally,
        })

run_scoped_usage_evidence = [
    r for r in historical_usage
    if r["has_start_semantics"]
    and r["has_stop_semantics"]
    and r["has_finally_or_trap"]
]

# ------------------------------------------------------------------
# 6. Tests for candidate ESMFold lifecycle modules.
# ------------------------------------------------------------------
candidate_paths = [PROJECT / p["path"] for p in profiles]
lifecycle_tests = relevant_tests_for_paths(candidate_paths)

# ------------------------------------------------------------------
# 7. Thin adapter boundary decision.
# ------------------------------------------------------------------
if exact_stack["ready"]:
    lifecycle_classification = "EXACT_SAFE_CHAIN_REACHABLE_RUN_SCOPED_STACK_READY"
    thin_adapter_required = False
    adapter_target = None
    source_change_ready = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R23_BACKUP_AND_IMPLEMENT_MINIMAL_DEDICATED_"
        "TERMINAL_ONLY_ENTRYPOINT_USING_EXISTING_ESMFOLD_RUN_SCOPED_STACK"
    )

elif project_stack["ready"]:
    lifecycle_classification = (
        "PROJECT_RUN_SCOPED_ESMFOLD_STACK_READY_BUT_NOT_REACHABLE_FROM_"
        "SELECTED_SAFE_TERMINAL_PRIMITIVES_THIN_ADAPTER_OR_DIRECT_RUNNER_"
        "INTEGRATION_REQUIRED"
    )
    thin_adapter_required = True
    adapter_target = (
        "scripts/run/run_controlled_terminal_only_evaluation.py"
        if safe_primitive_client_integrated
        else "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
    )
    source_change_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R23_AUDIT_EXACT_ESMFOLD_RUN_SCOPED_"
        "INTEGRATION_API_AND_TEST_CONTRACTS_BEFORE_SOURCE_CHANGE"
    )

else:
    lifecycle_classification = (
        "NO_COMPLETE_SAFE_RUN_SCOPED_ESMFOLD_LIFECYCLE_STACK_PROVEN_"
        "REQUIRES_MINIMAL_WORKER_ADAPTER_ENGINEERING_BOUNDARY_AUDIT"
    )
    thin_adapter_required = True
    adapter_target = "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
    source_change_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R23_AUDIT_MINIMAL_ESMFOLD_RUN_SCOPED_"
        "WORKER_ADAPTER_IMPLEMENTATION_BOUNDARY"
    )

classification = (
    "ALTERNATE_SAFE_TERMINAL_CHAIN_FROZEN_ESMFOLD_LIFECYCLE_AUDIT_"
    + lifecycle_classification
)

# ------------------------------------------------------------------
# 8. Output.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## SAFE PRIMITIVE ESMFOLD CALLS ########\n"
    + json.dumps(selected_esmfold_call_records, indent=2, sort_keys=True)
    + "\n\n######## REACHABLE MODULES ########\n"
    + json.dumps(reachable, indent=2, sort_keys=True)
    + "\n\n######## ESMFOLD LIFECYCLE PROFILES ########\n"
    + json.dumps(profiles, indent=2, sort_keys=True)
    + "\n\n######## EXACT STACK ########\n"
    + json.dumps(exact_stack, indent=2, sort_keys=True)
    + "\n\n######## PROJECT STACK ########\n"
    + json.dumps(project_stack, indent=2, sort_keys=True)
    + "\n\n######## HISTORICAL RUN-SCOPED USAGE ########\n"
    + json.dumps(run_scoped_usage_evidence, indent=2, sort_keys=True)
    + "\n\n######## LIFECYCLE TESTS ########\n"
    + json.dumps(lifecycle_tests, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R22",
    "status": "PASS",
    "classification": classification,
    "selected_safe_primitive_count": len(selected),
    "selected_safe_esmfold_primitive_count": len(selected_esmfold),
    "selected_safe_esmfold_call_count": len(selected_esmfold_call_records),
    "safe_primitive_client_integrated": safe_primitive_client_integrated,
    "reachable_project_module_count": len(reachable),
    "esmfold_lifecycle_profile_count": len(profiles),
    "exact_reachable_esmfold_profile_count": len(exact_profiles),
    "project_only_esmfold_profile_count": len(project_only_profiles),
    "exact_run_scoped_stack": exact_stack,
    "project_run_scoped_stack": project_stack,
    "historical_run_scoped_usage_count": len(run_scoped_usage_evidence),
    "historical_run_scoped_usage": run_scoped_usage_evidence,
    "lifecycle_test_count": len(lifecycle_tests),
    "lifecycle_tests": lifecycle_tests,
    "lifecycle_classification": lifecycle_classification,
    "thin_adapter_required": thin_adapter_required,
    "adapter_target": adapter_target,
    "source_change_ready": source_change_ready,
    "core_terminal_source_modification_required": False,
    "proposed_terminal_entrypoint":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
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
        f"SELECTED_SAFE_PRIMITIVE_COUNT={len(selected)}",
        f"SELECTED_SAFE_ESMFOLD_PRIMITIVE_COUNT={len(selected_esmfold)}",
        f"SELECTED_SAFE_ESMFOLD_CALL_COUNT={len(selected_esmfold_call_records)}",
        f"SAFE_PRIMITIVE_CLIENT_INTEGRATED={'true' if safe_primitive_client_integrated else 'false'}",
        f"REACHABLE_PROJECT_MODULE_COUNT={len(reachable)}",
        f"ESMFOLD_LIFECYCLE_PROFILE_COUNT={len(profiles)}",
        f"EXACT_REACHABLE_ESMFOLD_PROFILE_COUNT={len(exact_profiles)}",
        f"PROJECT_ONLY_ESMFOLD_PROFILE_COUNT={len(project_only_profiles)}",
        f"EXACT_RUN_SCOPED_STACK_READY={'true' if exact_stack['ready'] else 'false'}",
        "EXACT_RUN_SCOPED_START_MODULES="
        + json.dumps(exact_stack["start_modules"], separators=(",", ":")),
        "EXACT_RUN_SCOPED_STOP_MODULES="
        + json.dumps(exact_stack["stop_modules"], separators=(",", ":")),
        "EXACT_RUN_SCOPED_PREDICT_MODULES="
        + json.dumps(exact_stack["predict_modules"], separators=(",", ":")),
        "EXACT_RUN_SCOPED_MODEL_LOAD_MODULES="
        + json.dumps(exact_stack["model_load_modules"], separators=(",", ":")),
        f"PROJECT_RUN_SCOPED_STACK_READY={'true' if project_stack['ready'] else 'false'}",
        "PROJECT_RUN_SCOPED_START_MODULES="
        + json.dumps(project_stack["start_modules"], separators=(",", ":")),
        "PROJECT_RUN_SCOPED_STOP_MODULES="
        + json.dumps(project_stack["stop_modules"], separators=(",", ":")),
        "PROJECT_RUN_SCOPED_PREDICT_MODULES="
        + json.dumps(project_stack["predict_modules"], separators=(",", ":")),
        "PROJECT_RUN_SCOPED_MODEL_LOAD_MODULES="
        + json.dumps(project_stack["model_load_modules"], separators=(",", ":")),
        f"UNSAFE_CLEANUP_MODULE_COUNT={len(project_stack['unsafe_cleanup_modules'])}",
        f"HISTORICAL_RUN_SCOPED_USAGE_COUNT={len(run_scoped_usage_evidence)}",
        f"LIFECYCLE_TEST_COUNT={len(lifecycle_tests)}",
        f"LIFECYCLE_CLASSIFICATION={lifecycle_classification}",
        f"THIN_ADAPTER_REQUIRED={'true' if thin_adapter_required else 'false'}",
        f"ADAPTER_TARGET={adapter_target or ''}",
        f"SOURCE_CHANGE_READY={'true' if source_change_ready else 'false'}",
        "CORE_TERMINAL_SOURCE_MODIFICATION_REQUIRED=false",
        "PROPOSED_TERMINAL_ENTRYPOINT=scripts/run/run_controlled_terminal_only_evaluation.py",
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
  echo "===== R8C13_R22 FAILURE ====="
  tail -280 "$LOG"
  fail "$rc" "ESMFOLD_RUN_SCOPED_LIFECYCLE_AND_THIN_ADAPTER_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SELECTED_SAFE_PRIMITIVE_COUNT|SELECTED_SAFE_ESMFOLD_PRIMITIVE_COUNT|SELECTED_SAFE_ESMFOLD_CALL_COUNT|SAFE_PRIMITIVE_CLIENT_INTEGRATED|REACHABLE_PROJECT_MODULE_COUNT|ESMFOLD_LIFECYCLE_PROFILE_COUNT|EXACT_REACHABLE_ESMFOLD_PROFILE_COUNT|PROJECT_ONLY_ESMFOLD_PROFILE_COUNT|EXACT_RUN_SCOPED_STACK_READY|EXACT_RUN_SCOPED_START_MODULES|EXACT_RUN_SCOPED_STOP_MODULES|EXACT_RUN_SCOPED_PREDICT_MODULES|EXACT_RUN_SCOPED_MODEL_LOAD_MODULES|PROJECT_RUN_SCOPED_STACK_READY|PROJECT_RUN_SCOPED_START_MODULES|PROJECT_RUN_SCOPED_STOP_MODULES|PROJECT_RUN_SCOPED_PREDICT_MODULES|PROJECT_RUN_SCOPED_MODEL_LOAD_MODULES|UNSAFE_CLEANUP_MODULE_COUNT|HISTORICAL_RUN_SCOPED_USAGE_COUNT|LIFECYCLE_TEST_COUNT|LIFECYCLE_CLASSIFICATION|THIN_ADAPTER_REQUIRED|ADAPTER_TARGET|SOURCE_CHANGE_READY|CORE_TERMINAL_SOURCE_MODIFICATION_REQUIRED|PROPOSED_TERMINAL_ENTRYPOINT|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
