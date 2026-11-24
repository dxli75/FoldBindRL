#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R34"
TMP_ROOT="/tmp/a_x"

R33R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R4_microbatch_parity.json"
R33R4_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R33_R4_gpu3_microbatch_composition_order_and_cli_parity_audit.sh"
R33R4_SCRIPT_SHA="7242f36d16220385011faf5ce126a457b3b844ab9b653f435b5a6d65565e7aef"

R32_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R32_worker_client_install.json"

AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

# Exact existing terminal/ESMFold surfaces to audit. None are modified here.
SOURCES=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "src/foldbindrl/terminal/production_workplan.py"
  "scripts/run/run_terminal_workplan_esmfold.py"
  "scripts/data/build_mcts_portfolio_esmfold_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
)

REPORT="${TMP_ROOT}/${STAGE}_adapter_resident_terminal_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_adapter_resident_terminal_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_adapter_resident_terminal_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_adapter_resident_terminal_binding_excerpts.txt"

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
  "$R33R4_REPORT" "$R33R4_SCRIPT" "$R32_REPORT" \
  "$AUTHORITY" "$ADAPTER" "$CLIENT" "$WORKER" "$MINCFG" "$PREEXEC"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R33R4_SCRIPT" | grep -q "^${R33R4_SCRIPT_SHA}  " \
  || fail 120 "R33_R4_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "AUTHORITY_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R33R4_REPORT" "$R32_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$MINCFG" "$MINCFG_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" \
  "${SOURCES[@]}" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r33_report_s, r32_report_s,
    authority_s, authority_sha,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    mincfg_s, mincfg_sha,
    preexec_s, preexec_sha,
    report_s, details_s, excerpts_s,
    *source_rels,
) = sys.argv

PROJECT = Path(project_s).resolve()
R33_REPORT = Path(r33_report_s).resolve()
R32_REPORT = Path(r32_report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PREEXEC = Path(preexec_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()
SOURCE_PATHS = [PROJECT / rel for rel in source_rels]

SEQUENCE_HINTS = ("sequence", "seq")
IDENTITY_HINTS = (
    "candidate_id", "terminal_id", "request_id", "record_id",
    "candidate", "terminal", "event_id", "identity", "name",
)
PDB_HINTS = (
    "pdb_path", "pdb", "structure_path", "structure", "esmfold_path",
    "esmfold", "monomer_path", "output_path",
)
WORKPLAN_HINTS = ("workplan", "request", "candidate", "sequence")
FORBIDDEN_RUNNER_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "promotion",
    "promote",
    "model_registry",
)

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON root is not object: {path}")
    return value

def call_name(node: ast.AST) -> str:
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

def function_args(
    text: str,
    node: ast.FunctionDef | ast.AsyncFunctionDef,
) -> list[dict[str, Any]]:
    positional = list(node.args.posonlyargs) + list(node.args.args)
    defaults = [None] * (len(positional) - len(node.args.defaults)) + list(
        node.args.defaults
    )
    result = []
    for arg, default in zip(positional, defaults):
        result.append({
            "name": arg.arg,
            "required": default is None,
            "default": source_segment(text, default) if default is not None else None,
        })
    for arg, default in zip(node.args.kwonlyargs, node.args.kw_defaults):
        result.append({
            "name": arg.arg,
            "required": default is None,
            "default": source_segment(text, default) if default is not None else None,
        })
    return result

def class_profile(path: Path, class_name: str) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    klass = next(
        (
            node for node in tree.body
            if isinstance(node, ast.ClassDef) and node.name == class_name
        ),
        None,
    )
    if klass is None:
        raise AuditError(f"class not found: {path}:{class_name}")

    methods = {}
    for node in klass.body:
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        calls = []
        for sub in ast.walk(node):
            if not isinstance(sub, ast.Call):
                continue
            calls.append({
                "line": int(sub.lineno),
                "name": call_name(sub.func),
                "arg_count": len(sub.args),
                "keyword_names": sorted(
                    kw.arg for kw in sub.keywords if kw.arg
                ),
                "text": source_segment(text, sub)[:1600],
            })
        methods[node.name] = {
            "line": int(node.lineno),
            "end_line": int(getattr(node, "end_lineno", node.lineno)),
            "arguments": function_args(text, node),
            "calls": calls,
            "body": source_segment(text, node)[:12000],
        }
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "class": class_name,
        "methods": methods,
    }

