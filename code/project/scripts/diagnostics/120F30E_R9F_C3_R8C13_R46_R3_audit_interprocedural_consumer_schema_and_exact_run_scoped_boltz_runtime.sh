#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R3"
TMP_ROOT="/tmp/a_x"

R46R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_R2_historical_schema_resident_surfaces.json"
R46R2_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R2_audit_exact_historical_artifact_schemas_and_resident_runtime_surfaces.sh"
R46R2_SCRIPT_SHA="1ca128b22e8d7b344b32728bf32cd4fcc9ab5936516a39d5365ea230e21be811"

R46R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_R1_exact_artifact_producer_lineage.json"
R46_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_current_run_artifact_contracts.json"
R45_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R45_dynamic_binding_install.json"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

ESMFOLD_BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
ESMFOLD_BRIDGE="$PROJECT/$ESMFOLD_BRIDGE_REL"
ESMFOLD_BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

ESMFOLD_CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
ESMFOLD_CLIENT="$PROJECT/$ESMFOLD_CLIENT_REL"
ESMFOLD_CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

CONTROLLED_ENTRYPOINT_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
CONTROLLED_ENTRYPOINT="$PROJECT/$CONTROLLED_ENTRYPOINT_REL"
CONTROLLED_ENTRYPOINT_SHA="850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"

REPORT="${TMP_ROOT}/${STAGE}_interprocedural_schema_boltz_runtime.json"
DETAILS="${TMP_ROOT}/${STAGE}_interprocedural_schema_boltz_runtime.txt"
LOG="${TMP_ROOT}/${STAGE}_interprocedural_schema_boltz_runtime.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_interprocedural_schema_boltz_runtime_excerpts.txt"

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
  "$R46R2_REPORT" "$R46R2_SCRIPT" "$R46R1_REPORT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$WORKPLAN" "$MONOMER" "$INTERFACE" "$VALIDITY" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_CLIENT" "$CONTROLLED_ENTRYPOINT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R46R2_SCRIPT" | grep -q "^${R46R2_SCRIPT_SHA}  " || fail 120 "R46_R2_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$ESMFOLD_BRIDGE" | grep -q "^${ESMFOLD_BRIDGE_SHA}  " || fail 120 "ESMFOLD_BRIDGE_SHA_DIFFERS"
sha256sum "$ESMFOLD_CLIENT" | grep -q "^${ESMFOLD_CLIENT_SHA}  " || fail 120 "ESMFOLD_CLIENT_SHA_DIFFERS"
sha256sum "$CONTROLLED_ENTRYPOINT" | grep -q "^${CONTROLLED_ENTRYPOINT_SHA}  " || fail 120 "CONTROLLED_ENTRYPOINT_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R46R2_REPORT" "$R46R1_REPORT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" "$WORKPLAN" "$WORKPLAN_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_BRIDGE_REL" "$ESMFOLD_BRIDGE_SHA" \
  "$ESMFOLD_CLIENT" "$ESMFOLD_CLIENT_REL" "$ESMFOLD_CLIENT_SHA" \
  "$CONTROLLED_ENTRYPOINT" "$CONTROLLED_ENTRYPOINT_REL" "$CONTROLLED_ENTRYPOINT_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

