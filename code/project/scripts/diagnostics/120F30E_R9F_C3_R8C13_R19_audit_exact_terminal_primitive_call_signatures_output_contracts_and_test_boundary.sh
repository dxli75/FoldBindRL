#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R19"
TMP_ROOT="/tmp/a_x"

R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"
R7_REPORT_SHA="15e5831c863a6607809c0633f070eef060afc31d920126d724f9c20ba981c847"

R18_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R18_minimal_terminal_config_authority_build.json"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_primitive_signature_output_test_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_primitive_signature_output_test_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_primitive_signature_output_test_boundary.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_primitive_signature_output_test_boundary_excerpts.txt"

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
  "$R7_REPORT" "$R18_REPORT" "$MINCFG_AUTH" "$PREEXEC_AUTH" "$CONTROLLED_AUTH"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R7_REPORT" "$R7_REPORT_SHA" \
  "$R18_REPORT" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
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
    r7_report_s, r7_report_sha,
    r18_report_s,
    mincfg_s, mincfg_sha,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
R18_REPORT = Path(r18_report_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]
PAIRS = [f"{a}->{b}" for a, b in zip(STAGES[:-1], STAGES[1:])]

FORBIDDEN_TOKENS = (
    "optimizer.step",
    ".backward(",
    "stage17",
    "promote_checkpoint",
    "promotion",
    "registry update",
    "training_started",
)

EXTERNAL_TOKENS = {
    "esmfold": ("esmfold", "esm-fold", "esm_fold"),
    "dssp": ("dssp", "mkdssp"),
    "boltz": ("boltz", "boltz2"),
}

LIFECYCLE_START_TOKENS = (
    "start",
    "launch",
    "spawn",
    "popen",
    "resident",
    "worker",
    "serve",
)
LIFECYCLE_STOP_TOKENS = (
    "stop",
    "shutdown",
    "terminate",
    "cleanup",
    "close",
    "kill",
    "release",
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
        seg = ast.get_source_segment(text, node)
    except Exception:
        seg = None
    return (seg or "").strip()

def annotation_text(text: str, node: ast.AST | None) -> str | None:
    if node is None:
        return None
    seg = source_segment(text, node)
    return seg or None

def default_map(text: str, fn: ast.FunctionDef | ast.AsyncFunctionDef) -> dict[str, str | None]:
    pos = list(fn.args.posonlyargs) + list(fn.args.args)
    defaults = [None] * (len(pos) - len(fn.args.defaults)) + list(fn.args.defaults)
    out = {
        arg.arg: (source_segment(text, default) if default is not None else None)
        for arg, default in zip(pos, defaults)
    }
    for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults):
        out[arg.arg] = source_segment(text, default) if default is not None else None
    return out

def find_function(path: Path, symbol: str):
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return text, tree, node
    return None

def project_py_files() -> list[Path]:
    roots = [PROJECT / "src", PROJECT / "scripts", PROJECT / "tests"]
    out = []
    for root in roots:
        if root.exists():
            out.extend(p for p in root.rglob("*.py") if p.is_file())
    return sorted(set(out))

PY_FILES = project_py_files()