def adapter_contract(profile: dict[str, Any]) -> dict[str, Any]:
    methods = profile["methods"]
    required = {
        "__init__",
        "start_once",
        "health_or_ready",
        "predict_many_or_request",
        "close_owned_worker",
        "__enter__",
        "__exit__",
    }
    missing = sorted(required - set(methods))

    init_args = [
        rec["name"]
        for rec in methods.get("__init__", {}).get("arguments", [])
        if rec["name"] != "self"
    ]

    exact_expected = {
        "backend_factory",
        "predictor",
        "cleanup",
        "healthcheck",
    }
    present_expected = sorted(exact_expected & set(init_args))

    start_calls = methods.get("start_once", {}).get("calls", [])
    predict_calls = methods.get("predict_many_or_request", {}).get("calls", [])
    close_calls = methods.get("close_owned_worker", {}).get("calls", [])
    health_calls = methods.get("health_or_ready", {}).get("calls", [])

    factory_calls = [
        rec for rec in start_calls
        if "backend_factory" in rec["name"]
    ]
    predictor_calls = [
        rec for rec in predict_calls
        if "predictor" in rec["name"]
    ]
    cleanup_calls = [
        rec for rec in close_calls
        if "cleanup" in rec["name"]
    ]
    healthcheck_calls = [
        rec for rec in health_calls
        if "healthcheck" in rec["name"]
    ]

    ready = bool(
        not missing
        and set(present_expected) == exact_expected
        and any(rec["arg_count"] == 0 for rec in factory_calls)
        and any(rec["arg_count"] == 2 for rec in predictor_calls)
        and any(rec["arg_count"] == 1 for rec in cleanup_calls)
        and any(rec["arg_count"] == 1 for rec in healthcheck_calls)
    )

    return {
        "missing_methods": missing,
        "init_arguments": init_args,
        "expected_injection_arguments_present": present_expected,
        "backend_factory_zero_arg_call":
            any(rec["arg_count"] == 0 for rec in factory_calls),
        "predictor_backend_request_call":
            any(rec["arg_count"] == 2 for rec in predictor_calls),
        "cleanup_backend_call":
            any(rec["arg_count"] == 1 for rec in cleanup_calls),
        "healthcheck_backend_call":
            any(rec["arg_count"] == 1 for rec in healthcheck_calls),
        "binding_ready": ready,
    }

def client_contract(profile: dict[str, Any]) -> dict[str, Any]:
    methods = profile["methods"]
    required = {
        "__init__",
        "start",
        "health",
        "predict_records",
        "close",
        "__enter__",
        "__exit__",
    }
    missing = sorted(required - set(methods))

    predict_args = [
        rec["name"]
        for rec in methods.get("predict_records", {}).get("arguments", [])
        if rec["name"] != "self"
    ]

    ready = bool(
        not missing
        and predict_args == ["records"]
        and "return self" in methods.get("start", {}).get("body", "")
        and "_request(" in methods.get("health", {}).get("body", "")
        and "_request(" in methods.get("predict_records", {}).get("body", "")
        and "_close_owned_process" in methods.get("close", {}).get("body", "")
    )

    return {
        "missing_methods": missing,
        "predict_records_arguments": predict_args,
        "start_returns_self":
            "return self" in methods.get("start", {}).get("body", ""),
        "health_uses_request":
            "_request(" in methods.get("health", {}).get("body", ""),
        "predict_uses_request":
            "_request(" in methods.get("predict_records", {}).get("body", ""),
        "close_uses_owned_process":
            "_close_owned_process" in methods.get("close", {}).get("body", ""),
        "binding_ready": ready,
    }

def all_string_keys(node: ast.AST) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Dict):
            for key in sub.keys:
                if isinstance(key, ast.Constant) and isinstance(key.value, str):
                    keys.add(key.value)
        elif isinstance(sub, ast.Subscript):
            sl = sub.slice
            if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
                keys.add(sl.value)
        elif isinstance(sub, ast.Call):
            if isinstance(sub.func, ast.Attribute) and sub.func.attr in {
                "get", "pop", "setdefault"
            }:
                if sub.args and isinstance(sub.args[0], ast.Constant):
                    if isinstance(sub.args[0].value, str):
                        keys.add(sub.args[0].value)
    return keys