(
    _,
    project_s,
    r46r2_s, r46r1_s, r46_s, r45_s,
    dynamic_auth_s, dynamic_auth_sha,
    workplan_s, workplan_sha,
    monomer_s, monomer_rel, monomer_sha,
    interface_s, interface_rel, interface_sha,
    validity_s, validity_rel, validity_sha,
    esmfold_bridge_s, esmfold_bridge_rel, esmfold_bridge_sha,
    esmfold_client_s, esmfold_client_rel, esmfold_client_sha,
    controlled_entry_s, controlled_entry_rel, controlled_entry_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R46R2 = Path(r46r2_s).resolve()
R46R1 = Path(r46r1_s).resolve()
R46 = Path(r46_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dynamic_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
MONOMER = Path(monomer_s).resolve()
INTERFACE = Path(interface_s).resolve()
VALIDITY = Path(validity_s).resolve()
ESMFOLD_BRIDGE = Path(esmfold_bridge_s).resolve()
ESMFOLD_CLIENT = Path(esmfold_client_s).resolve()
CONTROLLED_ENTRY = Path(controlled_entry_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-current-run-artifact-contract-authority-v1"

FORBIDDEN_CONTROL = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "native_terminal_backup",
    "model_registry",
    "promote(",
)

BOLTZ_DIRECT_MARKERS = (
    "boltz predict",
    "/boltz",
    "bin/boltz",
    "python -m boltz",
    "from boltz",
    "import boltz",
)

PROCESS_MARKERS = (
    "subprocess.popen",
    "subprocess.run",
    "popen(",
    "create_subprocess_exec",
)

LIFECYCLE_MARKERS = (
    ".terminate(",
    ".wait(",
    ".close(",
    "health",
    "shutdown",
)

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def canonical(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        + "\n"
    ).encode("utf-8")

def lit(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None

def seg(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    return (ast.get_source_segment(text, node) or "").strip()

def cname(node: ast.AST) -> str:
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

def module_name_for_path(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[:2] == ["src", "foldbindrl"]:
        return ".".join(parts[1:]).removesuffix(".py")
    if parts and parts[0] == "scripts":
        return ".".join(parts).removesuffix(".py")
    return None

@dataclass
class FunctionRecord:
    uid: str
    module: str
    path: Path
    name: str
    params: list[str]
    node: ast.FunctionDef | ast.AsyncFunctionDef
    text: str
    imports: dict[str, tuple[str, str | None]]

def build_function_index() -> tuple[
    dict[str, FunctionRecord],
    dict[tuple[str, str], str],
    dict[str, list[str]],
]:
    by_uid: dict[str, FunctionRecord] = {}
    by_module_name: dict[tuple[str, str], str] = {}
    by_simple_name: dict[str, list[str]] = {}

    roots = (
        PROJECT / "src/foldbindrl",
        PROJECT / "scripts/data",
        PROJECT / "scripts/run",
        PROJECT / "scripts/workers",
    )

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            module = module_name_for_path(path)
            if not module:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
                tree = ast.parse(text)
            except Exception:
                continue

            imports: dict[str, tuple[str, str | None]] = {}
            for node in tree.body:
                if isinstance(node, ast.ImportFrom) and node.module:
                    for alias in node.names:
                        imports[alias.asname or alias.name] = (node.module, alias.name)
                elif isinstance(node, ast.Import):
                    for alias in node.names:
                        imports[alias.asname or alias.name] = (alias.name, None)

            for node in ast.walk(tree):
                if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    continue
                params = (
                    [arg.arg for arg in node.args.posonlyargs]
                    + [arg.arg for arg in node.args.args]
                    + [arg.arg for arg in node.args.kwonlyargs]
                )
                uid = f"{module}:{node.name}:{node.lineno}"
                rec = FunctionRecord(
                    uid=uid,
                    module=module,
                    path=path,
                    name=node.name,
                    params=params,
                    node=node,
                    text=text,
                    imports=imports,
                )
                by_uid[uid] = rec
                by_module_name.setdefault((module, node.name), uid)
                by_simple_name.setdefault(node.name, []).append(uid)

    return by_uid, by_module_name, by_simple_name

FUNCTIONS, BY_MODULE_NAME, BY_SIMPLE_NAME = build_function_index()

def cli_dest(path: Path, option: str) -> tuple[str, str]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if not (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == "add_argument"
        ):
            continue
        options = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str)
        ]
        if option not in options:
            continue
        longs = [x for x in options if x.startswith("--")]
        basis = longs[0] if longs else options[0]
        return basis.lstrip("-").replace("-", "_"), seg(text, node)
    raise AuditError(f"CLI_OPTION_NOT_FOUND:{path}:{option}")

def resolve_call(
    current: FunctionRecord,
    call: ast.Call,
) -> list[str]:
    name = cname(call.func)
    out: list[str] = []

    if isinstance(call.func, ast.Name):
        simple = call.func.id
        local = BY_MODULE_NAME.get((current.module, simple))
        if local:
            out.append(local)

        imported = current.imports.get(simple)
        if imported:
            module, symbol = imported
            if symbol:
                uid = BY_MODULE_NAME.get((module, symbol))
                if uid:
                    out.append(uid)

        if not out:
            candidates = BY_SIMPLE_NAME.get(simple, [])
            if len(candidates) == 1:
                out.extend(candidates)

    elif isinstance(call.func, ast.Attribute):
        if isinstance(call.func.value, ast.Name):
            base = call.func.value.id
            imported = current.imports.get(base)
            if imported:
                module, symbol = imported
                if symbol is None:
                    uid = BY_MODULE_NAME.get((module, call.func.attr))
                    if uid:
                        out.append(uid)

    # Deduplicate preserving order.
    seen = set()
    return [uid for uid in out if not (uid in seen or seen.add(uid))]

def function_containing(
    path: Path,
    text: str,
    tree: ast.Module,
    needle: str,
) -> list[FunctionRecord]:
    module = module_name_for_path(path)
    if not module:
        return []
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        body = seg(text, node)
        if needle in body:
            uid = f"{module}:{node.name}:{node.lineno}"
            if uid in FUNCTIONS:
                rows.append(FUNCTIONS[uid])
    return rows

def analyze_taint(
    source: Path,
    option: str,
    *,
    max_depth: int = 8,
) -> dict[str, Any]:
    source_text = source.read_text(encoding="utf-8", errors="ignore")
    source_tree = ast.parse(source_text)
    dest, add_argument_text = cli_dest(source, option)
    needle = f"args.{dest}"

    roots = function_containing(source, source_text, source_tree, needle)
    queue: list[tuple[str, set[str], int, str]] = []

    for root in roots:
        queue.append((root.uid, set(), 0, needle))

    required_keys = set()
    call_edges = []
    unresolved_calls = []
    taint_records = []
    visited = set()

    while queue:
        uid, incoming_params, depth, origin = queue.pop(0)
        state_key = (uid, tuple(sorted(incoming_params)))
        if state_key in visited or depth > max_depth:
            continue
        visited.add(state_key)

        rec = FUNCTIONS[uid]
        tainted = set(incoming_params)
        assignments: list[tuple[str, ast.AST, int]] = []

        for node in ast.walk(rec.node):
            target = None
            value = None
            if (
                isinstance(node, ast.Assign)
                and len(node.targets) == 1
                and isinstance(node.targets[0], ast.Name)
            ):
                target = node.targets[0].id
                value = node.value
            elif (
                isinstance(node, ast.AnnAssign)
                and isinstance(node.target, ast.Name)
                and node.value is not None
            ):
                target = node.target.id
                value = node.value
            if target and value is not None:
                assignments.append((target, value, int(getattr(node, "lineno", 0))))

        def expr_tainted(node: ast.AST) -> bool:
            text = seg(rec.text, node)
            if rec.path.resolve() == source.resolve() and needle in text:
                return True
            names = {n.id for n in ast.walk(node) if isinstance(n, ast.Name)}
            return bool(names.intersection(tainted))

        changed = True
        while changed:
            changed = False
            for target, value, line in assignments:
                if target in tainted:
                    continue
                if expr_tainted(value):
                    tainted.add(target)
                    taint_records.append({
                        "function": rec.uid,
                        "line": line,
                        "variable": target,
                        "expression": seg(rec.text, value)[:3500],
                    })
                    changed = True

        for node in ast.walk(rec.node):
            if isinstance(node, ast.Subscript):
                base = node.value
                if isinstance(base, ast.Name) and base.id in tainted:
                    key = lit(node.slice)
                    if key:
                        required_keys.add(key)

            if (
                isinstance(node, ast.Call)
                and isinstance(node.func, ast.Attribute)
                and isinstance(node.func.value, ast.Name)
                and node.func.value.id in tainted
                and node.func.attr in {"get", "pop", "setdefault", "__getitem__"}
                and node.args
            ):
                key = lit(node.args[0])
                if key:
                    required_keys.add(key)

            if not isinstance(node, ast.Call):
                continue

            tainted_args: list[int] = []
            tainted_kwargs: list[str] = []

            for index, arg in enumerate(node.args):
                if expr_tainted(arg):
                    tainted_args.append(index)

            for kw in node.keywords:
                if kw.arg and expr_tainted(kw.value):
                    tainted_kwargs.append(kw.arg)

            if not tainted_args and not tainted_kwargs:
                continue

            callees = resolve_call(rec, node)
            call_name = cname(node.func)
            call_record = {
                "caller": rec.uid,
                "caller_path": str(rec.path.relative_to(PROJECT)),
                "line": int(getattr(node, "lineno", 0)),
                "call": call_name,
                "tainted_positional_indices": tainted_args,
                "tainted_keyword_names": tainted_kwargs,
                "resolved_callees": callees,
                "text": seg(rec.text, node)[:4500],
            }
            call_edges.append(call_record)

            if not callees:
                unresolved_calls.append(call_record)
                continue

            for callee_uid in callees:
                callee = FUNCTIONS[callee_uid]
                params = set()
                for index in tainted_args:
                    if index < len(callee.params):
                        params.add(callee.params[index])
                for kw in tainted_kwargs:
                    if kw in callee.params:
                        params.add(kw)
                if params:
                    queue.append((callee_uid, params, depth + 1, rec.uid))

    return {
        "source": str(source.relative_to(PROJECT)),
        "source_sha256": sha(source),
        "option": option,
        "dest": dest,
        "add_argument": add_argument_text,
        "root_functions": [rec.uid for rec in roots],
        "visited_function_count": len(visited),
        "required_keys": sorted(required_keys),
        "taint_records": taint_records[:200],
        "call_edges": call_edges[:300],
        "unresolved_tainted_calls": unresolved_calls[:200],
    }

def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    low = text.lower()

    direct_markers = [token for token in BOLTZ_DIRECT_MARKERS if token in low]
    process_markers = [token for token in PROCESS_MARKERS if token in low]
    lifecycle_markers = [token for token in LIFECYCLE_MARKERS if token in low]
    forbidden = [token for token in FORBIDDEN_CONTROL if token in low]

    imports_boltz = bool(re.search(r"(^|\n)\s*(from|import)\s+boltz\b", low))
    explicit_executable = bool(
        re.search(r"['\"][^'\"]*boltz[^'\"]*['\"]", low)
        and any(token in low for token in ("subprocess", "popen", "run("))
    )

    direct_launch = bool(
        (direct_markers or imports_boltz or explicit_executable)
        and process_markers
    )

    resident_strength = len(set(lifecycle_markers + [
        token for token in ("resident", "run_scoped", "run-scoped", "worker", "jsonl")
        if token in low
    ]))

    return {
        "path": str(path.relative_to(PROJECT)),
        "source_sha256": sha(path),
        "direct_boltz_markers": direct_markers,
        "process_markers": process_markers,
        "lifecycle_markers": lifecycle_markers,
        "imports_boltz": imports_boltz,
        "explicit_boltz_executable_near_process_surface": explicit_executable,
        "direct_boltz_process_launch": direct_launch,
        "resident_strength": resident_strength,
        "forbidden_control_hits": forbidden,
    }

def boltz_runtime_candidates() -> list[dict[str, Any]]:
    rows = []
    for root in (
        PROJECT / "src/foldbindrl/runtime",
        PROJECT / "scripts/workers",
        PROJECT / "scripts/run",
        PROJECT / "scripts/data",
    ):
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(encoding="utf-8", errors="ignore").lower()
            except Exception:
                continue
            if "boltz" not in text and "boltz" not in path.name.lower():
                continue
            try:
                profile = source_profile(path)
            except Exception:
                continue
            score = (
                (1000 if profile["direct_boltz_process_launch"] else 0)
                + len(profile["direct_boltz_markers"]) * 100
                + len(profile["process_markers"]) * 80
                + profile["resident_strength"] * 30
                - len(profile["forbidden_control_hits"]) * 2000
            )
            rows.append({**profile, "score": score})
    rows.sort(key=lambda rec: (-rec["score"], -int(rec["direct_boltz_process_launch"]), -rec["resident_strength"], rec["path"]))
    return rows

def select_boltz_runtime(rows: list[dict[str, Any]]) -> tuple[dict[str, Any] | None, str | None]:
    eligible = [
        row for row in rows
        if row["direct_boltz_process_launch"]
        and not row["forbidden_control_hits"]
    ]
    if not eligible:
        return None, None
    top = eligible[0]
    second = eligible[1]["score"] if len(eligible) > 1 else -10**9
    if top["score"] <= second:
        return None, None
    if top["resident_strength"] >= 2:
        return top, "DIRECT_BOLTZ_PROCESS_LAUNCH_PLUS_RUN_SCOPED_LIFECYCLE"
    return top, "DIRECT_BOLTZ_PROCESS_LAUNCH_EXACT_SOURCE"

def bridge_contract() -> dict[str, Any]:
    bridge_text = ESMFOLD_BRIDGE.read_text(encoding="utf-8", errors="ignore")
    client_text = ESMFOLD_CLIENT.read_text(encoding="utf-8", errors="ignore")
    bridge_low = bridge_text.lower()
    client_low = client_text.lower()

    return {
        "bridge_path": esmfold_bridge_rel,
        "bridge_sha256": sha(ESMFOLD_BRIDGE),
        "client_path": esmfold_client_rel,
        "client_sha256": sha(ESMFOLD_CLIENT),
        "bridge_inference_markers": [
            token for token in ("model.infer", "esm-fold", ".infer(")
            if token in bridge_low
        ],
        "bridge_predict_records_surface": "predict_records" in bridge_low,
        "client_predict_records_surface": "predict_records" in client_low,
        "client_owned_process_surface": (
            "popen" in client_low
            and "terminate" in client_low
            and "wait" in client_low
        ),
    }

# Preconditions.
r46r2 = load(R46R2)
r46r1 = load(R46R1)
r46 = load(R46)
r45 = load(R45)
dynamic_auth = load(DYNAMIC_AUTH)

if r46r2.get("status") != "PASS":
    raise AuditError("R46_R2_NOT_PASS")
if r46r2.get("blockers") != [
    "HISTORICAL_ESMFOLD_RUN_ARTIFACT_SCHEMA_NOT_EXACTLY_RECOVERED",
    "HISTORICAL_BOLTZ_RUN_ARTIFACT_SCHEMA_NOT_EXACTLY_RECOVERED",
]:
    raise AuditError(
        "R46_R2_BLOCKERS_DIFFER:"
        + json.dumps(r46r2.get("blockers"), sort_keys=True)
    )
if r46r2.get("dynamic_producer_output_contracts_ready") is not True:
    raise AuditError("R46_R2_DYNAMIC_PRODUCER_OUTPUTS_REGRESSED")
if r46r1.get("dynamic_producer_output_contracts_ready") is not True:
    raise AuditError("R46_R1_DYNAMIC_PRODUCER_OUTPUTS_REGRESSED")
if r46.get("monomer_output_contract_ready") is not True:
    raise AuditError("R46_MONOMER_OUTPUT_NOT_READY")
if r46.get("interface_output_contract_ready") is not True:
    raise AuditError("R46_INTERFACE_OUTPUT_NOT_READY")
if r46.get("validity_output_contract_ready") is not True:
    raise AuditError("R46_VALIDITY_OUTPUT_NOT_READY")

for key in (
    "selected_producer_contracts_bound",
    "immutable_context_bound",
    "immutable_scaffold_root_bound",
    "dynamic_artifact_provenance_bound",
):
    if r45.get(key) is not True:
        raise AuditError(f"R45_REQUIRED_FALSE:{key}")

for path, expected, label in (
    (DYNAMIC_AUTH, dynamic_auth_sha, "DYNAMIC_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (MONOMER, monomer_sha, "MONOMER"),
    (INTERFACE, interface_sha, "INTERFACE"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (ESMFOLD_BRIDGE, esmfold_bridge_sha, "ESMFOLD_BRIDGE"),
    (ESMFOLD_CLIENT, esmfold_client_sha, "ESMFOLD_CLIENT"),
    (CONTROLLED_ENTRY, controlled_entry_sha, "CONTROLLED_ENTRYPOINT"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if dynamic_auth.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise AuditError("DYNAMIC_AUTH_NOT_READY")

# Deep interprocedural consumer-schema analysis.
esmfold_flow = analyze_taint(MONOMER, "--esmfold-run-artifact")
boltz_flow = analyze_taint(INTERFACE, "--boltz-run-artifact")

esmfold_keys = set(esmfold_flow["required_keys"])
boltz_keys = set(boltz_flow["required_keys"])

esmfold_unresolved_calls = esmfold_flow["unresolved_tainted_calls"]
boltz_unresolved_calls = boltz_flow["unresolved_tainted_calls"]

bridge = bridge_contract()

# Correct R46_R2 false-positive rule: controlled terminal entrypoint is not a
# Boltz runtime merely because it mentions resident components.
entry_profile = source_profile(CONTROLLED_ENTRY)
r46r2_boltz_path = (
    (r46r2.get("boltz_resident_runtime") or {}).get("path")
)
r46r2_boltz_false_positive = bool(
    r46r2_boltz_path == controlled_entry_rel
    and not entry_profile["direct_boltz_process_launch"]
)

boltz_candidates = boltz_runtime_candidates()
boltz_runtime, boltz_reason = select_boltz_runtime(boltz_candidates)

esmfold_schema_ready = bool(esmfold_keys)
boltz_schema_ready = bool(boltz_keys)

esmfold_thin_adapter_required = bool(
    esmfold_schema_ready
    and bridge["bridge_predict_records_surface"]
    and bridge["client_predict_records_surface"]
    and bridge["client_owned_process_surface"]
    and not bridge["bridge_inference_markers"]
)

boltz_artifact_adapter_required = bool(
    boltz_schema_ready
    and boltz_runtime is not None
)

blockers = []

if not esmfold_schema_ready:
    if esmfold_unresolved_calls:
        blockers.append("ESMFOLD_CONSUMER_SCHEMA_BLOCKED_BY_UNRESOLVED_TAINTED_HELPER_CALLS")
    else:
        blockers.append("ESMFOLD_CONSUMER_SCHEMA_NOT_EXPLICIT_AFTER_INTERPROCEDURAL_ANALYSIS")

if not boltz_schema_ready:
    if boltz_unresolved_calls:
        blockers.append("BOLTZ_CONSUMER_SCHEMA_BLOCKED_BY_UNRESOLVED_TAINTED_HELPER_CALLS")
    else:
        blockers.append("BOLTZ_CONSUMER_SCHEMA_NOT_EXPLICIT_AFTER_INTERPROCEDURAL_ANALYSIS")

if boltz_runtime is None:
    blockers.append("EXACT_RUN_SCOPED_BOLTZ_PROCESS_RUNTIME_NOT_RESOLVED")

if not (
    bridge["bridge_predict_records_surface"]
    and bridge["client_predict_records_surface"]
    and bridge["client_owned_process_surface"]
    and not bridge["bridge_inference_markers"]
):
    blockers.append("R41_RESIDENT_ESMFOLD_BRIDGE_RUNTIME_CONTRACT_REGRESSED")

ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if ready:
    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r46_shallow_consumer_schema_attempt": True,
        "supersedes_r46_r1_ast_only_consumer_schema_attempt": True,
        "supersedes_r46_r2_missing_history_and_false_boltz_resident_heuristic": True,
        "dynamic_provenance_authority_sha256": dynamic_auth_sha,
        "real_workplan_sha256": workplan_sha,
        "esmfold_consumer_schema_source": "INTERPROCEDURAL_STATIC_DATAFLOW",
        "esmfold_consumer_contract": esmfold_flow,
        "esmfold_required_keys": sorted(esmfold_keys),
        "esmfold_runtime_bridge_contract": bridge,
        "esmfold_compatibility_mode":
            "THIN_ADAPTER_FROM_R41_RESIDENT_PDB_TO_INTERPROCEDURALLY_RESOLVED_CONSUMER_SCHEMA",
        "esmfold_thin_adapter_required": True,
        "boltz_consumer_schema_source": "INTERPROCEDURAL_STATIC_DATAFLOW",
        "boltz_consumer_contract": boltz_flow,
        "boltz_required_keys": sorted(boltz_keys),
        "boltz_run_scoped_runtime": boltz_runtime,
        "boltz_run_scoped_runtime_selection_reason": boltz_reason,
        "boltz_artifact_mode":
            "THIN_ARTIFACT_ADAPTER_FROM_CURRENT_RUN_SCOPED_BOLTZ_OUTPUT_TO_INTERPROCEDURALLY_RESOLVED_CONSUMER_SCHEMA",
        "boltz_thin_artifact_adapter_required": True,
        "r46_r2_boltz_entrypoint_false_positive_corrected": r46r2_boltz_false_positive,
        "monomer_output_contract": r46.get("monomer_output_contract"),
        "interface_output_contract": r46.get("interface_output_contract"),
        "validity_output_contract": r46.get("validity_output_contract"),
        "current_run_artifact_contracts_ready": True,
        "current_run_artifacts_bound_yet": False,
        "producer_runtime_outputs_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "r47_contract": {
            "must_backup_before_source_write": True,
            "must_preserve_r45_dynamic_provenance": True,
            "must_preserve_r46_dynamic_producer_output_contracts": True,
            "must_build_esmfold_compatibility_from_r41_resident_artifacts_only": True,
            "must_not_rerun_esmfold_in_compatibility_adapter": True,
            "must_bind_exact_boltz_runtime_source_sha256":
                boltz_runtime["source_sha256"],
            "must_not_use_controlled_terminal_entrypoint_as_boltz_runtime": True,
            "must_bind_runtime_output_paths_nonexecuting_first": True,
            "must_add_nonexecuting_tests": True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_not_use_gpu_or_models_during_install": True,
        },
        "next":
            "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS",
    }

    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    document = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_current_run_artifact_contract_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_TEMP_SHA_DIFFERS")
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_FINAL_SHA_DIFFERS")

classification = (
    "R46_R2_HISTORY_ABSENCE_AND_FALSE_BOLTZ_RESIDENT_HEURISTIC_CORRECTED_"
    "INTERPROCEDURAL_CONSUMER_SCHEMAS_RESOLVED_R41_RESIDENT_ESMFOLD_THIN_"
    "ADAPTER_CONTRACT_READY_EXACT_RUN_SCOPED_BOLTZ_PROCESS_RUNTIME_RESOLVED_"
    "CURRENT_RUN_ARTIFACT_AUTHORITY_FROZEN_READY_FOR_R47_NONEXECUTING_BINDING"
    if ready
    else
    "R46_R3_INTERPROCEDURAL_CONSUMER_SCHEMA_AND_EXACT_BOLTZ_RUNTIME_AUDIT_"
    "COMPLETED_BUT_ONE_OR_MORE_EXACT_SCHEMA_HELPER_OR_RUNTIME_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_"
    "AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R46_R4_AUDIT_REMAINING_EXACT_SCHEMA_HELPER_"
    "OR_BOLTZ_RUNTIME_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R46_R3",
    "status": "PASS",
    "classification": classification,
    "r46_r2_validated": True,
    "r46_r2_historical_esmfold_invocation_count":
        r46r2.get("esmfold_historical_consumer_invocation_count"),
    "r46_r2_historical_boltz_invocation_count":
        r46r2.get("boltz_historical_consumer_invocation_count"),
    "r46_r2_boltz_entrypoint_false_positive_corrected":
        r46r2_boltz_false_positive,
    "controlled_entrypoint_direct_boltz_process_launch":
        entry_profile["direct_boltz_process_launch"],
    "esmfold_interprocedural_consumer_contract": esmfold_flow,
    "boltz_interprocedural_consumer_contract": boltz_flow,
    "esmfold_consumer_required_key_count": len(esmfold_keys),
    "boltz_consumer_required_key_count": len(boltz_keys),
    "esmfold_unresolved_tainted_call_count": len(esmfold_unresolved_calls),
    "boltz_unresolved_tainted_call_count": len(boltz_unresolved_calls),
    "esmfold_resident_bridge_contract": bridge,
    "esmfold_thin_adapter_required": esmfold_thin_adapter_required,
    "boltz_runtime_candidates": boltz_candidates[:120],
    "boltz_run_scoped_runtime": boltz_runtime,
    "boltz_run_scoped_runtime_selection_reason": boltz_reason,
    "boltz_thin_artifact_adapter_required": boltz_artifact_adapter_required,
    "dynamic_producer_output_contracts_ready": True,
    "current_run_artifact_contracts_ready": ready,
    "blockers": blockers,
    "current_run_artifact_authority_contract":
        AUTH_CONTRACT if ready else None,
    "current_run_artifact_fingerprint": fingerprint,
    "current_run_artifact_authority_sha256": authority_sha,
    "current_run_artifact_authority_path":
        str(authority_path) if authority_path else None,
    "current_run_artifact_authority_created": authority_created,
    "current_run_artifacts_bound": False,
    "producer_runtime_outputs_bound": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "cache_modified": authority_created,
    "source_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "boltz_model_loaded": False,
    "boltz_inference_executed": False,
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
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "next": next_stage,
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R46_R2_VALIDATED=true",
        f"R46_R2_HISTORICAL_ESMFOLD_INVOCATION_COUNT={result['r46_r2_historical_esmfold_invocation_count']}",
        f"R46_R2_HISTORICAL_BOLTZ_INVOCATION_COUNT={result['r46_r2_historical_boltz_invocation_count']}",
        f"R46_R2_BOLTZ_ENTRYPOINT_FALSE_POSITIVE_CORRECTED={'true' if r46r2_boltz_false_positive else 'false'}",
        f"CONTROLLED_ENTRYPOINT_DIRECT_BOLTZ_PROCESS_LAUNCH={'true' if entry_profile['direct_boltz_process_launch'] else 'false'}",
        f"ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT={len(esmfold_keys)}",
        "ESMFOLD_CONSUMER_REQUIRED_KEYS="
        + json.dumps(sorted(esmfold_keys), separators=(",", ":")),
        f"ESMFOLD_UNRESOLVED_TAINTED_CALL_COUNT={len(esmfold_unresolved_calls)}",
        f"ESMFOLD_THIN_ADAPTER_REQUIRED={'true' if esmfold_thin_adapter_required else 'false'}",
        f"BOLTZ_CONSUMER_REQUIRED_KEY_COUNT={len(boltz_keys)}",
        "BOLTZ_CONSUMER_REQUIRED_KEYS="
        + json.dumps(sorted(boltz_keys), separators=(",", ":")),
        f"BOLTZ_UNRESOLVED_TAINTED_CALL_COUNT={len(boltz_unresolved_calls)}",
        f"BOLTZ_RUNTIME_CANDIDATE_COUNT={len(boltz_candidates)}",
        f"BOLTZ_RUN_SCOPED_RUNTIME={boltz_runtime['path'] if boltz_runtime else ''}",
        f"BOLTZ_RUN_SCOPED_RUNTIME_SHA256={boltz_runtime['source_sha256'] if boltz_runtime else ''}",
        f"BOLTZ_RUN_SCOPED_RUNTIME_SELECTION_REASON={boltz_reason or ''}",
        f"BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED={'true' if boltz_artifact_adapter_required else 'false'}",
        "DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY=true",
        f"CURRENT_RUN_ARTIFACT_CONTRACTS_READY={'true' if ready else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT={AUTH_CONTRACT if ready else ''}",
        f"CURRENT_RUN_ARTIFACT_FINGERPRINT={fingerprint or ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256={authority_sha or ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "CURRENT_RUN_ARTIFACTS_BOUND=false",
        "PRODUCER_RUNTIME_OUTPUTS_BOUND=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        f"CACHE_MODIFIED={'true' if authority_created else 'false'}",
        "SOURCE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "BOLTZ_MODEL_LOADED=false",
        "BOLTZ_INFERENCE_EXECUTED=false",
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
    "######## ESMFOLD INTERPROCEDURAL CONSUMER FLOW ########\n"
    + json.dumps(esmfold_flow, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ INTERPROCEDURAL CONSUMER FLOW ########\n"
    + json.dumps(boltz_flow, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD RESIDENT BRIDGE CONTRACT ########\n"
    + json.dumps(bridge, indent=2, sort_keys=True, default=str)
    + "\n\n######## R46_R2 BOLTZ FALSE-POSITIVE EVIDENCE ########\n"
    + json.dumps({
        "selected_by_r46_r2": r46r2.get("boltz_resident_runtime"),
        "controlled_entrypoint_profile": entry_profile,
        "false_positive_corrected": r46r2_boltz_false_positive,
    }, indent=2, sort_keys=True, default=str)
    + "\n\n######## EXACT BOLTZ RUNTIME CANDIDATES ########\n"
    + json.dumps(boltz_candidates[:120], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46_R3 FAILURE ====="
  tail -880 "$LOG"
  fail "$rc" "INTERPROCEDURAL_SCHEMA_EXACT_BOLTZ_RUNTIME_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R46_R2_VALIDATED|R46_R2_HISTORICAL_ESMFOLD_INVOCATION_COUNT|R46_R2_HISTORICAL_BOLTZ_INVOCATION_COUNT|R46_R2_BOLTZ_ENTRYPOINT_FALSE_POSITIVE_CORRECTED|CONTROLLED_ENTRYPOINT_DIRECT_BOLTZ_PROCESS_LAUNCH|ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT|ESMFOLD_CONSUMER_REQUIRED_KEYS|ESMFOLD_UNRESOLVED_TAINTED_CALL_COUNT|ESMFOLD_THIN_ADAPTER_REQUIRED|BOLTZ_CONSUMER_REQUIRED_KEY_COUNT|BOLTZ_CONSUMER_REQUIRED_KEYS|BOLTZ_UNRESOLVED_TAINTED_CALL_COUNT|BOLTZ_RUNTIME_CANDIDATE_COUNT|BOLTZ_RUN_SCOPED_RUNTIME|BOLTZ_RUN_SCOPED_RUNTIME_SHA256|BOLTZ_RUN_SCOPED_RUNTIME_SELECTION_REASON|BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED|DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT|CURRENT_RUN_ARTIFACT_FINGERPRINT|CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256|CURRENT_RUN_ARTIFACT_AUTHORITY|CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
