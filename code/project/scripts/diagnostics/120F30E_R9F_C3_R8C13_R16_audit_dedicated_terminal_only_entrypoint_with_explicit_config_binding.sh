#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R16"
TMP_ROOT="/tmp/a_x"

R15_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R15_terminal_config_provenance_and_resume_safety.json"

R15_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R15_audit_exact_terminal_config_provenance_and_resume_safety.sh"
R15_SCRIPT_SHA="7f2749e1f284a93b71c8083878e198777269a19c28d4fe2930fdd22de3bc8a03"

R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

SELECTED_TERMINAL="$PROJECT/scripts/run/run_production_learning_cycle.py"
SELECTED_TERMINAL_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

CFG0="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json"
CFG0_SHA="1bcf7953e553ccad8db1bf2a6bb936633189158fef2c5bad9f153f7ab613692e"
CFG1="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v1.json"
CFG1_SHA="8491a1e89b414a830dd9d06ccbc78b26f37dfa869513547e8e53517522188a68"
CFG2="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
CFG2_SHA="278f62adafac8e4df4929bacc8ab174a300c18c780093a8588b805d0f4f1c712"
CFG3="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
CFG3_SHA="ea2978d54fdf3b8d9b6cc8b0500406ef8b3c85b0bbefc0e17ccc74dd75372c40"
CFG4="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
CFG4_SHA="8868da04afb23641856b6e81be4efcebfa2d6d41b149b45b75510ca8a8995fbf"

REPORT="${TMP_ROOT}/${STAGE}_dedicated_terminal_only_entrypoint_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_dedicated_terminal_only_entrypoint_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_dedicated_terminal_only_entrypoint_boundary.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_dedicated_terminal_only_entrypoint_excerpts.txt"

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
  "$R15_REPORT" "$R15_SCRIPT" "$R7_REPORT" \
  "$PREEXEC_AUTH" "$CONTROLLED_AUTH" "$PLAN" "$WORKPLAN" "$CANDIDATE_AUTH" \
  "$SELECTED_TERMINAL" \
  "$CFG0" "$CFG1" "$CFG2" "$CFG3" "$CFG4"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R15_REPORT" \
  "$R15_SCRIPT" "$R15_SCRIPT_SHA" \
  "$R7_REPORT" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$SELECTED_TERMINAL" "$SELECTED_TERMINAL_SHA" \
  "$CFG0" "$CFG0_SHA" \
  "$CFG1" "$CFG1_SHA" \
  "$CFG2" "$CFG2_SHA" \
  "$CFG3" "$CFG3_SHA" \
  "$CFG4" "$CFG4_SHA" \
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
    r15_report_s,
    r15_script_s, r15_script_sha,
    r7_report_s,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    production_s, production_sha,
    cfg0_s, cfg0_sha,
    cfg1_s, cfg1_sha,
    cfg2_s, cfg2_sha,
    cfg3_s, cfg3_sha,
    cfg4_s, cfg4_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R15_REPORT = Path(r15_report_s).resolve()
R15_SCRIPT = Path(r15_script_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
PRODUCTION = Path(production_s).resolve()
CONFIGS = [
    (Path(cfg0_s).resolve(), cfg0_sha),
    (Path(cfg1_s).resolve(), cfg1_sha),
    (Path(cfg2_s).resolve(), cfg2_sha),
    (Path(cfg3_s).resolve(), cfg3_sha),
    (Path(cfg4_s).resolve(), cfg4_sha),
]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

PROPOSED_ENTRYPOINT = "scripts/run/run_controlled_terminal_only_evaluation.py"
PROPOSED_TEST = "tests/unit/run/test_controlled_terminal_only_evaluation.py"

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]