def all_attribute_names(node: ast.AST) -> set[str]:
    return {
        sub.attr
        for sub in ast.walk(node)
        if isinstance(sub, ast.Attribute)
    }

def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    keys = all_string_keys(tree)
    attrs = all_attribute_names(tree)

    functions = []
    subprocess_calls = []
    writes = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "arguments": function_args(text, node),
                "keys": sorted(all_string_keys(node)),
                "attributes": sorted(all_attribute_names(node)),
                "body_excerpt": source_segment(text, node)[:5000],
            })

        elif isinstance(node, ast.Call):
            name = call_name(node.func)
            call_text = source_segment(text, node)
            low = f"{name} {call_text}".lower()

            if (
                name in {
                    "subprocess.run",
                    "subprocess.Popen",
                    "subprocess.check_call",
                    "subprocess.check_output",
                }
                or (
                    "subprocess" in name
                    and name.split(".")[-1] in {"run", "Popen"}
                )
            ):
                subprocess_calls.append({
                    "line": int(node.lineno),
                    "name": name,
                    "esmfold_related":
                        any(tok in low for tok in ("esmfold", "esm-fold", "esm_fold")),
                    "text": call_text[:2200],
                })

            if isinstance(node.func, ast.Attribute) and node.func.attr in {
                "write_text", "write_bytes", "write", "dump"
            }:
                writes.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call_text[:1800],
                })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "keys": sorted(keys),
        "attributes": sorted(attrs),
        "functions": functions,
        "subprocess_calls": subprocess_calls,
        "esmfold_subprocess_count":
            sum(1 for rec in subprocess_calls if rec["esmfold_related"]),
        "writes": writes,
    }

def semantic_candidates(
    values: set[str],
    hints: tuple[str, ...],
) -> list[str]:
    scored = []
    for value in values:
        low = value.lower()
        score = 0
        for idx, hint in enumerate(hints):
            if low == hint:
                score += 100 - idx
            elif hint in low:
                score += 20 - min(idx, 10)
        if score > 0:
            scored.append((score, value))
    return [
        value
        for _, value in sorted(
            scored,
            key=lambda item: (-item[0], item[1]),
        )
    ]

def intersection_candidates(
    profiles: list[dict[str, Any]],
    hints: tuple[str, ...],
) -> dict[str, Any]:
    if not profiles:
        return {
            "all_candidates": [],
            "common_candidates": [],
            "unique_common": None,
        }

    semantic_sets = []
    all_values = set()
    for profile in profiles:
        values = set(profile["keys"]) | set(profile["attributes"])
        candidates = set(semantic_candidates(values, hints))
        semantic_sets.append(candidates)
        all_values |= candidates

    common = set.intersection(*semantic_sets) if semantic_sets else set()
    ordered_common = semantic_candidates(common, hints)
    unique_common = ordered_common[0] if len(ordered_common) == 1 else None

    return {
        "all_candidates": semantic_candidates(all_values, hints),
        "common_candidates": ordered_common,
        "unique_common": unique_common,
    }

def tests_referencing(source_path: Path) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    stem = source_path.stem
    module_tail = str(source_path.relative_to(PROJECT)).replace("/", ".").removesuffix(".py")
    hits = []

    if not root.exists():
        return hits

    for test in root.rglob("*.py"):
        try:
            text = test.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        if stem not in text and module_tail not in text:
            continue
        assertions = [
            line.strip()
            for line in text.splitlines()
            if line.strip().startswith("assert ")
            or "pytest.raises" in line
        ]
        hits.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:25],
        })
    return hits

# ------------------------------------------------------------------
# 1. Frozen validated runtime prerequisites.
# ------------------------------------------------------------------
r33 = load_json(R33_REPORT)
r32 = load_json(R32_REPORT)
authority = load_json(AUTHORITY)
mincfg = load_json(MINCFG)
preexec = load_json(PREEXEC)

if r33.get("status") != "PASS":
    raise AuditError("R33_R4_NOT_PASS")