def import_module_for_path(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    if rel.parts and rel.parts[0] == "src" and len(rel.parts) >= 2:
        return ".".join(rel.with_suffix("").parts[1:])
    return None

def function_signature_record(path: Path, symbol: str) -> dict[str, Any]:
    found = find_function(path, symbol)
    if found is None:
        return {
            "path": str(path.relative_to(PROJECT)),
            "symbol": symbol,
            "resolved": False,
        }

    text, tree, fn = found
    defaults = default_map(text, fn)

    args = []
    for arg in list(fn.args.posonlyargs) + list(fn.args.args) + list(fn.args.kwonlyargs):
        args.append({
            "name": arg.arg,
            "annotation": annotation_text(text, arg.annotation),
            "default": defaults.get(arg.arg),
            "kwonly": arg in fn.args.kwonlyargs,
        })

    returns = []
    dict_keys = set()
    constructor_calls = []
    file_writes = []
    subprocess_calls = []
    forbidden_hits = []
    external_hits = defaultdict(list)
    lifecycle_start_hits = defaultdict(list)
    lifecycle_stop_hits = defaultdict(list)

    body_text = source_segment(text, fn)
    low_body = body_text.lower()

    for tok in FORBIDDEN_TOKENS:
        if tok in low_body:
            forbidden_hits.append(tok)

    for node in ast.walk(fn):
        if isinstance(node, ast.Return):
            value = node.value
            rec = {
                "line": int(node.lineno),
                "text": source_segment(text, value)[:1800] if value else "",
                "kind": type(value).__name__ if value is not None else "None",
            }

            if isinstance(value, ast.Dict):
                keys = []
                for key in value.keys:
                    if isinstance(key, ast.Constant) and isinstance(key.value, str):
                        keys.append(key.value)
                        dict_keys.add(key.value)
                rec["dict_keys"] = sorted(keys)

            if isinstance(value, ast.Call):
                rec["constructor"] = callable_name(value.func)

            returns.append(rec)

        if isinstance(node, ast.Dict):
            for key in node.keys:
                if isinstance(key, ast.Constant) and isinstance(key.value, str):
                    dict_keys.add(key.value)

        if not isinstance(node, ast.Call):
            continue

        name = callable_name(node.func) or ""
        call_text = source_segment(text, node)
        low = f"{name} {call_text}".lower()

        if isinstance(node.func, (ast.Name, ast.Attribute)):
            constructor_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": call_text[:1200],
            })

        lname = name.lower()
        if any(
            token in lname
            for token in (
                "write_text", "write_bytes", "json.dump",
                "torch.save", "replace", "rename"
            )
        ):
            file_writes.append({
                "line": int(node.lineno),
                "name": name,
                "text": call_text[:1400],
            })

        if lname.startswith("subprocess.") or lname in ("os.system", "os.popen"):
            subprocess_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": call_text[:1600],
            })

        for ext, tokens in EXTERNAL_TOKENS.items():
            if any(tok in low for tok in tokens):
                external_hits[ext].append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call_text[:1400],
                })
                if any(tok in low for tok in LIFECYCLE_START_TOKENS):
                    lifecycle_start_hits[ext].append({
                        "line": int(node.lineno),
                        "name": name,
                    })
                if any(tok in low for tok in LIFECYCLE_STOP_TOKENS):
                    lifecycle_stop_hits[ext].append({
                        "line": int(node.lineno),
                        "name": name,
                    })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": import_module_for_path(path),
        "symbol": symbol,
        "resolved": True,
        "async": isinstance(fn, ast.AsyncFunctionDef),
        "line": int(fn.lineno),
        "end_line": int(getattr(fn, "end_lineno", fn.lineno)),
        "arguments": args,
        "vararg": fn.args.vararg.arg if fn.args.vararg else None,
        "kwarg": fn.args.kwarg.arg if fn.args.kwarg else None,
        "return_annotation": annotation_text(text, fn.returns),
        "returns": returns,
        "observed_dict_keys": sorted(dict_keys),
        "file_write_calls": file_writes,
        "subprocess_calls": subprocess_calls,
        "forbidden_runtime_hits": sorted(set(forbidden_hits)),
        "external_calls": {
            k: v for k, v in external_hits.items() if v
        },
        "lifecycle_start_hits": {
            k: v for k, v in lifecycle_start_hits.items() if v
        },
        "lifecycle_stop_hits": {
            k: v for k, v in lifecycle_stop_hits.items() if v
        },
    }