ROLE_TOKENS = {
    "terminal_candidate_materialization": (
        "terminal_candidate", "terminal_portfolio",
        "candidate_portfolio", "materialize", "portfolio",
    ),
    "ESMFold_monomer_evaluation": (
        "esmfold", "esm-fold", "esm_fold",
    ),
    "DSSP_monomer_hard_gate": (
        "dssp", "mkdssp", "monomer_gate", "monomer_filter",
    ),
    "Boltz_complex_evaluation": (
        "boltz", "boltz2",
    ),
    "target_patch_and_physics_evaluation": (
        "target_patch", "target patch", "physics",
        "interface", "contact", "anchor",
    ),
    "frozen_terminal_value": (
        "terminal_value", "terminal value", "reward_ready",
        "frozen_terminal", "native_terminal",
    ),
}

TERMINAL_CONFIG_TOKENS = (
    "terminal", "esmfold", "esm_fold", "dssp", "monomer",
    "boltz", "complex", "reward", "physics", "interface",
    "target_patch", "target", "receptor", "anchor", "sequence_gate",
)

FORBIDDEN_RUNTIME_TOKENS = (
    "optimizer.step", ".backward(", "train(", "training",
    "promotion", "promote", "registry update", "stage17",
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
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

def flatten(x: Any, prefix: tuple[str, ...] = ()) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if isinstance(x, dict):
        for k, v in x.items():
            out.update(flatten(v, prefix + (str(k),)))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            out.update(flatten(v, prefix + (str(i),)))
    else:
        out[".".join(prefix)] = x
    return out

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

def role_hits(text: str) -> list[str]:
    low = text.lower()
    return [
        role for role, toks in ROLE_TOKENS.items()
        if any(tok in low for tok in toks)
    ]

def parse_python(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    imports = []
    functions = []
    calls = []
    options = []
    write_calls = []

    for node in tree.body:
        if isinstance(node, ast.ImportFrom):
            module = node.module or ""
            for alias in node.names:
                imports.append({
                    "module": module,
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
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [a.arg for a in node.args.args] + [
                    a.arg for a in node.args.kwonlyargs
                ],
                "roles": role_hits(body),
                "forbidden_runtime_hits": [
                    tok for tok in FORBIDDEN_RUNTIME_TOKENS
                    if tok in body.lower()
                ],
            })

        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        text_call = source_segment(text, node)
        calls.append({
            "line": int(node.lineno),
            "name": name,
            "roles": role_hits(text_call),
            "text": text_call[:2200],
        })

        lname = (name or "").lower()
        if any(
            tok in lname
            for tok in (
                "write_text", "write_bytes", "json.dump",
                "torch.save", "replace", "rename"
            )
        ):
            write_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": text_call[:1800],
            })

        if name and name.endswith("add_argument"):
            opts = []
            kwargs = {}
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    opts.append(arg.value)
            for kw in node.keywords:
                if kw.arg:
                    kwargs[kw.arg] = source_segment(text, kw.value)
            if opts:
                options.append({
                    "line": int(node.lineno),
                    "options": opts,
                    "kwargs": kwargs,
                })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "text": text,
        "imports": imports,
        "functions": functions,
        "calls": calls,
        "options": options,
        "write_calls": write_calls,
    }

def resolve_project_module(module: str) -> Path | None:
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

def relevant_test_files(symbols: set[str], modules: set[str]) -> list[dict[str, Any]]:
    out = []
    roots = [PROJECT / "tests", PROJECT / "scripts" / "diagnostics"]
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*.py"):
            try:
                text = p.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            hits = sorted(
                [s for s in symbols if s and s in text]
                + [m for m in modules if m and m in text]
            )
            if hits:
                out.append({
                    "path": str(p.relative_to(PROJECT)),
                    "sha256": sha256_file(p),
                    "hits": hits[:40],
                })
    return out