for key in (
    "same_pid_single_batch_reverse_requests",
    "batch_composition_parity_pass",
    "order_parity_pass",
    "cross_path_parity_pass",
    "resident_worker_closed",
    "gpu_clear_after_resident",
    "gpu_clear_after_each_cli",
):
    if r33.get(key) is not True:
        raise AuditError(f"R33_R4_REQUIRED_PROOF_FALSE:{key}")
if r33.get("terminal_reward_thresholds_modified") is not False:
    raise AuditError("R33_R4_TERMINAL_THRESHOLDS_MODIFIED")
if r33.get("promotion_thresholds_modified") is not False:
    raise AuditError("R33_R4_PROMOTION_THRESHOLDS_MODIFIED")
if r33.get("source_modified") is not False:
    raise AuditError("R33_R4_SOURCE_MODIFIED")

if r32.get("status") != "PASS":
    raise AuditError("R32_NOT_PASS")
if r32.get("authority_sha256") != authority_sha:
    raise AuditError("R32_AUTHORITY_DIFFERS")
if r32.get("worker_sha256") != worker_sha:
    raise AuditError("R32_WORKER_DIFFERS")
if r32.get("client_sha256") != client_sha:
    raise AuditError("R32_CLIENT_DIFFERS")

if sha(AUTHORITY) != authority_sha:
    raise AuditError("AUTHORITY_SHA_DIFFERS")
if sha(ADAPTER) != adapter_sha:
    raise AuditError("ADAPTER_SHA_DIFFERS")
if sha(CLIENT) != client_sha:
    raise AuditError("CLIENT_SHA_DIFFERS")
if sha(WORKER) != worker_sha:
    raise AuditError("WORKER_SHA_DIFFERS")
if sha(MINCFG) != mincfg_sha:
    raise AuditError("MINCFG_SHA_DIFFERS")
if sha(PREEXEC) != preexec_sha:
    raise AuditError("PREEXEC_SHA_DIFFERS")

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise AuditError("AUTHORITY_PROTOCOL_DIFFERS")

if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_INHERITANCE_ALLOWED")

preexec_blob = json.dumps(preexec, sort_keys=True).lower()
if "exact-terminal-subchain-preexecution-authority-v1" not in preexec_blob:
    raise AuditError("PREEXEC_CONTRACT_NOT_FOUND")
for token in ("esmfold", "dssp", "boltz", "physics", "terminal"):
    if token not in preexec_blob:
        raise AuditError(f"PREEXEC_REQUIRED_TOKEN_MISSING:{token}")

# ------------------------------------------------------------------
# 2. Adapter -> resident client exact binding.
# ------------------------------------------------------------------
adapter_profile = class_profile(ADAPTER, "RunScopedESMFoldAdapter")
client_profile = class_profile(CLIENT, "ESMFoldResidentWorkerClient")
adapter_binding = adapter_contract(adapter_profile)
client_binding = client_contract(client_profile)

adapter_client_binding_ready = bool(
    adapter_binding["binding_ready"]
    and client_binding["binding_ready"]
)

proposed_binding = {
    "backend_factory":
        "lambda: ESMFoldResidentWorkerClient(config).start()",
    "predictor":
        "lambda client, records: client.predict_records(records)",
    "healthcheck":
        "lambda client: client.health()",
    "cleanup":
        "lambda client: client.close()",
    "adapter_request_type":
        "list[dict(record_id:str, sequence:str)]",
}

# ------------------------------------------------------------------
# 3. Existing terminal artifact surface and bridge decision.
# ------------------------------------------------------------------
profiles = {
    path.name: source_profile(path)
    for path in SOURCE_PATHS
}

by_rel = {
    profile["path"]: profile
    for profile in profiles.values()
}

def prof(rel: str) -> dict[str, Any]:
    return by_rel[rel]

workplan_profiles = [
    prof("scripts/data/build_mcts_portfolio_esmfold_workplan.py"),
    prof("scripts/data/build_structure_terminal_workplan.py"),
    prof("src/foldbindrl/terminal/production_workplan.py"),
]
esmfold_profiles = [
    prof("src/foldbindrl/mcts/portfolio_esmfold_bridge.py"),
    prof("src/foldbindrl/workers/terminal_esmfold.py"),
    prof("scripts/run/run_terminal_workplan_esmfold.py"),
]
downstream_profiles = [
    prof("scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"),
    prof("scripts/data/cache_production_terminal_evaluations.py"),
    prof("scripts/data/evaluate_mcts_portfolio_monomer_gate.py"),
    prof("scripts/data/evaluate_production_monomer_gate.py"),
]

