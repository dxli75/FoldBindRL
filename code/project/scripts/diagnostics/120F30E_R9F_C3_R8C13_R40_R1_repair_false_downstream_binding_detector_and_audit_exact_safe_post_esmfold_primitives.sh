#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R40_R1"
TMP_ROOT="/tmp/a_x"

R40_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R40_runtime_binding_audit.json"
R40_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R40_audit_exact_downstream_runner_and_resident_client_factory_binding_before_real_terminal_smoke.sh"
R40_SCRIPT_SHA="b3fc0db5f16351052a37d843b224448f07cd7a743109cdc7749b6addb8d2b3db"

R39_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R39_entrypoint_install.json"

ENTRYPOINT_AUTHORITY_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRYPOINT_AUTHORITY="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRYPOINT_AUTHORITY_SHA}.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="80df6ebac758504642c90b6e8e3437b0672c09030b6be6a5b4891e9329cd146d"
ENTRYPOINT_TEST="$PROJECT/tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST_SHA="3520bcfbda62635ba78741706c9e2d5cddd4690e0ce05edc720692786e3360d1"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
PRODUCTION_RUNNER_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

PRIMARY_DOWNSTREAM_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY_DOWNSTREAM="$PROJECT/$PRIMARY_DOWNSTREAM_REL"

DOWNSTREAM_SOURCES=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