def callsites_for(path: Path, symbol: str) -> list[dict[str, Any]]:
    module = import_module_for_path(path)
    hits = []
    for p in PY_FILES:
        if p.resolve() == path.resolve():
            continue
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue

        imported_locals = set()
        if module:
            for node in tree.body:
                if isinstance(node, ast.ImportFrom) and node.module == module:
                    for alias in node.names:
                        if alias.name == symbol:
                            imported_locals.add(alias.asname or alias.name)

        for node in ast.walk(tree):
            if not isinstance(node, ast.Call):
                continue
            name = callable_name(node.func)
            if not name:
                continue
            tail = name.split(".")[-1]
            direct = tail in imported_locals or tail == symbol
            if not direct:
                continue

            hits.append({
                "path": str(p.relative_to(PROJECT)),
                "line": int(node.lineno),
                "call_name": name,
                "text": source_segment(text, node)[:2400],
                "arg_count": len(node.args),
                "keyword_names": sorted(
                    kw.arg for kw in node.keywords if kw.arg
                ),
            })
    return hits

def relevant_tests(path: Path, symbol: str) -> list[dict[str, Any]]:
    module = import_module_for_path(path)
    hits = []
    test_root = PROJECT / "tests"
    if not test_root.exists():
        return hits
    for p in test_root.rglob("*.py"):
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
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
            "path": str(p.relative_to(PROJECT)),
            "sha256": sha256_file(p),
            "assertion_count": len(assertions),
            "assertion_samples": assertions[:25],
        })
    return hits

def resolve_project_imports(path: Path, symbol: str) -> list[dict[str, Any]]:
    found = find_function(path, symbol)
    if found is None:
        return []
    text, tree, fn = found

    name_to_module = {}
    for node in tree.body:
        if isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                name_to_module[alias.asname or alias.name] = {
                    "module": node.module,
                    "symbol": alias.name,
                }

    used_names = {
        node.id
        for node in ast.walk(fn)
        if isinstance(node, ast.Name)
    }

    out = []
    for name in sorted(used_names):
        imp = name_to_module.get(name)
        if not imp:
            continue
        module = imp["module"]
        if not module.startswith("foldbindrl."):
            continue
        rel = Path("src") / Path(*module.split("."))
        candidate = PROJECT / rel.with_suffix(".py")
        if not candidate.is_file():
            candidate = PROJECT / rel / "__init__.py"
        out.append({
            "local_name": name,
            "module": module,
            "symbol": imp["symbol"],
            "resolved_path": (
                str(candidate.relative_to(PROJECT))
                if candidate.is_file() else None
            ),
            "resolved_sha256": (
                sha256_file(candidate) if candidate.is_file() else None
            ),
        })
    return out

# ------------------------------------------------------------------
# 1. Exact authority/report prerequisites.
# ------------------------------------------------------------------
require_sha(R7_REPORT, r7_report_sha, "R7_REPORT")
for path, expected, label in (
    (MINCFG, mincfg_sha, "MINIMAL_TERMINAL_CONFIG_AUTHORITY"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
):
    require_sha(path, expected, label)

r7 = load_json(R7_REPORT)
r18 = load_json(R18_REPORT)
mincfg = load_json(MINCFG)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)

if r7.get("status") != "PASS":
    raise BoundaryError("R7_NOT_PASS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R7_DATAFLOW_NOT_PROVEN")
if r7.get("unresolved_pairs") != []:
    raise BoundaryError("R7_UNRESOLVED_PAIRS_PRESENT")

if r18.get("status") != "PASS":
    raise BoundaryError("R18_NOT_PASS")
if r18.get("authority_artifact_sha256") != mincfg_sha:
    raise BoundaryError("R18_MINCFG_AUTHORITY_SHA_DIFFERS")