# Pairwise semantic intersections give evidence for the existing artifact
# contract. A unique field is useful, but non-unique candidate lists are kept as
# blockers instead of guessed.
sequence_contract = intersection_candidates(
    workplan_profiles + esmfold_profiles,
    SEQUENCE_HINTS,
)
identity_contract = intersection_candidates(
    workplan_profiles + esmfold_profiles,
    IDENTITY_HINTS,
)
pdb_contract = intersection_candidates(
    esmfold_profiles + downstream_profiles,
    PDB_HINTS,
)
workplan_contract = intersection_candidates(
    workplan_profiles + esmfold_profiles,
    WORKPLAN_HINTS,
)

legacy_cli_surface_present = bool(
    any(
        profile["esmfold_subprocess_count"] > 0
        for profile in esmfold_profiles
    )
    or (
        "esmfold" in json.dumps(
            [
                profile["keys"] + profile["attributes"]
                for profile in esmfold_profiles
            ]
        ).lower()
    )
)

# A direct injected callable surface would allow reuse without a new bridge.
# Find functions accepting runner/predictor/client/backend/provider/callback.
injected_function_records = []
for profile in esmfold_profiles:
    for fn in profile["functions"]:
        args = [
            rec["name"]
            for rec in fn["arguments"]
        ]
        injected_args = [
            name for name in args
            if any(
                token in name.lower()
                for token in (
                    "predictor", "runner", "client", "backend",
                    "provider", "callback", "worker",
                )
            )
        ]
        if injected_args:
            injected_function_records.append({
                "path": profile["path"],
                "symbol": fn["symbol"],
                "line": fn["line"],
                "injected_arguments": injected_args,
            })

existing_injection_ready = bool(injected_function_records)
thin_resident_bridge_required = not existing_injection_ready

# Artifact surface is ready when exact source exposes all three semantic domains
# somewhere across the established chain. Unique names are not required at this
# audit stage; ambiguous names will require the bridge implementation to bind
# them from exact source/tests rather than guessing.
artifact_surface_ready = bool(
    sequence_contract["all_candidates"]
    and identity_contract["all_candidates"]
    and pdb_contract["all_candidates"]
)

test_evidence = {
    profile["path"]: tests_referencing(PROJECT / profile["path"])
    for profile in profiles.values()
}
relevant_test_count = sum(len(v) for v in test_evidence.values())

# ------------------------------------------------------------------
# 4. Minimal terminal-only implementation boundary.
# ------------------------------------------------------------------
terminal_entrypoint = PROJECT / "scripts/run/run_controlled_terminal_only_evaluation.py"
terminal_entrypoint_exists = terminal_entrypoint.is_file()

resident_bridge_target = (
    "src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
    if thin_resident_bridge_required
    else None
)
resident_bridge_test = (
    "tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
    if thin_resident_bridge_required
    else None
)

# Existing production CLI sources stay intact; new controlled code selects the
# resident path. This avoids modifying legacy production-compatible evidence.
core_source_modification_required = False
existing_legacy_esmfold_sources_preserved = True

# We deliberately split implementation: first add/test the thin resident bridge
# and adapter binding; only then build the top-level terminal-only orchestrator
# against a concrete resident artifact contract. This is safer than modifying
# the bridge and full terminal chain in the same stage.
bridge_implementation_ready = bool(
    adapter_client_binding_ready
    and artifact_surface_ready
    and thin_resident_bridge_required
    and relevant_test_count > 0
)

entrypoint_implementation_deferred = bool(
    bridge_implementation_ready
)

blockers = []
if not adapter_client_binding_ready:
    blockers.append("ADAPTER_RESIDENT_CLIENT_BINDING_NOT_READY")
if not artifact_surface_ready:
    blockers.append("TERMINAL_ESMFOLD_ARTIFACT_SURFACE_NOT_READY")
if thin_resident_bridge_required and relevant_test_count == 0:
    blockers.append("NO_RELEVANT_TERMINAL_ESMFOLD_TEST_EVIDENCE")
