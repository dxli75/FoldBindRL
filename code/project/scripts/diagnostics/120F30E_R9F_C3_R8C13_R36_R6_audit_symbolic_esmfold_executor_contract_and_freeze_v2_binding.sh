#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R6"
TMP_ROOT="/tmp/a_x"

R36R5_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R5_R1_transitive_binding.json"
R36R5_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R5_R1_repair_r36r4_real_workplan_path_key_and_resume_transitive_binding_audit.sh"
R36R5_SCRIPT_SHA="9af39642941d00e1eb1f88611ad7148a1789aff814f5531efe69ba172d47834d"

R36R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R4_final_binding.json"
R36R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R3_focused_binding.json"

OLD_BINDING_SHA="4528f26e304b488afd92ef15101ce05079fcddf1f472bad277d2543456ae1ed7"
OLD_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${OLD_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="d6d8ce351812d637a4fcd3f19e4065035f8bc116058862e4393b88d570a811e9"
BRIDGE_TEST="$PROJECT/tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_SHA="d86196f249e0adc3c1751200953e7aa87bcd930dbf3b1c4caa29d6c6c1a46528"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

CLI_CONTRACT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R3_cli_contract.json"
R33R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R4_microbatch_parity.json"

REPORT="${TMP_ROOT}/${STAGE}_symbolic_executor_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_symbolic_executor_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_symbolic_executor_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_symbolic_executor_binding_excerpts.txt"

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
  "$R36R5_REPORT" "$R36R5_SCRIPT" "$R36R4_REPORT" "$R36R3_REPORT" \
  "$OLD_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER" \
  "$CLI_CONTRACT" "$R33R4_REPORT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36R5_SCRIPT" | grep -q "^${R36R5_SCRIPT_SHA}  " \
  || fail 120 "R36_R5_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$OLD_BINDING" | grep -q "^${OLD_BINDING_SHA}  " \
  || fail 120 "OLD_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R36R5_REPORT" "$R36R4_REPORT" "$R36R3_REPORT" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$CLI_CONTRACT" "$R33R4_REPORT" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r36r5_s, r36r4_s, r36r3_s,
    old_binding_s, old_binding_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    cli_contract_s, r33r4_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R5 = Path(r36r5_s).resolve()
R36R4 = Path(r36r4_s).resolve()
R36R3 = Path(r36r3_s).resolve()
OLD_BINDING = Path(old_binding_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
CLI_CONTRACT = Path(cli_contract_s).resolve()
R33R4 = Path(r33r4_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CORRECTED_CONTRACT = "terminal-esmfold-resident-binding-authority-v2"

SCAN_ROOTS = (
    PROJECT / "src/foldbindrl",
    PROJECT / "scripts",
)

ENTRY_HINTS = (
    "terminal_workplan_esmfold",
    "terminal_esmfold",
    "portfolio_esmfold",
    "esmfold_batch",
)

ROLE_ESMFOLD = (
    "esmfold",
    "esm_fold",
    "esm-fold",
)
ROLE_FASTA = (
    "fasta",
    "fasta_path",
    "input_fasta",
    "sequence_fasta",
)
ROLE_OUTPUT = (
    "pdb_root",
    "pdb_dir",
    "pdb_output",
    "output_dir",
    "output_root",
    "structure_dir",
)
SUBPROCESS_NAMES = {
    "subprocess.run",
    "subprocess.Popen",
    "subprocess.check_call",
    "subprocess.check_output",
    "run",
    "Popen",
    "check_call",
    "check_output",
}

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


def expr_names(node: ast.AST) -> set[str]:
    return {
        sub.id
        for sub in ast.walk(node)
        if isinstance(sub, ast.Name)
    }


def expr_strings(node: ast.AST) -> set[str]:
    return {
        sub.value
        for sub in ast.walk(node)
        if isinstance(sub, ast.Constant)
        and isinstance(sub.value, str)
    }


def semantic_roles_from_tokens(tokens: set[str]) -> set[str]:
    blob = " ".join(sorted(tokens)).lower()
    roles = set()
    if any(token in blob for token in ROLE_ESMFOLD):
        roles.add("esmfold_executable")
    if any(token in blob for token in ROLE_FASTA):
        roles.add("fasta_input")
    if any(token in blob for token in ROLE_OUTPUT):
        roles.add("pdb_output_root")
    if "--fasta" in blob:
        roles.add("fasta_flag")
    if "--pdb" in blob:
        roles.add("pdb_flag")
    return roles


def assignment_map(fn: ast.AST) -> dict[str, ast.AST]:
    result = {}
    for node in ast.walk(fn):
        if isinstance(node, ast.Assign) and len(node.targets) == 1:
            target = node.targets[0]
            if isinstance(target, ast.Name):
                result[target.id] = node.value
        elif isinstance(node, ast.AnnAssign):
            if isinstance(node.target, ast.Name) and node.value is not None:
                result[node.target.id] = node.value
    return result


def expand_expr(
    expr: ast.AST,
    assignments: dict[str, ast.AST],
    depth: int = 0,
    seen: set[str] | None = None,
) -> dict[str, Any]:
    if seen is None:
        seen = set()
    if depth > 8:
        return {
            "names": sorted(expr_names(expr)),
            "strings": sorted(expr_strings(expr)),
            "roles": sorted(
                semantic_roles_from_tokens(
                    expr_names(expr) | expr_strings(expr)
                )
            ),
            "expanded": False,
        }

    names = set(expr_names(expr))
    strings = set(expr_strings(expr))
    expanded_any = False

    for name in list(names):
        if name in seen:
            continue
        assigned = assignments.get(name)
        if assigned is None:
            continue
        seen2 = set(seen)
        seen2.add(name)
        child = expand_expr(
            assigned,
            assignments,
            depth + 1,
            seen2,
        )
        names.update(child["names"])
        strings.update(child["strings"])
        expanded_any = True

    roles = semantic_roles_from_tokens(
        names | strings
    )

    return {
        "names": sorted(names),
        "strings": sorted(strings),
        "roles": sorted(roles),
        "expanded": expanded_any,
    }


def function_records(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []

    result = []
    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        args = (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
        arg_names = [arg.arg for arg in args]
        assignments = assignment_map(fn)

        calls = []
        subprocess_calls = []
        for call in [
            node
            for node in ast.walk(fn)
            if isinstance(node, ast.Call)
        ]:
            name = call_name(call.func)
            rec = {
                "line": int(call.lineno),
                "name": name,
                "args": [
                    source_segment(text, arg)[:2200]
                    for arg in call.args
                ],
                "keywords": {
                    kw.arg: source_segment(text, kw.value)[:2200]
                    for kw in call.keywords
                    if kw.arg
                },
            }
            calls.append(rec)

            tail = name.split(".")[-1]
            if (
                name.startswith("subprocess.")
                or tail in {
                    "run",
                    "Popen",
                    "check_call",
                    "check_output",
                }
            ):
                cmd_expr = call.args[0] if call.args else None
                expanded = (
                    expand_expr(cmd_expr, assignments)
                    if cmd_expr is not None
                    else {
                        "names": [],
                        "strings": [],
                        "roles": [],
                        "expanded": False,
                    }
                )
                subprocess_calls.append({
                    **rec,
                    "command_expansion": expanded,
                })

        body = source_segment(text, fn)
        tokens = set(arg_names)
        tokens.update(expr_strings(fn))
        tokens.update(expr_names(fn))

        result.append({
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha(path),
            "function": fn.name,
            "line": int(fn.lineno),
            "end_line": int(getattr(fn, "end_lineno", fn.lineno)),
            "arg_names": arg_names,
            "semantic_roles":
                sorted(semantic_roles_from_tokens(tokens)),
            "subprocess_calls": subprocess_calls,
            "calls": calls,
            "body": body[:18000],
        })
    return result


def source_files() -> list[Path]:
    files = []
    seen = set()
    for root in SCAN_ROOTS:
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            files.append(path.resolve())
    return files


FILES = source_files()
FUNCTIONS = []
for path in FILES:
    FUNCTIONS.extend(function_records(path))

BY_NAME: dict[str, list[dict[str, Any]]] = defaultdict(list)
for rec in FUNCTIONS:
    BY_NAME[rec["function"]].append(rec)


def unique_function(name: str) -> dict[str, Any] | None:
    rows = BY_NAME.get(name, [])
    if len(rows) == 1:
        return rows[0]
    return None


def caller_edges() -> list[dict[str, Any]]:
    edges = []
    for caller in FUNCTIONS:
        for call in caller["calls"]:
            callee_name = call["name"].split(".")[-1]
            callee = unique_function(callee_name)
            if callee is None:
                continue
            edges.append({
                "caller_path": caller["path"],
                "caller_function": caller["function"],
                "callee_path": callee["path"],
                "callee_function": callee["function"],
                "line": call["line"],
                "args": call["args"],
                "keywords": call["keywords"],
            })
    return edges


EDGES = caller_edges()


def edge_roles(edge: dict[str, Any]) -> set[str]:
    tokens = set(edge["args"])
    tokens.update(edge["keywords"].keys())
    tokens.update(edge["keywords"].values())
    return semantic_roles_from_tokens(tokens)


def find_symbolic_executor_chains() -> list[dict[str, Any]]:
    executors = [
        rec
        for rec in FUNCTIONS
        if rec["subprocess_calls"]
    ]

    results = []

    for executor in executors:
        direct_roles = set(executor["semantic_roles"])
        for sub in executor["subprocess_calls"]:
            direct_roles.update(
                sub["command_expansion"]["roles"]
            )

        incoming = [
            edge
            for edge in EDGES
            if (
                edge["callee_path"] == executor["path"]
                and edge["callee_function"] == executor["function"]
            )
        ]

        caller_role_union = set()
        for edge in incoming:
            caller_role_union.update(edge_roles(edge))

        combined = direct_roles | caller_role_union

        # A generic executor can be accepted when:
        #   * it really owns subprocess,
        #   * its own args/command or unique callers expose ESMFold executable,
        #     FASTA input and PDB/output-root roles.
        if {
            "esmfold_executable",
            "fasta_input",
            "pdb_output_root",
        }.issubset(combined):
            results.append({
                "executor": executor,
                "incoming_edges": incoming,
                "direct_roles": sorted(direct_roles),
                "caller_roles": sorted(caller_role_union),
                "combined_roles": sorted(combined),
                "kind": "SYMBOLIC_EXECUTOR_ROLE_CLOSURE",
            })

    # Also accept a unique command-builder -> generic-executor relation:
    # command builder has the three semantic roles and passes a command-like
    # object into a subprocess-owning function.
    for builder in FUNCTIONS:
        builder_roles = set(builder["semantic_roles"])
        if not {
            "esmfold_executable",
            "fasta_input",
            "pdb_output_root",
        }.issubset(builder_roles):
            continue

        for edge in EDGES:
            if (
                edge["caller_path"] != builder["path"]
                or edge["caller_function"] != builder["function"]
            ):
                continue
            callee = unique_function(edge["callee_function"])
            if callee is None or not callee["subprocess_calls"]:
                continue

            results.append({
                "builder": builder,
                "edge": edge,
                "executor": callee,
                "combined_roles": sorted(builder_roles),
                "kind": "BUILDER_TO_GENERIC_EXECUTOR",
            })

    unique = {}
    for rec in results:
        key = json.dumps(
            {
                "kind": rec["kind"],
                "executor_path": rec["executor"]["path"],
                "executor_function": rec["executor"]["function"],
                "builder_path": (
                    rec.get("builder", {}).get("path")
                ),
                "builder_function": (
                    rec.get("builder", {}).get("function")
                ),
            },
            sort_keys=True,
        )
        unique[key] = rec
    return list(unique.values())


def entry_reachable_chains(
    chains: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    entry_nodes = {
        (rec["path"], rec["function"])
        for rec in FUNCTIONS
        if any(
            hint in (
                rec["path"] + "::" + rec["function"]
            ).lower()
            for hint in ENTRY_HINTS
        )
    }

    # Build forward graph over exact unique symbols.
    graph: dict[tuple[str, str], set[tuple[str, str]]] = defaultdict(set)
    for edge in EDGES:
        caller = (
            edge["caller_path"],
            edge["caller_function"],
        )
        callee = (
            edge["callee_path"],
            edge["callee_function"],
        )
        graph[caller].add(callee)

    reachable = set(entry_nodes)
    frontier = list(entry_nodes)
    for _ in range(8):
        next_frontier = []
        for node in frontier:
            for child in graph.get(node, set()):
                if child not in reachable:
                    reachable.add(child)
                    next_frontier.append(child)
        frontier = next_frontier
        if not frontier:
            break

    accepted = []
    for chain in chains:
        executor_node = (
            chain["executor"]["path"],
            chain["executor"]["function"],
        )
        builder_node = None
        if "builder" in chain:
            builder_node = (
                chain["builder"]["path"],
                chain["builder"]["function"],
            )

        if (
            executor_node in reachable
            or (
                builder_node is not None
                and builder_node in reachable
            )
        ):
            accepted.append(chain)

    return accepted


def focused_text_hits() -> list[dict[str, Any]]:
    """Text-level evidence for dynamic/generic command plumbing.

    This is not sufficient alone to freeze authority, but it makes the final
    report useful when the AST role closure still fails.
    """
    results = []
    for path in FILES:
        try:
            text = path.read_text(
                encoding="utf-8",
                errors="ignore",
            )
        except Exception:
            continue
        low = text.lower()
        if "esmfold" not in low:
            continue
        if not (
            "fasta" in low
            or "pdb" in low
            or "output_dir" in low
        ):
            continue

        lines = []
        for lineno, line in enumerate(text.splitlines(), 1):
            low_line = line.lower()
            if (
                "esmfold" in low_line
                or "fasta" in low_line
                or "--pdb" in low_line
                or "pdb_root" in low_line
                or "output_dir" in low_line
                or "subprocess" in low_line
            ):
                lines.append({
                    "line": lineno,
                    "text": line.strip(),
                })
        if lines:
            results.append({
                "path": str(path.relative_to(PROJECT)),
                "sha256": sha(path),
                "hits": lines[:160],
            })

    return results


def downstream_pdb_ready() -> tuple[bool, list[dict[str, Any]]]:
    rows = []
    ready = False
    for rel in (
        "scripts/data/evaluate_mcts_portfolio_monomer_gate.py",
        "scripts/data/evaluate_production_monomer_gate.py",
        "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
        "scripts/data/cache_production_terminal_evaluations.py",
    ):
        path = PROJECT / rel
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        low = text.lower()
        hit = any(
            token in low
            for token in (
                "pdb_path",
                "structure_path",
                "esmfold",
                ".pdb",
            )
        )
        ready = ready or hit
        rows.append({
            "path": rel,
            "sha256": sha(path),
            "pdb_surface": hit,
        })
    return ready, rows


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r36r5 = load_json(R36R5)
r36r4 = load_json(R36R4)
r36r3 = load_json(R36R3)
old_binding = load_json(OLD_BINDING)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)
cli_contract = load_json(CLI_CONTRACT)
r33r4 = load_json(R33R4)

if r36r5.get("status") != "PASS":
    raise AuditError("R36_R5_R1_NOT_PASS")
if r36r5.get("source_truth_ready") is not False:
    raise AuditError("R36_R5_R1_UNEXPECTED_SOURCE_TRUTH_READY")
if set(r36r5.get("blockers", [])) != {
    "TRANSITIVE_SOURCE_PLUS_REAL_FASTA_CANDIDATE_FLOW_NOT_PROVEN",
    "TRANSITIVE_PROJECT_ESMFOLD_COMMAND_NOT_PROVEN",
    "EXTERNAL_PDB_OUTPUT_ROOT_NOT_PROVEN",
}:
    raise AuditError(
        "R36_R5_R1_BLOCKERS_DIFFER:"
        + json.dumps(r36r5.get("blockers"), sort_keys=True)
    )

if r36r4.get("real_workplan_schema_exact") is not True:
    raise AuditError("R36_R4_REAL_WORKPLAN_NOT_EXACT")
if r36r4.get("header_to_pdb_ready") is not True:
    raise AuditError("R36_R4_HEADER_TO_PDB_NOT_READY")
if r36r4.get("no_competing_workplan_destination") is not True:
    raise AuditError("R36_R4_COMPETING_DESTINATION")

if r36r3.get("candidate_real_workplan_count") != 1:
    raise AuditError("R36_R3_REAL_WORKPLAN_COUNT_DIFFERS")

for path, expected, label in (
    (OLD_BINDING, old_binding_sha, "OLD_BINDING"),
    (ESMFOLD_AUTHORITY, esmfold_authority_sha, "ESMFOLD_AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if old_binding.get("contract") != "terminal-esmfold-resident-binding-authority-v1":
    raise AuditError("OLD_BINDING_CONTRACT_DIFFERS")
if esmfold_authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")

if cli_contract.get("status") != "PASS":
    raise AuditError("CLI_CONTRACT_NOT_PASS")
if cli_contract.get("fasta_invocation", {}).get("token") != "--fasta":
    raise AuditError("CLI_FASTA_TOKEN_DIFFERS")
if cli_contract.get("output_invocation", {}).get("token") != "--pdb":
    raise AuditError("CLI_PDB_TOKEN_DIFFERS")

for key in (
    "batch_composition_parity_pass",
    "order_parity_pass",
    "cross_path_parity_pass",
):
    if r33r4.get(key) is not True:
        raise AuditError(f"R33_R4_REQUIRED_PROOF_FALSE:{key}")

records_key = r36r5.get("records_key")
identity_key = r36r5.get("identity_key")
sequence_key = r36r5.get("sequence_key")
real_workplan_path = Path(
    r36r5.get("real_workplan")
).resolve()
real_workplan_sha = r36r5.get(
    "real_workplan_sha256"
)

if (records_key, identity_key, sequence_key) != (
    "candidates",
    "terminal_key",
    "sequence",
):
    raise AuditError(
        "WORKPLAN_TRIPLE_DIFFERS:"
        + json.dumps(
            [records_key, identity_key, sequence_key]
        )
    )
if not real_workplan_path.is_file():
    raise AuditError("REAL_WORKPLAN_MISSING")
if sha(real_workplan_path) != real_workplan_sha:
    raise AuditError("REAL_WORKPLAN_SHA_DIFFERS")

# Important interpretation:
# R36_R5_R1 found source FASTA evidence but no real FASTA/PDB artifacts for this
# 41-record workplan. That is compatible with a generated-but-never-executed
# workplan. Runtime artifact absence must not be misread as proof that the source
# execution contract does not exist.
generated_but_not_executed_is_possible = bool(
    r36r5.get("source_fasta_ready") is True
    and r36r5.get("real_fasta_ready") is False
    and r36r5.get("actual_terminal_pdb_evidence_present") is False
)

# ------------------------------------------------------------------
# Symbolic executor audit.
# ------------------------------------------------------------------
all_symbolic_chains = find_symbolic_executor_chains()
reachable_symbolic_chains = entry_reachable_chains(
    all_symbolic_chains
)
text_hits = focused_text_hits()

symbolic_executor_ready = bool(
    reachable_symbolic_chains
)

# Candidate -> FASTA source path is already proven by R36_R5_R1 itself.
source_fasta_ready = (
    r36r5.get("source_fasta_ready") is True
    and r36r5.get("fasta_source_evidence_count", 0) > 0
)

# The project-side symbolic command contract only needs to prove the three
# semantic roles enter a real subprocess path. Exact external CLI flag semantics
# are separately frozen by R33_R3 (--fasta / --pdb), and header->PDB behavior is
# separately proven by R33_R4.
legacy_command_ready = bool(
    symbolic_executor_ready
)
external_output_root_ready = bool(
    legacy_command_ready
    and cli_contract["output_invocation"]["token"] == "--pdb"
    and r36r4.get("header_to_pdb_ready") is True
    and r36r4.get("no_competing_workplan_destination") is True
)

candidate_to_fasta_ready = bool(
    source_fasta_ready
)

bridge_text = BRIDGE.read_text(encoding="utf-8", errors="ignore")
bridge_external_output_root_supported = (
    "external_output_root" in bridge_text
)
bridge_extension_required = bool(
    external_output_root_ready
    and not bridge_external_output_root_supported
)

bridge_artifact_schema_ready = all(
    field in bridge_text
    for field in (
        "record_id",
        "sequence_sha256",
        "microbatch_composition_sha256",
        "pdb_path",
        "pdb_sha256",
        "pdb_size_bytes",
    )
)

downstream_ready, downstream_rows = downstream_pdb_ready()

blockers = []
if not candidate_to_fasta_ready:
    blockers.append("SOURCE_CANDIDATE_TO_FASTA_NOT_READY")
if not symbolic_executor_ready:
    blockers.append("SYMBOLIC_ESMFOLD_EXECUTOR_ROLE_CLOSURE_NOT_PROVEN")
if not external_output_root_ready:
    blockers.append("EXTERNAL_OUTPUT_ROOT_SEMANTICS_NOT_PROVEN")
if not bridge_artifact_schema_ready:
    blockers.append("BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE")
if not downstream_ready:
    blockers.append("DOWNSTREAM_PDB_SURFACE_NOT_READY")

source_truth_ready = len(blockers) == 0

new_authority_created = False
new_authority_path = None
new_authority_sha = None
new_fingerprint = None

if source_truth_ready:
    core = {
        "contract": CORRECTED_CONTRACT,
        "supersedes_binding_authority_sha256":
            old_binding_sha,
        "superseded_v1_not_for_production_use":
            True,
        "supersession_reason":
            "R36_R1 selected downstream result artifacts rather than the strict ESMFold workplan chain.",
        "esmfold_resident_worker_authority_sha256":
            esmfold_authority_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "resident_bridge_test_sha256":
            bridge_test_sha,
        "adapter_sha256":
            adapter_sha,
        "client_sha256":
            client_sha,
        "worker_sha256":
            worker_sha,
        "binding": {
            "records_key":
                records_key,
            "identity_key":
                identity_key,
            "sequence_key":
                sequence_key,
            "pdb_path_key":
                None,
            "pdb_root_key":
                None,
            "external_output_root_required":
                True,
            "external_output_root_argument_name":
                "external_output_root",
            "pdb_suffix":
                ".pdb",
            "pdb_filename_identity_source":
                identity_key,
        },
        "destination_mode":
            "EXTERNAL_OUTPUT_ROOT",
        "legacy_esmfold_cli_contract": {
            "source_of_truth":
                str(CLI_CONTRACT),
            "fasta_flag":
                "--fasta",
            "pdb_output_root_flag":
                "--pdb",
            "header_to_pdb_filename":
                "<header>.pdb",
        },
        "strict_real_workplan": {
            "path":
                str(real_workplan_path),
            "sha256":
                real_workplan_sha,
            "record_count":
                r36r5.get("real_workplan_record_count"),
        },
        "source_fasta_evidence_from_r36_r5":
            r36r5.get("fasta_source_evidence"),
        "symbolic_executor_chains":
            reachable_symbolic_chains,
        "generated_but_not_executed_is_possible":
            generated_but_not_executed_is_possible,
        "real_fasta_required_for_binding":
            False,
        "real_terminal_pdb_required_for_binding":
            False,
        "bridge_external_output_root_extension_required":
            bridge_extension_required,
        "microbatch_composition_provenance_required":
            True,
        "same_microbatch_composition_required_for_parity":
            True,
        "implicit_schema_guessing_forbidden":
            True,
        "partial_microbatch_write_forbidden":
            True,
        "legacy_cli_path_preserved":
            True,
        "execution_allowed_yet":
            False,
        "next": (
            "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_"
            "ESMFOLD_RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_"
            "AND_REAL_WORKPLAN_CONTRACT_TESTS"
        ),
    }

    new_fingerprint = hashlib.sha256(
        canonical_bytes(core)
    ).hexdigest()

    document = {
        **core,
        "binding_fingerprint":
            new_fingerprint,
    }
    artifact_bytes = canonical_bytes(
        document
    )
    new_authority_sha = hashlib.sha256(
        artifact_bytes
    ).hexdigest()

    outdir = (
        PROJECT
        / "cache/terminal_esmfold_resident_binding_authorities"
    )
    outdir.mkdir(
        parents=True,
        exist_ok=True,
    )
    new_authority_path = (
        outdir
        / f"{new_authority_sha}.json"
    )

    if new_authority_path.exists():
        if new_authority_path.read_bytes() != artifact_bytes:
            raise AuditError(
                "CORRECTED_V2_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / (
            f".{new_authority_sha}.tmp.{os.getpid()}"
        )
        tmp.write_bytes(
            artifact_bytes
        )
        if sha(tmp) != new_authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "CORRECTED_V2_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(
            tmp,
            new_authority_path,
        )
        new_authority_created = True

    if sha(new_authority_path) != new_authority_sha:
        raise AuditError(
            "CORRECTED_V2_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if source_truth_ready and bridge_extension_required:
    classification = (
        "GENERATED_BUT_UNEXECUTED_REAL_WORKPLAN_RUNTIME_ARTIFACT_ABSENCE_"
        "NO_LONGER_MISUSED_AS_BINDING_BLOCKER_SOURCE_FASTA_ALREADY_PROVEN_"
        "SYMBOLIC_PROJECT_ESMFOLD_EXECUTOR_ROLE_CLOSURE_AND_R33_CLI_CONTRACT_"
        "PROVE_EXTERNAL_OUTPUT_ROOT_CORRECTED_V2_AUTHORITY_FROZEN_"
        "R35_BRIDGE_REQUIRES_EXTERNAL_OUTPUT_ROOT_EXTENSION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_"
        "ESMFOLD_RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_"
        "AND_REAL_WORKPLAN_CONTRACT_TESTS"
    )
elif source_truth_ready:
    classification = (
        "SYMBOLIC_PROJECT_ESMFOLD_EXECUTOR_AND_R33_CLI_CONTRACT_CLOSE_"
        "FINAL_BINDING_CORRECTED_V2_AUTHORITY_FROZEN_BRIDGE_ALREADY_READY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_COMPATIBILITY_AND_REAL_ARTIFACT_TESTS"
    )
else:
    classification = (
        "SOURCE_FASTA_PROVEN_AND_UNEXECUTED_WORKPLAN_ARTIFACT_ABSENCE_"
        "EXPLAINED_BUT_SYMBOLIC_ESMFOLD_EXECUTOR_ROLE_CLOSURE_STILL_"
        "REQUIRES_ONE_FOCUSED_SOURCE_SLICE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R7_AUDIT_EXACT_SYMBOLIC_"
        "ESMFOLD_EXECUTOR_SOURCE_SLICE"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R6",
    "status": "PASS",
    "classification": classification,
    "old_v1_binding_authority_sha256":
        old_binding_sha,
    "old_v1_binding_authority_valid_for_production_use":
        False,
    "old_v1_binding_authority_mutated":
        False,
    "records_key":
        records_key,
    "identity_key":
        identity_key,
    "sequence_key":
        sequence_key,
    "real_workplan":
        str(real_workplan_path),
    "real_workplan_sha256":
        real_workplan_sha,
    "generated_but_not_executed_is_possible":
        generated_but_not_executed_is_possible,
    "source_fasta_ready":
        source_fasta_ready,
    "candidate_to_fasta_ready":
        candidate_to_fasta_ready,
    "scanned_python_file_count":
        len(FILES),
    "function_count":
        len(FUNCTIONS),
    "call_edge_count":
        len(EDGES),
    "all_symbolic_executor_chain_count":
        len(all_symbolic_chains),
    "reachable_symbolic_executor_chain_count":
        len(reachable_symbolic_chains),
    "reachable_symbolic_executor_chains":
        reachable_symbolic_chains,
    "symbolic_executor_ready":
        symbolic_executor_ready,
    "focused_text_hit_count":
        len(text_hits),
    "legacy_command_ready":
        legacy_command_ready,
    "external_output_root_ready":
        external_output_root_ready,
    "destination_mode": (
        "EXTERNAL_OUTPUT_ROOT"
        if external_output_root_ready
        else None
    ),
    "bridge_external_output_root_supported":
        bridge_external_output_root_supported,
    "bridge_extension_required":
        bridge_extension_required,
    "bridge_artifact_schema_ready":
        bridge_artifact_schema_ready,
    "downstream_pdb_surface_ready":
        downstream_ready,
    "downstream_profiles":
        downstream_rows,
    "source_truth_ready":
        source_truth_ready,
    "blockers":
        blockers,
    "corrected_binding_authority_contract": (
        CORRECTED_CONTRACT
        if source_truth_ready
        else None
    ),
    "corrected_binding_fingerprint":
        new_fingerprint,
    "corrected_binding_authority_sha256":
        new_authority_sha,
    "corrected_binding_authority_path": (
        str(new_authority_path)
        if new_authority_path
        else None
    ),
    "corrected_binding_authority_created":
        new_authority_created,
    "cache_modified":
        new_authority_created,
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
    "production_execution_allowed":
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
    )
    + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"OLD_V1_BINDING_AUTHORITY_SHA256={old_binding_sha}",
        "OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE=false",
        "OLD_V1_BINDING_AUTHORITY_MUTATED=false",
        f"RECORDS_KEY={records_key}",
        f"IDENTITY_KEY={identity_key}",
        f"SEQUENCE_KEY={sequence_key}",
        f"REAL_WORKPLAN={real_workplan_path}",
        f"REAL_WORKPLAN_SHA256={real_workplan_sha}",
        f"GENERATED_BUT_NOT_EXECUTED_IS_POSSIBLE={'true' if generated_but_not_executed_is_possible else 'false'}",
        f"SOURCE_FASTA_READY={'true' if source_fasta_ready else 'false'}",
        f"CANDIDATE_TO_FASTA_READY={'true' if candidate_to_fasta_ready else 'false'}",
        f"SCANNED_PYTHON_FILE_COUNT={len(FILES)}",
        f"FUNCTION_COUNT={len(FUNCTIONS)}",
        f"CALL_EDGE_COUNT={len(EDGES)}",
        f"ALL_SYMBOLIC_EXECUTOR_CHAIN_COUNT={len(all_symbolic_chains)}",
        f"REACHABLE_SYMBOLIC_EXECUTOR_CHAIN_COUNT={len(reachable_symbolic_chains)}",
        f"SYMBOLIC_EXECUTOR_READY={'true' if symbolic_executor_ready else 'false'}",
        f"FOCUSED_TEXT_HIT_COUNT={len(text_hits)}",
        f"LEGACY_COMMAND_READY={'true' if legacy_command_ready else 'false'}",
        f"EXTERNAL_OUTPUT_ROOT_READY={'true' if external_output_root_ready else 'false'}",
        "PDB_DESTINATION_MODE="
        + (
            "EXTERNAL_OUTPUT_ROOT"
            if external_output_root_ready
            else ""
        ),
        f"BRIDGE_EXTERNAL_OUTPUT_ROOT_SUPPORTED={'true' if bridge_external_output_root_supported else 'false'}",
        f"BRIDGE_EXTENSION_REQUIRED={'true' if bridge_extension_required else 'false'}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_artifact_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_ready else 'false'}",
        f"SOURCE_TRUTH_READY={'true' if source_truth_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"CORRECTED_BINDING_AUTHORITY_CONTRACT={CORRECTED_CONTRACT if source_truth_ready else ''}",
        f"CORRECTED_BINDING_FINGERPRINT={new_fingerprint or ''}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={new_authority_sha or ''}",
        f"CORRECTED_BINDING_AUTHORITY={str(new_authority_path) if new_authority_path else ''}",
        f"CORRECTED_BINDING_AUTHORITY_CREATED={'true' if new_authority_created else 'false'}",
        f"CACHE_MODIFIED={'true' if new_authority_created else 'false'}",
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
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={next_stage}",
    ])
    + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## REACHABLE SYMBOLIC EXECUTOR CHAINS ########\n"
    + json.dumps(
        reachable_symbolic_chains,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ALL SYMBOLIC EXECUTOR CHAINS ########\n"
    + json.dumps(
        all_symbolic_chains[:100],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## FOCUSED ESMFOLD / FASTA / PDB TEXT HITS ########\n"
    + json.dumps(
        text_hits,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## R36_R5 SOURCE FASTA EVIDENCE ########\n"
    + json.dumps(
        r36r5.get("fasta_source_evidence"),
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM PDB PROFILES ########\n"
    + json.dumps(
        downstream_rows,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36_R6 FAILURE ====="
  tail -620 "$LOG"
  fail "$rc" "SYMBOLIC_ESMFOLD_EXECUTOR_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|OLD_V1_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|OLD_V1_BINDING_AUTHORITY_MUTATED|RECORDS_KEY|IDENTITY_KEY|SEQUENCE_KEY|REAL_WORKPLAN|REAL_WORKPLAN_SHA256|GENERATED_BUT_NOT_EXECUTED_IS_POSSIBLE|SOURCE_FASTA_READY|CANDIDATE_TO_FASTA_READY|SCANNED_PYTHON_FILE_COUNT|FUNCTION_COUNT|CALL_EDGE_COUNT|ALL_SYMBOLIC_EXECUTOR_CHAIN_COUNT|REACHABLE_SYMBOLIC_EXECUTOR_CHAIN_COUNT|SYMBOLIC_EXECUTOR_READY|FOCUSED_TEXT_HIT_COUNT|LEGACY_COMMAND_READY|EXTERNAL_OUTPUT_ROOT_READY|PDB_DESTINATION_MODE|BRIDGE_EXTERNAL_OUTPUT_ROOT_SUPPORTED|BRIDGE_EXTENSION_REQUIRED|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|SOURCE_TRUTH_READY|BLOCKERS|CORRECTED_BINDING_AUTHORITY_CONTRACT|CORRECTED_BINDING_FINGERPRINT|CORRECTED_BINDING_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY|CORRECTED_BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