def config_terminal_subset(flat: dict[str, Any]) -> dict[str, Any]:
    out = {}
    for path, value in flat.items():
        low = path.lower()
        if any(tok in low for tok in TERMINAL_CONFIG_TOKENS):
            out[path] = value
    return out

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
for path, expected, label in (
    (R15_SCRIPT, r15_script_sha, "R15_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
    (PRODUCTION, production_sha, "PRODUCTION_RUNNER"),
):
    require_sha(path, expected, label)

for i, (path, expected) in enumerate(CONFIGS):
    require_sha(path, expected, f"CONFIG_{i}")

r15 = load_json(R15_REPORT)
r7 = load_json(R7_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)

if r15.get("status") != "PASS":
    raise BoundaryError("R15_NOT_PASS")
if r15.get("config_provenance_resolved") is not False:
    raise BoundaryError("R15_CONFIG_UNEXPECTEDLY_RESOLVED")
if r15.get("resume_terminal_only_proven") is not False:
    raise BoundaryError("R15_RESUME_UNEXPECTEDLY_SAFE")
if r7.get("status") != "PASS":
    raise BoundaryError("R7_NOT_PASS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R7_ADJACENT_DATAFLOW_NOT_PROVEN")

# ------------------------------------------------------------------
# 2. Existing dedicated terminal-only executables.
# ------------------------------------------------------------------
inventory = preexec.get("terminal_entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("PREEXEC_TERMINAL_INVENTORY_MISSING")

entrypoints = []
for item in inventory:
    if not isinstance(item, dict):
        continue
    rel = item.get("path")
    sha = item.get("sha256")
    if not isinstance(rel, str) or not isinstance(sha, str):
        continue
    p = PROJECT / rel
    if not p.is_file():
        raise BoundaryError(f"TERMINAL_ENTRYPOINT_MISSING:{rel}")
    require_sha(p, sha, f"TERMINAL_ENTRYPOINT:{rel}")
    parsed = parse_python(p)
    low = parsed["text"].lower()
    roles = role_hits(parsed["text"])
    unsafe_hits = [
        tok for tok in FORBIDDEN_RUNTIME_TOKENS
        if tok in low
    ]
    executable = (
        ("__main__" in parsed["text"] and "__name__" in parsed["text"])
        or any(fn["symbol"] in ("main", "run", "cli") for fn in parsed["functions"])
    )
    entrypoints.append({
        "path": rel,
        "sha256": sha,
        "roles": roles,
        "role_count": len(set(roles)),
        "executable": executable,
        "unsafe_hits": unsafe_hits,
        "options": parsed["options"],
    })

dedicated_existing = [
    rec for rec in entrypoints
    if rec["executable"]
    and set(rec["roles"]) == set(STAGES)
    and not rec["unsafe_hits"]
    and rec["path"] != str(PRODUCTION.relative_to(PROJECT))
]

existing_dedicated_found = len(dedicated_existing) == 1

# ------------------------------------------------------------------
# 3. Use R7 exact evidence to identify the stagewise primitive chain.
# ------------------------------------------------------------------
primitive_records = []
modules = set()
symbols = set()

for field in (
    "local_flow_evidence",
    "schema_handoff_evidence",
    "ordered_call_evidence",
):
    block = r7.get(field)
    if not isinstance(block, dict):
        continue
    for pair, evidences in block.items():
        if not isinstance(evidences, list):
            continue
        for ev in evidences:
            if not isinstance(ev, dict):
                continue
            paths = []
            for key in ("path", "upstream_path", "downstream_path"):
                v = ev.get(key)
                if isinstance(v, str):
                    paths.append(v)
            syms = []
            for key in ("symbol", "upstream_symbol", "downstream_symbol"):
                v = ev.get(key)
                if isinstance(v, str):
                    syms.append(v)
            for rel in paths:
                p = PROJECT / rel
                if p.is_file():
                    primitive_records.append({
                        "pair": pair,
                        "evidence_field": field,
                        "path": rel,
                        "sha256": sha256_file(p),
                        "symbols": syms,
                        "evidence_type": ev.get("evidence_type"),
                    })
                    if rel.startswith("src/foldbindrl/"):
                        module = rel[:-3].replace("src/", "").replace("/", ".")
                        modules.add(module)
            symbols.update(syms)

# Deduplicate primitive records.
seen = set()
dedup_primitives = []
for rec in primitive_records:
    key = (
        rec["pair"], rec["path"], tuple(rec["symbols"]),
        rec["evidence_type"]
    )
    if key in seen:
        continue
    seen.add(key)
    dedup_primitives.append(rec)
primitive_records = dedup_primitives

pairs = [f"{a}->{b}" for a, b in zip(STAGES[:-1], STAGES[1:])]
pairs_with_primitive_evidence = sorted({
    rec["pair"] for rec in primitive_records
})
primitive_chain_complete = all(
    pair in pairs_with_primitive_evidence for pair in pairs
)

# ------------------------------------------------------------------
# 4. Audit imported modules used by production runner for terminal roles.
#    We only classify them; no source edits here.
# ------------------------------------------------------------------
production = parse_python(PRODUCTION)
imported_terminal_modules = []
for imp in production["imports"]:
    module = imp.get("module") or ""
    path = resolve_project_module(module)
    if path is None or not path.is_file():
        continue
    parsed = parse_python(path)
    roles = role_hits(parsed["text"])
    if not roles:
        continue
    imported_terminal_modules.append({
        "module": module,
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "roles": roles,
        "unsafe_function_count": sum(
            1 for fn in parsed["functions"]
            if fn["forbidden_runtime_hits"]
        ),
        "functions": [
            {
                "symbol": fn["symbol"],
                "roles": fn["roles"],
                "forbidden_runtime_hits": fn["forbidden_runtime_hits"],
            }
            for fn in parsed["functions"]
            if fn["roles"]
        ][:80],
    })
    modules.add(module)
    symbols.update(
        fn["symbol"] for fn in parsed["functions"] if fn["roles"]
    )

# ------------------------------------------------------------------
# 5. Derive terminal-only config subset from actual terminal source key usage.
# ------------------------------------------------------------------
# Identify string config keys used in terminal-relevant functions across
# production + exact R7 primitive modules.
source_paths = {PRODUCTION}
for rec in primitive_records:
    p = PROJECT / rec["path"]
    if p.is_file() and p.suffix == ".py":
        source_paths.add(p)
for rec in imported_terminal_modules:
    p = PROJECT / rec["path"]
    if p.is_file():
        source_paths.add(p)

terminal_config_keys = set()
config_key_evidence = []

for p in sorted(source_paths):
    parsed = parse_python(p)
    tree = ast.parse(parsed["text"])
    for fn in [n for n in ast.walk(tree) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]:
        body = source_segment(parsed["text"], fn)
        roles = role_hits(body)
        if not roles:
            continue

        for node in ast.walk(fn):
            # dict.get("key")
            if isinstance(node, ast.Call):
                name = callable_name(node.func) or ""
                if name.endswith(".get") and node.args:
                    arg0 = node.args[0]
                    if isinstance(arg0, ast.Constant) and isinstance(arg0.value, str):
                        key = arg0.value
                        terminal_config_keys.add(key)
                        config_key_evidence.append({
                            "path": str(p.relative_to(PROJECT)),
                            "symbol": fn.name,
                            "line": int(node.lineno),
                            "key": key,
                            "roles": roles,
                            "kind": "dict_get",
                        })
            # obj["key"]
            if isinstance(node, ast.Subscript):
                sl = node.slice
                if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
                    key = sl.value
                    terminal_config_keys.add(key)
                    config_key_evidence.append({
                        "path": str(p.relative_to(PROJECT)),
                        "symbol": fn.name,
                        "line": int(node.lineno),
                        "key": key,
                        "roles": roles,
                        "kind": "subscript",
                    })

# Compare five configs on terminal-related paths and exact source-used leaf keys.
config_records = []
all_terminal_paths = set()

for path, sha in CONFIGS:
    doc = load_json(path)
    flat = flatten(doc)
    subset = config_terminal_subset(flat)

    # Include exact leaf-key matches from source usage even when path names
    # don't contain obvious terminal tokens.
    for full_path, value in flat.items():
        leaf = full_path.split(".")[-1]
        if leaf in terminal_config_keys:
            subset[full_path] = value

    all_terminal_paths.update(subset.keys())
    config_records.append({
        "path": str(path),
        "name": path.name,
        "sha256": sha,
        "flat": flat,
        "subset": subset,
    })

terminal_discriminating = []
terminal_invariant = []

for path in sorted(all_terminal_paths):
    values = {
        rec["name"]: rec["subset"].get(path, "__MISSING__")
        for rec in config_records
    }
    reps = {json.dumps(v, sort_keys=True) for v in values.values()}
    record = {
        "path": path,
        "values": values,
    }
    if len(reps) == 1:
        terminal_invariant.append(record)
    else:
        terminal_discriminating.append(record)

terminal_config_subset_invariant = len(terminal_discriminating) == 0

# Stronger classification: discriminating fields may exist but be irrelevant
# if none of their leaf keys appear in exact terminal-source accesses.
source_used_discriminating = []
for rec in terminal_discriminating:
    leaf = rec["path"].split(".")[-1]
    if leaf in terminal_config_keys:
        source_used_discriminating.append(rec)

terminal_source_config_subset_invariant = (
    len(source_used_discriminating) == 0
)

# ------------------------------------------------------------------
# 6. Candidate tests / minimal modification boundary.
# ------------------------------------------------------------------
tests = relevant_test_files(symbols, modules)

# Audit whether project already contains an obvious terminal-only runner outside
# the frozen inventory.
discovered_terminal_runners = []
for root in (PROJECT / "scripts" / "run", PROJECT / "scripts" / "diagnostics"):
    if not root.exists():
        continue
    for p in root.glob("*.py"):
        if p.resolve() == PRODUCTION:
            continue
        try:
            parsed = parse_python(p)
        except Exception:
            continue
        roles = role_hits(parsed["text"])
        if len(set(roles)) < 4:
            continue
        low = parsed["text"].lower()
        unsafe = [
            tok for tok in FORBIDDEN_RUNTIME_TOKENS if tok in low
        ]
        discovered_terminal_runners.append({
            "path": str(p.relative_to(PROJECT)),
            "sha256": sha256_file(p),
            "roles": roles,
            "role_count": len(set(roles)),
            "unsafe_hits": unsafe,
        })

safe_discovered = [
    r for r in discovered_terminal_runners
    if set(r["roles"]) == set(STAGES)
    and not r["unsafe_hits"]
]

# ------------------------------------------------------------------
# 7. Decision.
# ------------------------------------------------------------------
core_source_modification_required = False
minimal_new_entrypoint_required = False

if existing_dedicated_found:
    classification = (
        "EXISTING_DEDICATED_TERMINAL_ONLY_EXECUTION_ENTRYPOINT_FOUND_"
        "READY_FOR_EXPLICIT_CONFIG_AND_RUNTIME_BINDING_AUDIT"
    )
    chosen_existing = dedicated_existing[0]
    config_binding_strategy = "BIND_EXISTING_ENTRYPOINT_TO_EXPLICIT_TERMINAL_CONFIG_CONTRACT"
    next_stage = (
        "120F30E_R9F_C3_R8C13_R17_AUDIT_EXISTING_TERMINAL_ONLY_ENTRYPOINT_"
        "EXACT_RUNTIME_CONTRACT"
    )

elif len(safe_discovered) == 1:
    classification = (
        "SAFE_TERMINAL_ONLY_EXECUTION_ENTRYPOINT_DISCOVERED_OUTSIDE_FROZEN_"
        "INVENTORY_READY_FOR_INDEPENDENT_RUNTIME_CONTRACT_AUDIT"
    )
    chosen_existing = safe_discovered[0]
    config_binding_strategy = "BIND_DISCOVERED_ENTRYPOINT_TO_EXPLICIT_TERMINAL_CONFIG_CONTRACT"
    next_stage = (
        "120F30E_R9F_C3_R8C13_R17_AUDIT_DISCOVERED_TERMINAL_ONLY_ENTRYPOINT_"
        "EXACT_RUNTIME_CONTRACT"
    )

elif primitive_chain_complete and terminal_source_config_subset_invariant:
    classification = (
        "NO_SAFE_DEDICATED_TERMINAL_ONLY_ENTRYPOINT_EXISTS_BUT_EXACT_"
        "TERMINAL_PRIMITIVE_CHAIN_COMPLETE_AND_SOURCE_USED_CONFIG_SUBSET_"
        "INVARIANT_READY_FOR_MINIMAL_THIN_ENTRYPOINT_ENGINEERING"
    )
    chosen_existing = None
    minimal_new_entrypoint_required = True
    config_binding_strategy = (
        "DERIVE_MINIMAL_TERMINAL_CONFIG_FROM_SOURCE_USED_INVARIANT_SUBSET_"
        "AND_BIND_STATIC_RUNTIME_ARTIFACTS_EXPLICITLY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R17_BACKUP_AND_IMPLEMENT_MINIMAL_DEDICATED_"
        "TERMINAL_ONLY_ENTRYPOINT"
    )

elif primitive_chain_complete:
    classification = (
        "TERMINAL_PRIMITIVE_CHAIN_COMPLETE_BUT_SOURCE_USED_TERMINAL_CONFIG_"
        "FIELDS_DIFFER_ACROSS_CONFIGS_REQUIRES_EXPLICIT_TERMINAL_CONFIG_"
        "AUTHORITY_BEFORE_ENTRYPOINT_IMPLEMENTATION"
    )
    chosen_existing = None
    config_binding_strategy = "EXPLICIT_CONFIG_AUTHORITY_REQUIRED"
    next_stage = (
        "120F30E_R9F_C3_R8C13_R17_AUDIT_DISCRIMINATING_TERMINAL_CONFIG_"
        "FIELDS_AND_SELECT_AUTHORITY"
    )

else:
    classification = (
        "DEDICATED_TERMINAL_ONLY_ENTRYPOINT_ABSENT_AND_TERMINAL_PRIMITIVE_"
        "CHAIN_NOT_FULLY_RESOLVED_REQUIRES_FOCUSED_PRIMITIVE_CALLCHAIN_AUDIT"
    )
    chosen_existing = None
    config_binding_strategy = "UNRESOLVED"
    next_stage = (
        "120F30E_R9F_C3_R8C13_R17_AUDIT_MISSING_TERMINAL_PRIMITIVE_CALLCHAIN"
    )

# ------------------------------------------------------------------
# 8. Report.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## FROZEN TERMINAL ENTRYPOINTS ########\n"
    + json.dumps(entrypoints, indent=2, sort_keys=True)
    + "\n\n######## SAFE DISCOVERED TERMINAL RUNNERS ########\n"
    + json.dumps(safe_discovered, indent=2, sort_keys=True)
    + "\n\n######## R7 PRIMITIVE EVIDENCE ########\n"
    + json.dumps(primitive_records, indent=2, sort_keys=True)
    + "\n\n######## IMPORTED TERMINAL MODULES ########\n"
    + json.dumps(imported_terminal_modules, indent=2, sort_keys=True)
    + "\n\n######## TERMINAL CONFIG KEY EVIDENCE ########\n"
    + json.dumps(config_key_evidence, indent=2, sort_keys=True)
    + "\n\n######## TERMINAL CONFIG DISCRIMINATING PATHS ########\n"
    + json.dumps(terminal_discriminating, indent=2, sort_keys=True)
    + "\n\n######## SOURCE-USED DISCRIMINATING PATHS ########\n"
    + json.dumps(source_used_discriminating, indent=2, sort_keys=True)
    + "\n\n######## RELEVANT TESTS ########\n"
    + json.dumps(tests, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R16",
    "status": "PASS",
    "classification": classification,
    "existing_dedicated_terminal_only_entrypoint_found": existing_dedicated_found,
    "existing_dedicated_candidates": dedicated_existing,
    "safe_discovered_terminal_runner_count": len(safe_discovered),
    "safe_discovered_terminal_runners": safe_discovered,
    "terminal_primitive_chain_complete": primitive_chain_complete,
    "adjacent_pairs": pairs,
    "pairs_with_primitive_evidence": pairs_with_primitive_evidence,
    "terminal_primitive_records": primitive_records,
    "terminal_config_source_key_count": len(terminal_config_keys),
    "terminal_config_source_keys": sorted(terminal_config_keys),
    "terminal_config_discriminating_path_count": len(terminal_discriminating),
    "source_used_terminal_config_discriminating_count": len(source_used_discriminating),
    "source_used_terminal_config_discriminating_paths": source_used_discriminating,
    "terminal_config_subset_invariant": terminal_config_subset_invariant,
    "terminal_source_config_subset_invariant": terminal_source_config_subset_invariant,
    "config_binding_strategy": config_binding_strategy,
    "minimal_new_entrypoint_required": minimal_new_entrypoint_required,
    "proposed_new_entrypoint": PROPOSED_ENTRYPOINT if minimal_new_entrypoint_required else None,
    "proposed_test": PROPOSED_TEST if minimal_new_entrypoint_required else None,
    "core_source_modification_required": core_source_modification_required,
    "relevant_test_count": len(tests),
    "relevant_tests": tests,
    "chosen_existing_entrypoint": chosen_existing,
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
        f"EXISTING_DEDICATED_TERMINAL_ONLY_ENTRYPOINT_FOUND={'true' if existing_dedicated_found else 'false'}",
        f"SAFE_DISCOVERED_TERMINAL_RUNNER_COUNT={len(safe_discovered)}",
        f"TERMINAL_PRIMITIVE_CHAIN_COMPLETE={'true' if primitive_chain_complete else 'false'}",
        "PAIRS_WITH_PRIMITIVE_EVIDENCE="
        + json.dumps(pairs_with_primitive_evidence, separators=(",", ":")),
        f"TERMINAL_CONFIG_SOURCE_KEY_COUNT={len(terminal_config_keys)}",
        f"TERMINAL_CONFIG_DISCRIMINATING_PATH_COUNT={len(terminal_discriminating)}",
        f"SOURCE_USED_TERMINAL_CONFIG_DISCRIMINATING_COUNT={len(source_used_discriminating)}",
        f"TERMINAL_CONFIG_SUBSET_INVARIANT={'true' if terminal_config_subset_invariant else 'false'}",
        f"TERMINAL_SOURCE_CONFIG_SUBSET_INVARIANT={'true' if terminal_source_config_subset_invariant else 'false'}",
        f"CONFIG_BINDING_STRATEGY={config_binding_strategy}",
        f"MINIMAL_NEW_ENTRYPOINT_REQUIRED={'true' if minimal_new_entrypoint_required else 'false'}",
        f"PROPOSED_NEW_ENTRYPOINT={PROPOSED_ENTRYPOINT if minimal_new_entrypoint_required else ''}",
        f"PROPOSED_TEST={PROPOSED_TEST if minimal_new_entrypoint_required else ''}",
        f"CORE_SOURCE_MODIFICATION_REQUIRED={'true' if core_source_modification_required else 'false'}",
        f"RELEVANT_TEST_COUNT={len(tests)}",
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
  echo "===== R8C13_R16 FAILURE ====="
  tail -260 "$LOG"
  fail "$rc" "DEDICATED_TERMINAL_ONLY_ENTRYPOINT_BOUNDARY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|EXISTING_DEDICATED_TERMINAL_ONLY_ENTRYPOINT_FOUND|SAFE_DISCOVERED_TERMINAL_RUNNER_COUNT|TERMINAL_PRIMITIVE_CHAIN_COMPLETE|PAIRS_WITH_PRIMITIVE_EVIDENCE|TERMINAL_CONFIG_SOURCE_KEY_COUNT|TERMINAL_CONFIG_DISCRIMINATING_PATH_COUNT|SOURCE_USED_TERMINAL_CONFIG_DISCRIMINATING_COUNT|TERMINAL_CONFIG_SUBSET_INVARIANT|TERMINAL_SOURCE_CONFIG_SUBSET_INVARIANT|CONFIG_BINDING_STRATEGY|MINIMAL_NEW_ENTRYPOINT_REQUIRED|PROPOSED_NEW_ENTRYPOINT|PROPOSED_TEST|CORE_SOURCE_MODIFICATION_REQUIRED|RELEVANT_TEST_COUNT|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