REPORT="${TMP_ROOT}/${STAGE}_runtime_binding_repair.json"
DETAILS="${TMP_ROOT}/${STAGE}_runtime_binding_repair.txt"
LOG="${TMP_ROOT}/${STAGE}_runtime_binding_repair.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_runtime_binding_repair_excerpts.txt"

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
  "$R40_REPORT" "$R40_SCRIPT" "$R39_REPORT" \
  "$ENTRYPOINT_AUTHORITY" "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" \
  "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$BRIDGE" "$ADAPTER" "$CLIENT" "$WORKER" \
  "$REAL_WORKPLAN" "$PREEXEC" "$MINCFG" "$PRODUCTION_RUNNER" \
  "$PRIMARY_DOWNSTREAM"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${DOWNSTREAM_SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "DOWNSTREAM_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R40_SCRIPT" | grep -q "^${R40_SCRIPT_SHA}  " \
  || fail 120 "R40_SCRIPT_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_AUTHORITY" | grep -q "^${ENTRYPOINT_AUTHORITY_SHA}  " \
  || fail 120 "ENTRYPOINT_AUTHORITY_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " \
  || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_TEST" | grep -q "^${ENTRYPOINT_TEST_SHA}  " \
  || fail 120 "ENTRYPOINT_TEST_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$PRODUCTION_RUNNER" | grep -q "^${PRODUCTION_RUNNER_SHA}  " \
  || fail 120 "PRODUCTION_RUNNER_SHA_DIFFERS"

DOWNSTREAM_JSON="$(
  printf '%s\n' "${DOWNSTREAM_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R40_REPORT" "$R39_REPORT" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" "$ENTRYPOINT_TEST" "$ENTRYPOINT_TEST_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$PRIMARY_DOWNSTREAM" "$PRIMARY_DOWNSTREAM_REL" \
  "$DOWNSTREAM_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r40_s, r39_s,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    entrypoint_s, entrypoint_sha, entrypoint_test_s, entrypoint_test_sha,
    bridge_s, bridge_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    production_runner_s, production_runner_sha,
    primary_downstream_s, primary_downstream_rel,
    downstream_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R40 = Path(r40_s).resolve()
R39 = Path(r39_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
BRIDGE = Path(bridge_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
PRIMARY_DOWNSTREAM = Path(primary_downstream_s).resolve()
PRIMARY_DOWNSTREAM_REL = primary_downstream_rel
DOWNSTREAM_RELS = json.loads(downstream_json)
DOWNSTREAM_PATHS = [PROJECT / rel for rel in DOWNSTREAM_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

RUNTIME_BINDING_CONTRACT = "controlled-terminal-only-runtime-binding-contract-v1"

ROLE_TOKENS = {
    "pdb_input": (
        "pdb_path",
        "pdb_file",
        "structure_path",
        "monomer_pdb",
        "esmfold_pdb",
        "pdb_root",
        "structure_root",
    ),
    "monomer": (
        "dssp",
        "mkdssp",
        "monomer_gate",
        "secondary_structure",
        "monomer",
    ),
    "boltz": (
        "boltz",
        "complex",
        "interface",
    ),
    "physics": (
        "physics",
        "target_patch",
        "interface_chemistry",
        "anchor",
        "pyrosetta",
    ),
    "terminal_value": (
        "terminal_value",
        "terminal_reward",
        "terminal_evaluation",
        "frozen_terminal",
    ),
    "esmfold": (
        "esmfold",
        "esm-fold",
        "esm_fold",
    ),
}

FORBIDDEN_RUNTIME_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
    "promote(",
)

class AuditError(RuntimeError):
    pass


def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON root not object: {path}")
    return value


def canonical_bytes(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")


def literal_str(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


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


def semantic_roles(text: str) -> set[str]:
    low = text.lower()
    return {
        role
        for role, tokens in ROLE_TOKENS.items()
        if any(token in low for token in tokens)
    }


def module_name(path: Path) -> str:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[0] == "src":
        parts = parts[1:]
    if parts[-1].endswith(".py"):
        parts[-1] = parts[-1][:-3]
    if parts[-1] == "__init__":
        parts = parts[:-1]
    return ".".join(parts)


def function_map(path: Path) -> tuple[str, ast.Module, dict[str, ast.AST], str]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    funcs = {
        node.name: node
        for node in tree.body
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    return text, tree, funcs, module_name(path)


def exact_entrypoint_downstream_binding(
    entrypoint: Path,
    downstream_paths: list[Path],
) -> dict[str, Any]:
    text, tree, _, entry_module = function_map(entrypoint)
    downstream_modules = {
        module_name(path): path
        for path in downstream_paths
    }
    downstream_symbols = {}
    for path in downstream_paths:
        _, _, funcs, mod = function_map(path)
        downstream_symbols[mod] = set(funcs)

    imported_module_aliases: dict[str, str] = {}
    imported_symbol_aliases: dict[str, tuple[str, str]] = {}

    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                if alias.name in downstream_modules:
                    imported_module_aliases[
                        alias.asname or alias.name.split(".")[-1]
                    ] = alias.name
        elif isinstance(node, ast.ImportFrom):
            mod = node.module
            if mod in downstream_modules:
                for alias in node.names:
                    if alias.name in downstream_symbols.get(mod, set()):
                        imported_symbol_aliases[
                            alias.asname or alias.name
                        ] = (mod, alias.name)

    exact_calls = []
    for call in [
        node
        for node in ast.walk(tree)
        if isinstance(node, ast.Call)
    ]:
        if isinstance(call.func, ast.Name):
            local = call.func.id
            target = imported_symbol_aliases.get(local)
            if target:
                exact_calls.append({
                    "line": int(call.lineno),
                    "kind": "IMPORTED_SYMBOL_CALL",
                    "module": target[0],
                    "symbol": target[1],
                    "text": source_segment(text, call)[:2200],
                })
        elif isinstance(call.func, ast.Attribute):
            if isinstance(call.func.value, ast.Name):
                alias = call.func.value.id
                mod = imported_module_aliases.get(alias)
                if mod and call.func.attr in downstream_symbols.get(mod, set()):
                    exact_calls.append({
                        "line": int(call.lineno),
                        "kind": "IMPORTED_MODULE_CALL",
                        "module": mod,
                        "symbol": call.func.attr,
                        "text": source_segment(text, call)[:2200],
                    })

    generic_injected_parameter_present = False
    generic_parameter_calls = []
    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        arg_names = {
            arg.arg
            for arg in (
                list(fn.args.posonlyargs)
                + list(fn.args.args)
                + list(fn.args.kwonlyargs)
            )
        }
        if "downstream_runner" not in arg_names:
            continue
        generic_injected_parameter_present = True
        for call in ast.walk(fn):
            if (
                isinstance(call, ast.Call)
                and isinstance(call.func, ast.Name)
                and call.func.id == "downstream_runner"
            ):
                generic_parameter_calls.append({
                    "function": fn.name,
                    "line": int(call.lineno),
                    "text": source_segment(text, call)[:2200],
                })

    entrypoint_own_main_present = any(
        isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
        and node.name == "main"
        for node in tree.body
    )

    return {
        "entrypoint_module": entry_module,
        "imported_downstream_module_aliases": imported_module_aliases,
        "imported_downstream_symbol_aliases": {
            key: list(value)
            for key, value in imported_symbol_aliases.items()
        },
        "exact_downstream_calls": exact_calls,
        "exact_downstream_binding_present": bool(exact_calls),
        "generic_injected_downstream_parameter_present":
            generic_injected_parameter_present,
        "generic_injected_downstream_parameter_calls":
            generic_parameter_calls,
        "entrypoint_own_main_present":
            entrypoint_own_main_present,
    }


def local_function_profiles(path: Path) -> dict[str, dict[str, Any]]:
    text, tree, funcs, mod = function_map(path)
    profiles = {}
    for name, fn in funcs.items():
        body = source_segment(text, fn)
        calls = []
        local_callees = []
        for call in [
            node
            for node in ast.walk(fn)
            if isinstance(node, ast.Call)
        ]:
            called = call_name(call.func)
            tail = called.split(".")[-1]
            calls.append({
                "line": int(call.lineno),
                "name": called,
                "roles": sorted(
                    semantic_roles(source_segment(text, call))
                ),
                "text": source_segment(text, call)[:2200],
            })
            if tail in funcs:
                local_callees.append(tail)

        forbidden_hits = sorted({
            token
            for token in FORBIDDEN_RUNTIME_TOKENS
            if token in body
        })

        direct_esmfold_rerun_count = sum(
            1
            for rec in calls
            if "esmfold" in set(rec["roles"])
            and (
                rec["name"].startswith("subprocess.")
                or rec["name"].split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
            )
        )

        arg_names = [
            arg.arg
            for arg in (
                list(fn.args.posonlyargs)
                + list(fn.args.args)
                + list(fn.args.kwonlyargs)
            )
        ]

        profiles[name] = {
            "path": str(path.relative_to(PROJECT)),
            "module": mod,
            "symbol": name,
            "line": int(fn.lineno),
            "arguments": arg_names,
            "argument_roles": sorted(
                semantic_roles(" ".join(arg_names))
            ),
            "body_roles": sorted(semantic_roles(body)),
            "local_callees": sorted(set(local_callees)),
            "calls": calls,
            "forbidden_hits": forbidden_hits,
            "direct_esmfold_rerun_count":
                direct_esmfold_rerun_count,
            "safe": bool(
                not forbidden_hits
                and direct_esmfold_rerun_count == 0
            ),
            "body_excerpt": body[:9000],
        }
    return profiles


def reachable_local_functions(
    profiles: dict[str, dict[str, Any]],
    root_symbol: str,
) -> list[str]:
    if root_symbol not in profiles:
        return []
    seen = set()
    queue = deque([root_symbol])
    while queue:
        symbol = queue.popleft()
        if symbol in seen:
            continue
        seen.add(symbol)
        for child in profiles[symbol]["local_callees"]:
            if child not in seen:
                queue.append(child)
    return sorted(seen)


def exact_test_evidence(path: Path, symbols: list[str]) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []
    mod = module_name(path)
    stem = path.stem
    rows = []
    for test in root.rglob("*.py"):
        text = test.read_text(encoding="utf-8", errors="ignore")
        module_hit = (
            mod in text
            or stem in text
        )
        symbol_hits = sorted(
            symbol
            for symbol in symbols
            if symbol in text
        )
        if not module_hit and not symbol_hits:
            continue
        rows.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "module_hit": module_hit,
            "symbol_hits": symbol_hits,
            "assertion_count": sum(
                1
                for line in text.splitlines()
                if line.strip().startswith("assert ")
                or "pytest.raises" in line
            ),
        })
    return rows


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r40 = load_json(R40)
r39 = load_json(R39)
entry_auth = load_json(ENTRY_AUTH)
corrected = load_json(CORRECTED)
esmfold_auth = load_json(ESMFOLD_AUTH)
preexec = load_json(PREEXEC)
mincfg = load_json(MINCFG)
workplan = load_json(WORKPLAN)

if r40.get("status") != "PASS":
    raise AuditError("R40_NOT_PASS")
if r40.get("resident_client_factory_binding_ready") is not True:
    raise AuditError("R40_RESIDENT_FACTORY_NOT_READY")
if r40.get("thin_downstream_adapter_required") is not True:
    raise AuditError("R40_THIN_ADAPTER_NOT_REQUIRED")
if r40.get("primitive_chain_ready") is not True:
    raise AuditError("R40_PRIMITIVE_CHAIN_NOT_READY")
if r40.get("blockers") != [
    "R39_ENTRYPOINT_ALREADY_BINDS_REAL_DOWNSTREAM_RUNNER"
]:
    raise AuditError(
        "R40_BLOCKERS_DIFFER:"
        + json.dumps(r40.get("blockers"), sort_keys=True)
    )

if r39.get("status") != "PASS":
    raise AuditError("R39_NOT_PASS")
if r39.get("entrypoint_contract_probe_only") is not True:
    raise AuditError("R39_ENTRYPOINT_NOT_PROBE_ONLY")
if r39.get("production_downstream_runner_bound") is not False:
    raise AuditError("R39_REPORT_ALREADY_BOUND_DOWNSTREAM")
if r39.get("resident_client_factory_bound") is not False:
    raise AuditError("R39_REPORT_ALREADY_BOUND_CLIENT")

for path, expected, label in (
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTHORITY"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (ENTRYPOINT_TEST, entrypoint_test_sha, "ENTRYPOINT_TEST"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if entry_auth.get("contract") != "controlled-terminal-only-entrypoint-contract-v1":
    raise AuditError("ENTRY_AUTHORITY_CONTRACT_DIFFERS")
if entry_auth.get("production_execution_allowed_yet") is not False:
    raise AuditError("ENTRY_AUTHORITY_ALREADY_EXECUTING")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_BINDING_ALREADY_EXECUTING")
if esmfold_auth.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_ALLOWED")

records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise AuditError("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")

# ------------------------------------------------------------------
# 1. Repair the R40 false-positive downstream-binding detector.
# ------------------------------------------------------------------
entrypoint_binding = exact_entrypoint_downstream_binding(
    ENTRYPOINT,
    DOWNSTREAM_PATHS,
)

r40_downstream_binding_false_positive = bool(
    r40.get("r39_entrypoint_real_downstream_binding") is True
    and entrypoint_binding[
        "exact_downstream_binding_present"
    ] is False
    and entrypoint_binding[
        "generic_injected_downstream_parameter_present"
    ] is True
    and entrypoint_binding[
        "entrypoint_own_main_present"
    ] is True
)

# ------------------------------------------------------------------
# 2. Audit the previously selected main() before treating it as a primitive.
# ------------------------------------------------------------------
primary_profiles = local_function_profiles(
    PRIMARY_DOWNSTREAM
)
main_reachable_symbols = reachable_local_functions(
    primary_profiles,
    "main",
)
main_reachable_profiles = [
    primary_profiles[symbol]
    for symbol in main_reachable_symbols
]

main_roles = sorted({
    role
    for rec in main_reachable_profiles
    for role in rec["body_roles"]
    if role in {
        "pdb_input",
        "monomer",
        "boltz",
        "physics",
        "terminal_value",
    }
})
main_safe = all(
    rec["safe"]
    for rec in main_reachable_profiles
)

# Do not bind script main() directly as a runtime primitive.  Instead find
# safe local helper callables reachable from main with real functional args.
helper_candidates = []
for symbol in main_reachable_symbols:
    if symbol == "main":
        continue
    rec = primary_profiles[symbol]
    roles = set(rec["body_roles"]) | set(rec["argument_roles"])
    covered = roles.intersection(
        {"pdb_input", "monomer", "boltz", "physics", "terminal_value"}
    )
    if not covered:
        continue
    helper_candidates.append({
        **rec,
        "covered_roles": sorted(covered),
    })

# Prefer helpers over main, but if this source is orchestration-only with no
# reusable helper covering terminal roles, the next stage must create a thin
# adapter that invokes existing script-level primitives through their exact
# public file/artifact contract rather than importing main().
helper_candidates.sort(
    key=lambda rec: (
        -int(rec["safe"]),
        -len(rec["covered_roles"]),
        -int("pdb_input" in rec["covered_roles"]),
        rec["line"],
        rec["symbol"],
    )
)

selected_helpers = []
uncovered = {
    "monomer",
    "boltz",
    "physics",
    "terminal_value",
}
for rec in helper_candidates:
    if not rec["safe"]:
        continue
    covered = uncovered.intersection(rec["covered_roles"])
    if not covered:
        continue
    selected_helpers.append(rec)
    uncovered -= covered
    if not uncovered:
        break

selected_helper_roles = sorted({
    role
    for rec in selected_helpers
    for role in rec["covered_roles"]
    if role in {"monomer", "boltz", "physics", "terminal_value"}
})

selected_helpers_cover_terminal_chain = bool(
    set(selected_helper_roles)
    == {"monomer", "boltz", "physics", "terminal_value"}
)

# Exact test evidence for the primary source and selected helper symbols.
primary_tests = exact_test_evidence(
    PRIMARY_DOWNSTREAM,
    ["main"] + [rec["symbol"] for rec in selected_helpers],
)

# ------------------------------------------------------------------
# 3. Decide the safe implementation form.
# ------------------------------------------------------------------
# R40 already proved there is no single existing downstream runner.  R40_R1
# must not turn the script main() into an imported runtime primitive merely
# because its source text mentions all roles.
single_existing_downstream_runner_ready = False

thin_downstream_adapter_required = True
thin_adapter_target = (
    "src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
)
thin_adapter_test_target = (
    "tests/unit/runtime/test_terminal_post_esmfold_downstream_adapter.py"
)

# Two safe implementation modes:
# A) helper-based adapter, if local helpers cover all four roles;
# B) file/artifact-contract adapter, if helpers do not, but the frozen
#    preexecution authority + R38 PDB injection proof establish the script-level
#    chain.  In either mode importing/calling main() directly is forbidden.
r38_report_path = Path(
    "/tmp/a_x/120F30E_R9F_C3_R8C13_R38_R1_pdb_injection_test_audit.json"
)
if not r38_report_path.is_file():
    raise AuditError("R38_R1_REPORT_MISSING")
r38 = load_json(r38_report_path)

file_artifact_contract_ready = bool(
    r38.get("precomputed_pdb_injection_ready") is True
    and r38.get("post_esmfold_direct_esmfold_rerun_count") == 0
    and r38.get("preexec_contract_ready") is True
    and r38.get("contract_ready") is True
)

adapter_binding_mode = None
adapter_binding_ready = False

if selected_helpers_cover_terminal_chain:
    adapter_binding_mode = "SAFE_HELPER_CALLABLES"
    adapter_binding_ready = True
elif file_artifact_contract_ready and main_safe:
    adapter_binding_mode = "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER"
    adapter_binding_ready = True

# ------------------------------------------------------------------
# 4. Preserve already-proven resident-client factory contract from R40.
# ------------------------------------------------------------------
resident_factory_ready = (
    r40.get("resident_client_factory_binding_ready") is True
    and r40.get("resident_client_methods_ready") is True
    and r40.get("run_scoped_adapter_methods_ready") is True
    and r40.get("resident_semantic_config_ready") is True
    and r40.get("resident_broad_kill_absent") is True
    and r40.get("resident_exact_owned_cleanup_present") is True
    and r40.get("resident_cuda_visible_devices_present") is True
)

resident_factory_contract = r40.get(
    "resident_client_factory_contract"
)
if not isinstance(resident_factory_contract, dict):
    raise AuditError("R40_RESIDENT_FACTORY_CONTRACT_MISSING")

# ------------------------------------------------------------------
# 5. Freeze corrected runtime-binding authority.
# ------------------------------------------------------------------
blockers = []

if not r40_downstream_binding_false_positive:
    blockers.append("R40_DOWNSTREAM_BINDING_FALSE_POSITIVE_NOT_PROVEN")
if entrypoint_binding["exact_downstream_binding_present"]:
    blockers.append("R39_ENTRYPOINT_HAS_EXACT_DOWNSTREAM_IMPORT_OR_CALL")
if not resident_factory_ready:
    blockers.append("RESIDENT_CLIENT_FACTORY_BINDING_NOT_READY")
if not adapter_binding_ready:
    blockers.append("THIN_DOWNSTREAM_ADAPTER_BINDING_MODE_NOT_RESOLVED")
if not main_safe:
    blockers.append("PRIMARY_DOWNSTREAM_MAIN_REACHABLE_CHAIN_NOT_SAFE")

runtime_binding_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if runtime_binding_ready:
    core = {
        "contract": RUNTIME_BINDING_CONTRACT,
        "entrypoint_contract_authority_sha256":
            entry_auth_sha,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_auth_sha,
        "r39_entrypoint_sha256":
            entrypoint_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "adapter_sha256":
            adapter_sha,
        "resident_client_sha256":
            client_sha,
        "resident_worker_sha256":
            worker_sha,
        "real_workplan_sha256":
            workplan_sha,
        "terminal_subchain_preexecution_authority_sha256":
            preexec_sha,
        "minimal_terminal_config_authority_sha256":
            mincfg_sha,
        "r40_false_positive_repair": {
            "r40_reported_real_downstream_binding":
                r40.get("r39_entrypoint_real_downstream_binding"),
            "exact_downstream_binding_present":
                entrypoint_binding["exact_downstream_binding_present"],
            "generic_injected_downstream_parameter_present":
                entrypoint_binding[
                    "generic_injected_downstream_parameter_present"
                ],
            "entrypoint_own_main_present":
                entrypoint_binding["entrypoint_own_main_present"],
            "false_positive_proven":
                True,
            "root_cause":
                "R40 used substring membership for candidate symbols; the safe candidate symbol 'main' matched R39's own main(), while downstream_runner exists only as an injected nonproduction test parameter.",
        },
        "resident_client_factory_binding":
            resident_factory_contract,
        "single_existing_downstream_runner_ready":
            False,
        "thin_downstream_adapter_required":
            True,
        "thin_downstream_adapter_target":
            thin_adapter_target,
        "thin_downstream_adapter_test_target":
            thin_adapter_test_target,
        "thin_downstream_adapter_binding_mode":
            adapter_binding_mode,
        "primary_downstream_source":
            PRIMARY_DOWNSTREAM_REL,
        "primary_downstream_source_sha256":
            sha(PRIMARY_DOWNSTREAM),
        "primary_downstream_main_import_forbidden":
            True,
        "primary_downstream_main_reachable_symbols":
            main_reachable_symbols,
        "primary_downstream_main_roles":
            main_roles,
        "selected_safe_helpers":
            selected_helpers,
        "selected_safe_helper_roles":
            selected_helper_roles,
        "file_artifact_contract_ready":
            file_artifact_contract_ready,
        "existing_test_evidence":
            primary_tests,
        "r39_entrypoint_remains_probe_only":
            True,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "r41_implementation_contract": {
            "must_backup_before_source_write": True,
            "must_not_import_primary_downstream_main": True,
            "must_add_thin_downstream_adapter_tests": True,
            "must_add_entrypoint_binding_tests": True,
            "must_keep_real_execution_disabled_after_source_binding":
                True,
            "must_not_run_gpu_or_models_during_install":
                True,
            "must_preserve_terminal_reward_thresholds":
                True,
            "must_preserve_promotion_thresholds":
                True,
            "must_preserve_checkpoint":
                True,
            "must_preserve_registry":
                True,
            "must_preserve_replay":
                True,
            "must_preserve_ledger":
                True,
        },
        "forbidden": [
            "run_production_learning_cycle_main",
            "import_or_call_cache_interleaved_zero_pass_terminal_evaluations_main",
            "mcts",
            "native_terminal_backup",
            "training",
            "promotion",
            "registry_write",
            "replay_write",
            "ledger_write",
            "broad_process_kill",
            "legacy_esmfold_rerun_after_resident_bridge",
        ],
        "next": (
            "120F30E_R9F_C3_R8C13_R41_BACKUP_AND_IMPLEMENT_EXACT_"
            "POST_ESMFOLD_DOWNSTREAM_ADAPTER_AND_BIND_RESIDENT_CLIENT_"
            "WITH_NONEXECUTING_TESTS"
        ),
    }

    authority_fingerprint = hashlib.sha256(
        canonical_bytes(core)
    ).hexdigest()
    document = {
        **core,
        "contract_fingerprint":
            authority_fingerprint,
    }
    raw = canonical_bytes(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_runtime_binding_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError(
                "RUNTIME_BINDING_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "RUNTIME_BINDING_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "RUNTIME_BINDING_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if runtime_binding_ready:
    classification = (
        "R40_FALSE_POSITIVE_REAL_DOWNSTREAM_BINDING_DETECTOR_REPAIRED_"
        "R39_HAS_ONLY_GENERIC_INJECTED_NONPRODUCTION_DOWNSTREAM_PARAMETER_"
        "AND_OWN_MAIN_NO_EXACT_DOWNSTREAM_IMPORT_OR_CALL_RESIDENT_FACTORY_"
        "READY_PRIMARY_SCRIPT_MAIN_NOT_REUSED_AS_RUNTIME_PRIMITIVE_THIN_"
        "POST_ESMFOLD_ADAPTER_BINDING_MODE_RESOLVED_RUNTIME_AUTHORITY_FROZEN"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R41_BACKUP_AND_IMPLEMENT_EXACT_"
        "POST_ESMFOLD_DOWNSTREAM_ADAPTER_AND_BIND_RESIDENT_CLIENT_"
        "WITH_NONEXECUTING_TESTS"
    )
else:
    classification = (
        "R40_FALSE_POSITIVE_DETECTOR_AUDIT_COMPLETED_BUT_EXACT_THIN_"
        "DOWNSTREAM_ADAPTER_BINDING_STILL_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R40_R2_AUDIT_REMAINING_EXACT_"
        "THIN_DOWNSTREAM_ADAPTER_BINDING_BLOCKER"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R40_R1",
    "status": "PASS",
    "classification": classification,
    "r40_original_blockers": r40.get("blockers"),
    "r40_downstream_binding_false_positive":
        r40_downstream_binding_false_positive,
    "entrypoint_exact_downstream_binding_present":
        entrypoint_binding["exact_downstream_binding_present"],
    "entrypoint_exact_downstream_calls":
        entrypoint_binding["exact_downstream_calls"],
    "entrypoint_generic_injected_downstream_parameter_present":
        entrypoint_binding[
            "generic_injected_downstream_parameter_present"
        ],
    "entrypoint_generic_injected_downstream_parameter_calls":
        entrypoint_binding[
            "generic_injected_downstream_parameter_calls"
        ],
    "entrypoint_own_main_present":
        entrypoint_binding["entrypoint_own_main_present"],
    "resident_client_factory_binding_ready":
        resident_factory_ready,
    "primary_downstream_source":
        PRIMARY_DOWNSTREAM_REL,
    "primary_downstream_source_sha256":
        sha(PRIMARY_DOWNSTREAM),
    "primary_downstream_main_reachable_symbols":
        main_reachable_symbols,
    "primary_downstream_main_roles":
        main_roles,
    "primary_downstream_main_safe":
        main_safe,
    "helper_candidate_count":
        len(helper_candidates),
    "selected_safe_helper_count":
        len(selected_helpers),
    "selected_safe_helpers":
        selected_helpers,
    "selected_safe_helper_roles":
        selected_helper_roles,
    "selected_helpers_cover_terminal_chain":
        selected_helpers_cover_terminal_chain,
    "file_artifact_contract_ready":
        file_artifact_contract_ready,
    "thin_downstream_adapter_required":
        thin_downstream_adapter_required,
    "thin_downstream_adapter_target":
        thin_adapter_target,
    "thin_downstream_adapter_test_target":
        thin_adapter_test_target,
    "thin_downstream_adapter_binding_mode":
        adapter_binding_mode,
    "thin_downstream_adapter_binding_ready":
        adapter_binding_ready,
    "single_existing_downstream_runner_ready":
        False,
    "primary_downstream_main_import_forbidden":
        True,
    "primary_downstream_test_evidence":
        primary_tests,
    "runtime_binding_audit_ready":
        runtime_binding_ready,
    "blockers":
        blockers,
    "runtime_binding_authority_contract": (
        RUNTIME_BINDING_CONTRACT
        if runtime_binding_ready
        else None
    ),
    "runtime_binding_fingerprint":
        authority_fingerprint,
    "runtime_binding_authority_sha256":
        authority_sha,
    "runtime_binding_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "runtime_binding_authority_created":
        authority_created,
    "real_terminal_execution_allowed":
        False,
    "first_real_smoke_allowed":
        False,
    "cache_modified":
        authority_created,
    "source_modified":
        False,
    "gpu_used":
        False,
    "esmfold_model_loaded":
        False,
    "esmfold_inference_executed":
        False,
    "terminal_evaluation_started":
        False,
    "mcts_used":
        False,
    "native_backup_started":
        False,
    "training_started":
        False,
    "promotion_started":
        False,
    "checkpoint_modified":
        False,
    "registry_modified":
        False,
    "replay_modified":
        False,
    "ledger_modified":
        False,
    "wave2_modified":
        False,
    "terminal_reward_thresholds_modified":
        False,
    "promotion_thresholds_modified":
        False,
    "next":
        next_stage,
}

REPORT.write_text(
    json.dumps(
        result,
        indent=2,
        sort_keys=True,
        default=str,
    ) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R40_ORIGINAL_BLOCKERS="
        + json.dumps(
            r40.get("blockers"),
            separators=(",", ":"),
        ),
        f"R40_DOWNSTREAM_BINDING_FALSE_POSITIVE={'true' if r40_downstream_binding_false_positive else 'false'}",
        f"ENTRYPOINT_EXACT_DOWNSTREAM_BINDING_PRESENT={'true' if entrypoint_binding['exact_downstream_binding_present'] else 'false'}",
        f"ENTRYPOINT_EXACT_DOWNSTREAM_CALL_COUNT={len(entrypoint_binding['exact_downstream_calls'])}",
        f"ENTRYPOINT_GENERIC_INJECTED_DOWNSTREAM_PARAMETER_PRESENT={'true' if entrypoint_binding['generic_injected_downstream_parameter_present'] else 'false'}",
        f"ENTRYPOINT_GENERIC_INJECTED_DOWNSTREAM_PARAMETER_CALL_COUNT={len(entrypoint_binding['generic_injected_downstream_parameter_calls'])}",
        f"ENTRYPOINT_OWN_MAIN_PRESENT={'true' if entrypoint_binding['entrypoint_own_main_present'] else 'false'}",
        f"RESIDENT_CLIENT_FACTORY_BINDING_READY={'true' if resident_factory_ready else 'false'}",
        f"PRIMARY_DOWNSTREAM_SOURCE={PRIMARY_DOWNSTREAM_REL}",
        f"PRIMARY_DOWNSTREAM_SOURCE_SHA256={sha(PRIMARY_DOWNSTREAM)}",
        f"PRIMARY_DOWNSTREAM_MAIN_REACHABLE_SYMBOL_COUNT={len(main_reachable_symbols)}",
        "PRIMARY_DOWNSTREAM_MAIN_ROLES="
        + json.dumps(main_roles, separators=(",", ":")),
        f"PRIMARY_DOWNSTREAM_MAIN_SAFE={'true' if main_safe else 'false'}",
        f"HELPER_CANDIDATE_COUNT={len(helper_candidates)}",
        f"SELECTED_SAFE_HELPER_COUNT={len(selected_helpers)}",
        "SELECTED_SAFE_HELPERS="
        + json.dumps(
            [
                f"{rec['path']}::{rec['symbol']}"
                for rec in selected_helpers
            ],
            separators=(",", ":"),
        ),
        "SELECTED_SAFE_HELPER_ROLES="
        + json.dumps(
            selected_helper_roles,
            separators=(",", ":"),
        ),
        f"SELECTED_HELPERS_COVER_TERMINAL_CHAIN={'true' if selected_helpers_cover_terminal_chain else 'false'}",
        f"FILE_ARTIFACT_CONTRACT_READY={'true' if file_artifact_contract_ready else 'false'}",
        "THIN_DOWNSTREAM_ADAPTER_REQUIRED=true",
        f"THIN_DOWNSTREAM_ADAPTER_TARGET={thin_adapter_target}",
        f"THIN_DOWNSTREAM_ADAPTER_TEST_TARGET={thin_adapter_test_target}",
        f"THIN_DOWNSTREAM_ADAPTER_BINDING_MODE={adapter_binding_mode or ''}",
        f"THIN_DOWNSTREAM_ADAPTER_BINDING_READY={'true' if adapter_binding_ready else 'false'}",
        "SINGLE_EXISTING_DOWNSTREAM_RUNNER_READY=false",
        "PRIMARY_DOWNSTREAM_MAIN_IMPORT_FORBIDDEN=true",
        f"PRIMARY_DOWNSTREAM_TEST_EVIDENCE_COUNT={len(primary_tests)}",
        f"RUNTIME_BINDING_AUDIT_READY={'true' if runtime_binding_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"RUNTIME_BINDING_AUTHORITY_CONTRACT={RUNTIME_BINDING_CONTRACT if runtime_binding_ready else ''}",
        f"RUNTIME_BINDING_FINGERPRINT={authority_fingerprint or ''}",
        f"RUNTIME_BINDING_AUTHORITY_SHA256={authority_sha or ''}",
        f"RUNTIME_BINDING_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"RUNTIME_BINDING_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        f"CACHE_MODIFIED={'true' if authority_created else 'false'}",
        "SOURCE_MODIFIED=false",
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
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## EXACT R39 ENTRYPOINT DOWNSTREAM BINDING AUDIT ########\n"
    + json.dumps(
        entrypoint_binding,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PRIMARY DOWNSTREAM MAIN REACHABLE FUNCTIONS ########\n"
    + json.dumps(
        {
            symbol: primary_profiles[symbol]
            for symbol in main_reachable_symbols
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SAFE HELPER CANDIDATES ########\n"
    + json.dumps(
        helper_candidates,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SELECTED SAFE HELPERS ########\n"
    + json.dumps(
        selected_helpers,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PRIMARY DOWNSTREAM TEST EVIDENCE ########\n"
    + json.dumps(
        primary_tests,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R40_R1 FAILURE ====="
  tail -700 "$LOG"
  fail "$rc" "R40_FALSE_POSITIVE_REPAIR_AND_EXACT_PRIMITIVE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R40_ORIGINAL_BLOCKERS|R40_DOWNSTREAM_BINDING_FALSE_POSITIVE|ENTRYPOINT_EXACT_DOWNSTREAM_BINDING_PRESENT|ENTRYPOINT_EXACT_DOWNSTREAM_CALL_COUNT|ENTRYPOINT_GENERIC_INJECTED_DOWNSTREAM_PARAMETER_PRESENT|ENTRYPOINT_GENERIC_INJECTED_DOWNSTREAM_PARAMETER_CALL_COUNT|ENTRYPOINT_OWN_MAIN_PRESENT|RESIDENT_CLIENT_FACTORY_BINDING_READY|PRIMARY_DOWNSTREAM_SOURCE|PRIMARY_DOWNSTREAM_SOURCE_SHA256|PRIMARY_DOWNSTREAM_MAIN_REACHABLE_SYMBOL_COUNT|PRIMARY_DOWNSTREAM_MAIN_ROLES|PRIMARY_DOWNSTREAM_MAIN_SAFE|HELPER_CANDIDATE_COUNT|SELECTED_SAFE_HELPER_COUNT|SELECTED_SAFE_HELPERS|SELECTED_SAFE_HELPER_ROLES|SELECTED_HELPERS_COVER_TERMINAL_CHAIN|FILE_ARTIFACT_CONTRACT_READY|THIN_DOWNSTREAM_ADAPTER_REQUIRED|THIN_DOWNSTREAM_ADAPTER_TARGET|THIN_DOWNSTREAM_ADAPTER_TEST_TARGET|THIN_DOWNSTREAM_ADAPTER_BINDING_MODE|THIN_DOWNSTREAM_ADAPTER_BINDING_READY|SINGLE_EXISTING_DOWNSTREAM_RUNNER_READY|PRIMARY_DOWNSTREAM_MAIN_IMPORT_FORBIDDEN|PRIMARY_DOWNSTREAM_TEST_EVIDENCE_COUNT|RUNTIME_BINDING_AUDIT_READY|BLOCKERS|RUNTIME_BINDING_AUTHORITY_CONTRACT|RUNTIME_BINDING_FINGERPRINT|RUNTIME_BINDING_AUTHORITY_SHA256|RUNTIME_BINDING_AUTHORITY|RUNTIME_BINDING_AUTHORITY_CREATED|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