if not thin_resident_bridge_required:
    # Not a hard blocker: if injection exists, next stage should bind it rather
    # than create a redundant bridge.
    pass

contract_ready = len(blockers) == 0

if contract_ready and thin_resident_bridge_required:
    classification = (
        "REAL_VALIDATED_RESIDENT_ESMFOLD_RUNTIME_BINDING_READY_"
        "EXISTING_TERMINAL_ESMFOLD_CHAIN_HAS_NO_DIRECT_RESIDENT_INJECTION_"
        "THIN_AUTHORITY_BOUND_RESIDENT_ARTIFACT_BRIDGE_READY_FOR_"
        "BACKUP_AND_IMPLEMENTATION_WITH_LEGACY_CLI_PATH_PRESERVED"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R35_BACKUP_AND_IMPLEMENT_AUTHORITY_BOUND_"
        "TERMINAL_ESMFOLD_RESIDENT_BRIDGE_WITH_UNIT_TESTS"
    )
elif contract_ready:
    classification = (
        "REAL_VALIDATED_RESIDENT_ESMFOLD_RUNTIME_BINDING_READY_"
        "EXISTING_TERMINAL_ESMFOLD_INJECTION_SURFACE_RESOLVED_"
        "READY_FOR_BACKUP_AND_BINDING_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R35_BACKUP_AND_BIND_EXISTING_TERMINAL_"
        "ESMFOLD_INJECTION_TO_RUN_SCOPED_RESIDENT_CLIENT_WITH_UNIT_TESTS"
    )