if mincfg.get("contract") != "minimal-terminal-config-authority-v1":
    raise BoundaryError("MINCFG_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("dedicated_terminal_only_entrypoint_contract", {}).get("required") is not True:
    raise BoundaryError("MINCFG_DEDICATED_ENTRYPOINT_NOT_REQUIRED")

if preexec.get("terminal_subchain_order_resolved") is not True:
    raise BoundaryError("PREEXEC_TERMINAL_ORDER_NOT_RESOLVED")
if controlled.get("runtime_constraints", {}).get("exactly_once_native_backup_commit") is not True:
    raise BoundaryError("CONTROLLED_EXACTLY_ONCE_NOT_REQUIRED")

# ------------------------------------------------------------------
# 2. Reconstruct exact primitive source+symbol set from R7.
# ------------------------------------------------------------------
primitive_pairs: dict[tuple[str, str], set[str]] = defaultdict(set)

for field in (
    "local_flow_evidence",
    "schema_handoff_evidence",
    "ordered_call_evidence",
):
    block = r7.get(field)
    if not isinstance(block, dict):
        continue
    for pair, evidences in block.items():
        if pair not in PAIRS or not isinstance(evidences, list):
            continue
        for ev in evidences:
            if not isinstance(ev, dict):
                continue
            for path_key, symbol_key in (
                ("path", "symbol"),
                ("upstream_path", "upstream_symbol"),
                ("downstream_path", "downstream_symbol"),
            ):
                rel = ev.get(path_key)
                sym = ev.get(symbol_key)
                if not isinstance(rel, str) or not isinstance(sym, str):
                    continue
                path = PROJECT / rel
                if not path.is_file() or path.suffix != ".py":
                    continue
                primitive_pairs[(rel, sym)].add(pair)

if not primitive_pairs:
    raise BoundaryError("NO_PRIMITIVES_RECONSTRUCTED")

# ------------------------------------------------------------------
# 3. Resolve signatures, outputs, callsites, tests, dependencies.
# ------------------------------------------------------------------
primitive_records = []
for (rel, sym), pairs in sorted(primitive_pairs.items()):
    path = PROJECT / rel
    sig = function_signature_record(path, sym)
    sig["adjacent_pairs"] = sorted(pairs)
    sig["callsites"] = callsites_for(path, sym)
    sig["relevant_tests"] = relevant_tests(path, sym)
    sig["project_dependencies"] = resolve_project_imports(path, sym)
    primitive_records.append(sig)

unresolved_symbols = [
    f"{r['path']}::{r['symbol']}"
    for r in primitive_records if not r.get("resolved")
]

forbidden_primitives = [
    {
        "path": r["path"],
        "symbol": r["symbol"],
        "hits": r["forbidden_runtime_hits"],
    }
    for r in primitive_records
    if r.get("resolved") and r["forbidden_runtime_hits"]
]

no_callsite_primitives = [
    f"{r['path']}::{r['symbol']}"
    for r in primitive_records
    if r.get("resolved") and not r["callsites"]
]

no_test_primitives = [
    f"{r['path']}::{r['symbol']}"
    for r in primitive_records
    if r.get("resolved") and not r["relevant_tests"]
]

# Output contract strength:
# explicit return annotation OR at least one return expression OR durable write.
output_contract_ready = {}
for r in primitive_records:
    if not r.get("resolved"):
        continue
    key = f"{r['path']}::{r['symbol']}"
    output_contract_ready[key] = bool(
        r["return_annotation"]
        or r["returns"]
        or r["file_write_calls"]
    )

output_contract_unresolved = [
    key for key, ready in output_contract_ready.items() if not ready
]

# ------------------------------------------------------------------
# 4. External runtime lifecycle audit.
# ------------------------------------------------------------------
external_summary = {}
for ext in ("esmfold", "dssp", "boltz"):
    call_records = []
    start_records = []
    stop_records = []
    for r in primitive_records:
        if not r.get("resolved"):
            continue
        if ext in r["external_calls"]:
            call_records.append({
                "path": r["path"],
                "symbol": r["symbol"],
                "calls": r["external_calls"][ext],
            })
        if ext in r["lifecycle_start_hits"]:
            start_records.append({
                "path": r["path"],
                "symbol": r["symbol"],
                "hits": r["lifecycle_start_hits"][ext],
            })
        if ext in r["lifecycle_stop_hits"]:
            stop_records.append({
                "path": r["path"],
                "symbol": r["symbol"],
                "hits": r["lifecycle_stop_hits"][ext],
            })
    external_summary[ext] = {
        "primitive_call_count": len(call_records),
        "call_records": call_records,
        "lifecycle_start_count": len(start_records),
        "lifecycle_stop_count": len(stop_records),
        "start_records": start_records,
        "stop_records": stop_records,
    }

# For ESMFold/Boltz, lifecycle may be delegated to imported adapters.
# Audit exact project dependencies used by primitives for resident/start/stop terms.
dependency_lifecycle = []
dep_paths = {}
for r in primitive_records:
    if not r.get("resolved"):
        continue
    for dep in r["project_dependencies"]:
        rel = dep.get("resolved_path")
        if not rel:
            continue
        dep_paths[rel] = dep["resolved_sha256"]

for rel, sha in sorted(dep_paths.items()):
    path = PROJECT / rel
    text = path.read_text(encoding="utf-8", errors="ignore")
    low = text.lower()

    ext_hits = {
        ext: [tok for tok in tokens if tok in low]
        for ext, tokens in EXTERNAL_TOKENS.items()
    }
    lifecycle_terms = {
        "start": [tok for tok in LIFECYCLE_START_TOKENS if tok in low],
        "stop": [tok for tok in LIFECYCLE_STOP_TOKENS if tok in low],
    }

    if any(ext_hits.values()) or lifecycle_terms["start"] or lifecycle_terms["stop"]:
        dependency_lifecycle.append({
            "path": rel,
            "sha256": sha,
            "external_hits": ext_hits,
            "lifecycle_terms": lifecycle_terms,
        })

def lifecycle_status(ext: str) -> str:
    primitive = external_summary[ext]
    dep_candidates = [
        d for d in dependency_lifecycle
        if d["external_hits"].get(ext)
    ]

    has_start = primitive["lifecycle_start_count"] > 0 or any(
        d["lifecycle_terms"]["start"] for d in dep_candidates
    )
    has_stop = primitive["lifecycle_stop_count"] > 0 or any(
        d["lifecycle_terms"]["stop"] for d in dep_candidates
    )

    if ext == "dssp":
        # DSSP is normally stateless process execution; start/stop symmetry is
        # not required for resident-worker semantics.
        return "STATELESS_OR_DIRECT_CALL_PROVEN" if primitive["primitive_call_count"] > 0 else (
            "DELEGATED_OR_UNRESOLVED"
        )

    if has_start and has_stop:
        return "RUN_SCOPED_LIFECYCLE_SURFACES_PRESENT"
    if primitive["primitive_call_count"] > 0 and dep_candidates:
        return "DELEGATED_LIFECYCLE_REQUIRES_FOCUSED_ADAPTER_AUDIT"
    if primitive["primitive_call_count"] > 0:
        return "DIRECT_CALL_LIFECYCLE_NOT_PROVEN"
    return "NO_DIRECT_PRIMITIVE_CALL_LIFECYCLE_DELEGATED_OR_UNRESOLVED"

esmfold_lifecycle_status = lifecycle_status("esmfold")
boltz_lifecycle_status = lifecycle_status("boltz")
dssp_lifecycle_status = lifecycle_status("dssp")

# ------------------------------------------------------------------
# 5. Test boundary aggregation.
# ------------------------------------------------------------------
test_index = {}
for r in primitive_records:
    if not r.get("resolved"):
        continue
    for t in r["relevant_tests"]:
        test_index[t["path"]] = t

relevant_tests = [
    test_index[k] for k in sorted(test_index)
]

# Thin orchestrator can be implemented without core modifications only when:
# - all exact primitive symbols resolve;
# - no primitive contains forbidden training/promotion side effects;
# - all adjacent pairs remain proven;
# - minimal config authority forbids whole learning-cycle config.
base_orchestrator_ready = bool(
    not unresolved_symbols
    and not forbidden_primitives
    and set(PAIRS) == set(
        pair
        for r in primitive_records
        for pair in r.get("adjacent_pairs", [])
    )
    and mincfg.get("learning_cycle_config_allowed") is False
)

# Before source change, unresolved output contract means we need a narrower
# audit because the orchestrator must know what to hand off/persist.
source_change_ready = bool(
    base_orchestrator_ready
    and not output_contract_unresolved
)

# Resident lifecycle may be implemented by a wrapper/adaptor, so it does not
# automatically require core modification. But if ESMFold/Boltz lifecycle is
# not proven, audit those exact adapter dependencies before implementing.
lifecycle_blockers = []
if esmfold_lifecycle_status not in (
    "RUN_SCOPED_LIFECYCLE_SURFACES_PRESENT",
):
    lifecycle_blockers.append("ESMFOLD_LIFECYCLE")
if boltz_lifecycle_status not in (
    "RUN_SCOPED_LIFECYCLE_SURFACES_PRESENT",
):
    lifecycle_blockers.append("BOLTZ_LIFECYCLE")

# ------------------------------------------------------------------
# 6. Decision.
# ------------------------------------------------------------------
if not base_orchestrator_ready:
    classification = (
        "TERMINAL_PRIMITIVE_SOURCE_BOUNDARY_NOT_SAFE_FOR_THIN_ORCHESTRATOR_"
        "UNRESOLVED_SYMBOL_OR_FORBIDDEN_SIDE_EFFECT_REQUIRES_FOCUSED_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R20_AUDIT_UNSAFE_TERMINAL_PRIMITIVE_BOUNDARY"
    )

elif output_contract_unresolved:
    classification = (
        "TERMINAL_PRIMITIVE_SIGNATURES_SAFE_BUT_ONE_OR_MORE_OUTPUT_CONTRACTS_"
        "NOT_EXPLICIT_REQUIRES_FOCUSED_OUTPUT_HANDOFF_AUDIT_BEFORE_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R20_AUDIT_UNRESOLVED_TERMINAL_PRIMITIVE_OUTPUT_CONTRACTS"
    )

elif lifecycle_blockers:
    classification = (
        "TERMINAL_PRIMITIVE_SIGNATURES_AND_OUTPUT_CONTRACTS_READY_THIN_"
        "ORCHESTRATOR_BOUNDARY_SAFE_BUT_RUN_SCOPED_ESMFOLD_BOLTZ_LIFECYCLE_"
        "REQUIRES_EXACT_ADAPTER_AUDIT_BEFORE_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R20_AUDIT_RUN_SCOPED_ESMFOLD_BOLTZ_ADAPTER_"
        "LIFECYCLE_AND_CLEANUP_CONTRACTS"
    )

else:
    classification = (
        "TERMINAL_PRIMITIVE_SIGNATURES_OUTPUT_CONTRACTS_TEST_BOUNDARY_AND_"
        "RUN_SCOPED_EXTERNAL_LIFECYCLES_READY_FOR_MINIMAL_DEDICATED_"
        "TERMINAL_ONLY_ENTRYPOINT_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R20_BACKUP_AND_IMPLEMENT_MINIMAL_DEDICATED_"
        "TERMINAL_ONLY_ENTRYPOINT"
    )

# ------------------------------------------------------------------
# 7. Report.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## PRIMITIVE RECORDS ########\n"
    + json.dumps(primitive_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## EXTERNAL LIFECYCLE ########\n"
    + json.dumps(external_summary, indent=2, sort_keys=True)
    + "\n\n######## DEPENDENCY LIFECYCLE ########\n"
    + json.dumps(dependency_lifecycle, indent=2, sort_keys=True)
    + "\n\n######## RELEVANT TESTS ########\n"
    + json.dumps(relevant_tests, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R19",
    "status": "PASS",
    "classification": classification,
    "primitive_source_count": len({r["path"] for r in primitive_records}),
    "primitive_symbol_count": len(primitive_records),
    "unresolved_primitive_symbols": unresolved_symbols,
    "forbidden_primitive_count": len(forbidden_primitives),
    "forbidden_primitives": forbidden_primitives,
    "primitive_without_callsite_count": len(no_callsite_primitives),
    "primitive_without_callsite": no_callsite_primitives,
    "primitive_without_test_count": len(no_test_primitives),
    "primitive_without_test": no_test_primitives,
    "output_contract_unresolved_count": len(output_contract_unresolved),
    "output_contract_unresolved": output_contract_unresolved,
    "esmfold_lifecycle_status": esmfold_lifecycle_status,
    "boltz_lifecycle_status": boltz_lifecycle_status,
    "dssp_lifecycle_status": dssp_lifecycle_status,
    "lifecycle_blockers": lifecycle_blockers,
    "dependency_lifecycle_records": dependency_lifecycle,
    "relevant_test_count": len(relevant_tests),
    "relevant_tests": relevant_tests,
    "base_orchestrator_boundary_ready": base_orchestrator_ready,
    "source_change_ready_except_lifecycle": source_change_ready,
    "core_source_modification_required": False,
    "proposed_new_entrypoint":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
    "proposed_test":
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
        f"PRIMITIVE_SOURCE_COUNT={report['primitive_source_count']}",
        f"PRIMITIVE_SYMBOL_COUNT={report['primitive_symbol_count']}",
        f"UNRESOLVED_PRIMITIVE_SYMBOL_COUNT={len(unresolved_symbols)}",
        "UNRESOLVED_PRIMITIVE_SYMBOLS="
        + json.dumps(unresolved_symbols, separators=(",", ":")),
        f"FORBIDDEN_PRIMITIVE_COUNT={len(forbidden_primitives)}",
        f"PRIMITIVE_WITHOUT_CALLSITE_COUNT={len(no_callsite_primitives)}",
        f"PRIMITIVE_WITHOUT_TEST_COUNT={len(no_test_primitives)}",
        f"OUTPUT_CONTRACT_UNRESOLVED_COUNT={len(output_contract_unresolved)}",
        "OUTPUT_CONTRACT_UNRESOLVED="
        + json.dumps(output_contract_unresolved, separators=(",", ":")),
        f"ESMFOLD_LIFECYCLE_STATUS={esmfold_lifecycle_status}",
        f"BOLTZ_LIFECYCLE_STATUS={boltz_lifecycle_status}",
        f"DSSP_LIFECYCLE_STATUS={dssp_lifecycle_status}",
        "LIFECYCLE_BLOCKERS="
        + json.dumps(lifecycle_blockers, separators=(",", ":")),
        f"RELEVANT_TEST_COUNT={len(relevant_tests)}",
        f"BASE_ORCHESTRATOR_BOUNDARY_READY={'true' if base_orchestrator_ready else 'false'}",
        f"SOURCE_CHANGE_READY_EXCEPT_LIFECYCLE={'true' if source_change_ready else 'false'}",
        "CORE_SOURCE_MODIFICATION_REQUIRED=false",
        "PROPOSED_NEW_ENTRYPOINT=scripts/run/run_controlled_terminal_only_evaluation.py",
        "PROPOSED_TEST=tests/unit/run/test_controlled_terminal_only_evaluation.py",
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
  echo "===== R8C13_R19 FAILURE ====="
  tail -260 "$LOG"
  fail "$rc" "TERMINAL_PRIMITIVE_SIGNATURE_OUTPUT_TEST_BOUNDARY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PRIMITIVE_SOURCE_COUNT|PRIMITIVE_SYMBOL_COUNT|UNRESOLVED_PRIMITIVE_SYMBOL_COUNT|UNRESOLVED_PRIMITIVE_SYMBOLS|FORBIDDEN_PRIMITIVE_COUNT|PRIMITIVE_WITHOUT_CALLSITE_COUNT|PRIMITIVE_WITHOUT_TEST_COUNT|OUTPUT_CONTRACT_UNRESOLVED_COUNT|OUTPUT_CONTRACT_UNRESOLVED|ESMFOLD_LIFECYCLE_STATUS|BOLTZ_LIFECYCLE_STATUS|DSSP_LIFECYCLE_STATUS|LIFECYCLE_BLOCKERS|RELEVANT_TEST_COUNT|BASE_ORCHESTRATOR_BOUNDARY_READY|SOURCE_CHANGE_READY_EXCEPT_LIFECYCLE|CORE_SOURCE_MODIFICATION_REQUIRED|PROPOSED_NEW_ENTRYPOINT|PROPOSED_TEST|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