else:
    classification = (
        "RESIDENT_ESMFOLD_RUNTIME_VALIDATED_BUT_ADAPTER_OR_TERMINAL_"
        "ARTIFACT_BINDING_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R35_AUDIT_REMAINING_RESIDENT_ESMFOLD_"
        "TERMINAL_BINDING_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R34",
    "status": "PASS",
    "classification": classification,
    "r33_r4_validated": True,
    "microbatch_semantics_validated": True,
    "authority_sha256": authority_sha,
    "adapter_sha256": adapter_sha,
    "client_sha256": client_sha,
    "worker_sha256": worker_sha,
    "minimal_terminal_config_authority_sha256": mincfg_sha,
    "terminal_preexecution_authority_sha256": preexec_sha,
    "adapter_profile": adapter_profile,
    "client_profile": client_profile,
    "adapter_binding": adapter_binding,
    "client_binding": client_binding,
    "proposed_binding": proposed_binding,
    "adapter_client_binding_ready": adapter_client_binding_ready,
    "source_profiles": profiles,
    "source_sha256": {
        profile["path"]: profile["sha256"]
        for profile in profiles.values()
    },
    "sequence_field_contract": sequence_contract,
    "identity_field_contract": identity_contract,
    "pdb_field_contract": pdb_contract,
    "workplan_field_contract": workplan_contract,
    "artifact_surface_ready": artifact_surface_ready,
    "legacy_cli_surface_present": legacy_cli_surface_present,
    "injected_function_records": injected_function_records,
    "existing_injection_ready": existing_injection_ready,
    "thin_resident_bridge_required": thin_resident_bridge_required,
    "test_evidence": test_evidence,
    "relevant_test_count": relevant_test_count,
    "resident_bridge_target": resident_bridge_target,
    "resident_bridge_test": resident_bridge_test,
    "terminal_entrypoint_target":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
    "terminal_entrypoint_exists": terminal_entrypoint_exists,
    "entrypoint_implementation_deferred":
        entrypoint_implementation_deferred,
    "core_source_modification_required":
        core_source_modification_required,
    "existing_legacy_esmfold_sources_preserved":
        existing_legacy_esmfold_sources_preserved,
    "bridge_implementation_ready": bridge_implementation_ready,
    "contract_ready": contract_ready,
    "blockers": blockers,
    "source_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "production_execution_allowed": False,
    "next": next_stage,
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R33_R4_VALIDATED=true",
        "MICROBATCH_SEMANTICS_VALIDATED=true",
        f"AUTHORITY_SHA256={authority_sha}",
        f"ADAPTER_SHA256={adapter_sha}",
        f"CLIENT_SHA256={client_sha}",
        f"WORKER_SHA256={worker_sha}",
        f"ADAPTER_CLIENT_BINDING_READY={'true' if adapter_client_binding_ready else 'false'}",
        f"ARTIFACT_SURFACE_READY={'true' if artifact_surface_ready else 'false'}",
        "SEQUENCE_FIELD_CANDIDATES="
        + json.dumps(sequence_contract["all_candidates"], separators=(",", ":")),
        "IDENTITY_FIELD_CANDIDATES="
        + json.dumps(identity_contract["all_candidates"], separators=(",", ":")),
        "PDB_FIELD_CANDIDATES="
        + json.dumps(pdb_contract["all_candidates"], separators=(",", ":")),
        f"LEGACY_CLI_SURFACE_PRESENT={'true' if legacy_cli_surface_present else 'false'}",
        f"EXISTING_INJECTION_READY={'true' if existing_injection_ready else 'false'}",
        f"THIN_RESIDENT_BRIDGE_REQUIRED={'true' if thin_resident_bridge_required else 'false'}",
        f"RELEVANT_TEST_COUNT={relevant_test_count}",
        f"RESIDENT_BRIDGE_TARGET={resident_bridge_target or ''}",
        f"RESIDENT_BRIDGE_TEST={resident_bridge_test or ''}",
        "TERMINAL_ENTRYPOINT_TARGET=scripts/run/run_controlled_terminal_only_evaluation.py",
        f"TERMINAL_ENTRYPOINT_EXISTS={'true' if terminal_entrypoint_exists else 'false'}",
        f"ENTRYPOINT_IMPLEMENTATION_DEFERRED={'true' if entrypoint_implementation_deferred else 'false'}",
        "CORE_SOURCE_MODIFICATION_REQUIRED=false",
        "EXISTING_LEGACY_ESMFOLD_SOURCES_PRESERVED=true",
        f"BRIDGE_IMPLEMENTATION_READY={'true' if bridge_implementation_ready else 'false'}",
        f"CONTRACT_READY={'true' if contract_ready else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        "SOURCE_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## ADAPTER PROFILE ########\n"
    + json.dumps(adapter_profile, indent=2, sort_keys=True, default=str)
    + "\n\n######## CLIENT PROFILE ########\n"
    + json.dumps(client_profile, indent=2, sort_keys=True, default=str)
    + "\n\n######## PROPOSED BINDING ########\n"
    + json.dumps(proposed_binding, indent=2, sort_keys=True)
    + "\n\n######## SOURCE PROFILES ########\n"
    + json.dumps(profiles, indent=2, sort_keys=True, default=str)
    + "\n\n######## FIELD CONTRACTS ########\n"
    + json.dumps(
        {
            "sequence": sequence_contract,
            "identity": identity_contract,
            "pdb": pdb_contract,
            "workplan": workplan_contract,
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## TEST EVIDENCE ########\n"
    + json.dumps(test_evidence, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R34 FAILURE ====="
  tail -460 "$LOG"
  fail "$rc" "RUN_SCOPED_ADAPTER_RESIDENT_CLIENT_TERMINAL_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R33_R4_VALIDATED|MICROBATCH_SEMANTICS_VALIDATED|AUTHORITY_SHA256|ADAPTER_SHA256|CLIENT_SHA256|WORKER_SHA256|ADAPTER_CLIENT_BINDING_READY|ARTIFACT_SURFACE_READY|SEQUENCE_FIELD_CANDIDATES|IDENTITY_FIELD_CANDIDATES|PDB_FIELD_CANDIDATES|LEGACY_CLI_SURFACE_PRESENT|EXISTING_INJECTION_READY|THIN_RESIDENT_BRIDGE_REQUIRED|RELEVANT_TEST_COUNT|RESIDENT_BRIDGE_TARGET|RESIDENT_BRIDGE_TEST|TERMINAL_ENTRYPOINT_TARGET|TERMINAL_ENTRYPOINT_EXISTS|ENTRYPOINT_IMPLEMENTATION_DEFERRED|CORE_SOURCE_MODIFICATION_REQUIRED|EXISTING_LEGACY_ESMFOLD_SOURCES_PRESERVED|BRIDGE_IMPLEMENTATION_READY|CONTRACT_READY|BLOCKERS|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
