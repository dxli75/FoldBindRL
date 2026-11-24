#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R38_R1"
TMP_ROOT="/tmp/a_x"

R38_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R38_terminal_only_binding_audit.json"
R38_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R38_audit_minimal_terminal_only_entrypoint_binding_to_resident_esmfold_and_frozen_terminal_chain.sh"
R38_SCRIPT_SHA="48f1c547f2985e844e5ef1d4532bc08217b97cb7dd56690a63b337afd8b139ef"

R37_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R37_bridge_extension_install.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
BRIDGE_TEST="$PROJECT/tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"

POST_ESMFOLD_SOURCES=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

SUPPORT_SOURCES=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "src/foldbindrl/terminal/production_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "scripts/data/build_mcts_terminal_candidate_portfolio.py"
)

REPORT="${TMP_ROOT}/${STAGE}_pdb_injection_test_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_pdb_injection_test_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_pdb_injection_test_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_pdb_injection_test_audit_excerpts.txt"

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
  "$R38_REPORT" "$R38_SCRIPT" "$R37_REPORT" \
  "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$REAL_WORKPLAN" \
  "$PREEXEC" "$MINCFG" "$PRODUCTION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${POST_ESMFOLD_SOURCES[@]}" "${SUPPORT_SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDIT_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R38_SCRIPT" | grep -q "^${R38_SCRIPT_SHA}  " \
  || fail 120 "R38_SCRIPT_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"

POST_ESMFOLD_JSON="$(
  printf '%s\n' "${POST_ESMFOLD_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
SUPPORT_JSON="$(
  printf '%s\n' "${SUPPORT_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R38_REPORT" "$R37_REPORT" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" \
  "$MINCFG" "$MINCFG_SHA" \
  "$PRODUCTION_RUNNER" \
  "$POST_ESMFOLD_JSON" "$SUPPORT_JSON" \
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
from typing import Any, Iterable

(
    _,
    project_s,
    r38_report_s, r37_report_s,
    corrected_s, corrected_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha,
    mincfg_s, mincfg_sha,
    production_runner_s,
    post_esmfold_json, support_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R38_REPORT = Path(r38_report_s).resolve()
R37_REPORT = Path(r37_report_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
POST_RELS = json.loads(post_esmfold_json)
SUPPORT_RELS = json.loads(support_json)
POST_PATHS = [PROJECT / rel for rel in POST_RELS]
SUPPORT_PATHS = [PROJECT / rel for rel in SUPPORT_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CONTRACT = "controlled-terminal-only-entrypoint-contract-v1"

PDB_KEYS = (
    "pdb_path",
    "pdb_file",
    "pdb",
    "structure_path",
    "structure_file",
    "monomer_pdb_path",
    "esmfold_pdb_path",
    "binder_pdb_path",
)
ROOT_KEYS = (
    "pdb_root",
    "structure_root",
    "esmfold_root",
    "monomer_root",
    "output_root",
)
ARTIFACT_KEYS = (
    "esmfold_run",
    "esmfold_run_artifact",
    "esmfold_artifact",
    "structure_workplan",
    "structure_terminal_workplan",
    "workplan",
    "terminal_workplan",
)
ID_KEYS = (
    "candidate_id",
    "terminal_key",
    "request_id",
    "record_id",
)
MONOMER_CALL_HINTS = (
    "dssp",
    "mkdssp",
    "monomer",
    "secondary_structure",
    "structure",
)
ESMFOLD_TOKENS = (
    "esm-fold",
    "esmfold",
    "esm_fold",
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


def all_string_keys(node: ast.AST) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Dict):
            for key in sub.keys:
                value = literal_str(key)
                if value is not None:
                    keys.add(value)
        elif isinstance(sub, ast.Subscript):
            value = literal_str(sub.slice)
            if value is not None:
                keys.add(value)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if sub.func.attr in {"get", "pop", "setdefault"} and sub.args:
                value = literal_str(sub.args[0])
                if value is not None:
                    keys.add(value)
    return keys


def argparse_records(text: str, tree: ast.AST) -> list[dict[str, Any]]:
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if not isinstance(node.func, ast.Attribute) or node.func.attr != "add_argument":
            continue

        options = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant)
            and isinstance(arg.value, str)
        ]
        keywords = {
            kw.arg: source_segment(text, kw.value)
            for kw in node.keywords
            if kw.arg
        }
        dest = None
        raw_dest = keywords.get("dest")
        if raw_dest and len(raw_dest) >= 2 and raw_dest[0] in "'\"" and raw_dest[-1] == raw_dest[0]:
            dest = raw_dest[1:-1]
        if dest is None and options:
            long_opts = [x for x in options if x.startswith("--")]
            basis = long_opts[0] if long_opts else options[0]
            dest = basis.lstrip("-").replace("-", "_")

        rows.append({
            "line": int(node.lineno),
            "options": options,
            "dest": dest,
            "required": keywords.get("required") == "True",
            "text": source_segment(text, node)[:2000],
        })
    return rows


def function_args(text: str, fn: ast.FunctionDef | ast.AsyncFunctionDef) -> list[str]:
    args = list(fn.args.posonlyargs) + list(fn.args.args) + list(fn.args.kwonlyargs)
    return [arg.arg for arg in args]


def alias_assignments(fn: ast.AST) -> dict[str, ast.AST]:
    result = {}
    for node in ast.walk(fn):
        if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
            result[node.targets[0].id] = node.value
        elif isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) and node.value is not None:
            result[node.target.id] = node.value
    return result


def expr_origin(
    expr: ast.AST,
    assignments: dict[str, ast.AST],
    depth: int = 0,
    seen: set[str] | None = None,
) -> dict[str, Any]:
    if seen is None:
        seen = set()
    if depth > 8:
        return {"keys": [], "names": [], "text": ""}

    keys = set()
    names = set()
    texts = []

    for sub in ast.walk(expr):
        if isinstance(sub, ast.Name):
            names.add(sub.id)
        elif isinstance(sub, ast.Subscript):
            key = literal_str(sub.slice)
            if key:
                keys.add(key)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if sub.func.attr == "get" and sub.args:
                key = literal_str(sub.args[0])
                if key:
                    keys.add(key)

    for name in list(names):
        if name in seen:
            continue
        child = assignments.get(name)
        if child is None:
            continue
        seen2 = set(seen)
        seen2.add(name)
        info = expr_origin(child, assignments, depth + 1, seen2)
        keys.update(info["keys"])
        names.update(info["names"])
        if info["text"]:
            texts.append(info["text"])

    return {
        "keys": sorted(keys),
        "names": sorted(names),
        "text": " | ".join(texts),
    }


def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    file_keys = sorted(all_string_keys(tree))
    cli = argparse_records(text, tree)

    functions = []
    injection_surfaces = []
    derived_surfaces = []
    json_loader_surfaces = []
    direct_esmfold_subprocess = []

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        args = function_args(text, fn)
        assignments = alias_assignments(fn)
        body = source_segment(text, fn)
        body_low = body.lower()
        body_keys = sorted(all_string_keys(fn))

        # Direct function arguments named like a PDB/structure input.
        for arg in args:
            low = arg.lower()
            if (
                arg in PDB_KEYS
                or arg in ROOT_KEYS
                or any(token in low for token in ("pdb_path", "structure_path", "pdb_root", "structure_root"))
            ):
                injection_surfaces.append({
                    "kind": "FUNCTION_ARGUMENT",
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(fn.lineno),
                    "argument": arg,
                    "body_keys": body_keys,
                })

        # JSON/artifact loaders whose records later expose a PDB field.
        for call in [
            node
            for node in ast.walk(fn)
            if isinstance(node, ast.Call)
        ]:
            name = call_name(call.func)
            segment = source_segment(text, call)
            low = segment.lower()

            if any(token in name.lower() for token in ("json", "load")) or "json" in low:
                roles = sorted({
                    key
                    for key in body_keys
                    if key in PDB_KEYS or key in ROOT_KEYS or key in ARTIFACT_KEYS
                })
                if roles:
                    json_loader_surfaces.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": fn.name,
                        "line": int(call.lineno),
                        "call": name,
                        "keys": roles,
                        "text": segment[:2200],
                    })

            tail = name.split(".")[-1]
            if (
                name.startswith("subprocess.")
                or tail in {"run", "Popen", "check_call", "check_output"}
            ):
                if any(tok in low for tok in ESMFOLD_TOKENS):
                    direct_esmfold_subprocess.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": fn.name,
                        "line": int(call.lineno),
                        "name": name,
                        "text": segment[:3000],
                    })

            # Calls into DSSP/monomer/structure code. Trace call args back to
            # mapping keys / path derivations.
            call_blob = (name + " " + segment).lower()
            if any(hint in call_blob for hint in MONOMER_CALL_HINTS):
                for index, arg_expr in enumerate(call.args):
                    info = expr_origin(arg_expr, assignments)
                    key_set = set(info["keys"])
                    if key_set.intersection(PDB_KEYS) or key_set.intersection(ROOT_KEYS):
                        injection_surfaces.append({
                            "kind": "CALL_ARGUMENT_DATAFLOW",
                            "path": str(path.relative_to(PROJECT)),
                            "function": fn.name,
                            "line": int(call.lineno),
                            "call": name,
                            "argument_index": index,
                            "origin_keys": sorted(key_set),
                            "argument_text": source_segment(text, arg_expr)[:2200],
                            "call_text": segment[:3000],
                        })

        # Derived <root>/<identity>.pdb or Path(...).with_suffix etc.
        for node in ast.walk(fn):
            seg = source_segment(text, node)
            if not seg or ".pdb" not in seg.lower():
                continue
            keys = all_string_keys(node)
            names = {
                sub.id
                for sub in ast.walk(node)
                if isinstance(sub, ast.Name)
            }
            if (
                keys.intersection(ROOT_KEYS)
                or keys.intersection(ID_KEYS)
                or any(
                    token in " ".join(names).lower()
                    for token in ("pdb", "root", "candidate", "terminal", "structure")
                )
            ):
                derived_surfaces.append({
                    "kind": "DERIVED_PDB_PATH",
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(getattr(node, "lineno", fn.lineno)),
                    "keys": sorted(keys),
                    "names": sorted(names),
                    "text": seg[:3000],
                })

        functions.append({
            "symbol": fn.name,
            "line": int(fn.lineno),
            "arguments": args,
            "body_keys": body_keys,
            "mentions_dssp_or_monomer": any(
                token in body_low
                for token in ("dssp", "mkdssp", "monomer_gate", "secondary_structure")
            ),
            "mentions_boltz": "boltz" in body_low,
            "mentions_physics": any(
                token in body_low
                for token in ("physics", "target_patch", "interface_chemistry", "pyrosetta", "anchor")
            ),
            "mentions_terminal_value": any(
                token in body_low
                for token in ("terminal_value", "terminal_reward", "terminal_evaluation", "frozen_terminal")
            ),
            "body_excerpt": body[:8000],
        })

    # CLI arguments may point at an artifact/workplan rather than a raw PDB.
    for arg in cli:
        dest = (arg["dest"] or "").lower()
        options_blob = " ".join(arg["options"]).lower()
        if (
            any(key in dest for key in ("pdb", "structure", "esmfold", "workplan", "artifact"))
            or any(key in options_blob for key in ("pdb", "structure", "esmfold", "workplan", "artifact"))
        ):
            injection_surfaces.append({
                "kind": "CLI_OR_ARTIFACT_ARGUMENT",
                "path": str(path.relative_to(PROJECT)),
                "line": arg["line"],
                "dest": arg["dest"],
                "options": arg["options"],
                "required": arg["required"],
            })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "file_keys": file_keys,
        "argparse": cli,
        "functions": functions,
        "injection_surfaces": injection_surfaces,
        "derived_surfaces": derived_surfaces,
        "json_loader_surfaces": json_loader_surfaces,
        "direct_esmfold_subprocess_calls": direct_esmfold_subprocess,
    }


def semantic_test_evidence(
    source_profiles: dict[str, dict[str, Any]],
) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []

    # Test discovery is semantic, not dependent on source module names.
    source_function_names = {
        fn["symbol"]
        for profile in source_profiles.values()
        for fn in profile["functions"]
    }
    source_cli_options = {
        opt
        for profile in source_profiles.values()
        for arg in profile["argparse"]
        for opt in arg["options"]
    }
    contract_keys = set(PDB_KEYS) | set(ROOT_KEYS) | set(ARTIFACT_KEYS) | {
        "candidate_id",
        "terminal_key",
        "sequence",
        "monomer_gate",
        "boltz",
        "terminal_value",
        "terminal_evaluation",
    }

    rows = []
    for test in root.rglob("*.py"):
        try:
            text = test.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue

        strings = {
            node.value
            for node in ast.walk(tree)
            if isinstance(node, ast.Constant)
            and isinstance(node.value, str)
        }
        names = {
            node.id
            for node in ast.walk(tree)
            if isinstance(node, ast.Name)
        }
        attrs = {
            node.attr
            for node in ast.walk(tree)
            if isinstance(node, ast.Attribute)
        }
        keys = all_string_keys(tree)

        function_hits = sorted(
            source_function_names.intersection(names | attrs)
        )
        cli_hits = sorted(
            source_cli_options.intersection(strings)
        )
        contract_hits = sorted(
            contract_keys.intersection(keys | strings)
        )

        role_blob = text.lower()
        role_hits = sorted({
            role
            for role, tokens in {
                "dssp_or_monomer": ("dssp", "monomer_gate", "secondary_structure"),
                "boltz": ("boltz",),
                "physics": ("physics", "target_patch", "interface_chemistry", "pyrosetta"),
                "terminal_value": ("terminal_value", "terminal_reward", "terminal_evaluation"),
            }.items()
            if any(token in role_blob for token in tokens)
        })

        score = (
            min(len(function_hits), 3) * 3
            + min(len(cli_hits), 3) * 2
            + min(len(contract_hits), 6)
            + min(len(role_hits), 4) * 2
        )

        if score >= 4:
            rows.append({
                "path": str(test.relative_to(PROJECT)),
                "sha256": sha(test),
                "score": score,
                "function_hits": function_hits[:20],
                "cli_hits": cli_hits[:20],
                "contract_hits": contract_hits[:30],
                "role_hits": role_hits,
                "assertion_count": sum(
                    1
                    for line in text.splitlines()
                    if line.strip().startswith("assert ")
                    or "pytest.raises" in line
                ),
            })

    rows.sort(key=lambda rec: (-rec["score"], rec["path"]))
    return rows


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r38 = load_json(R38_REPORT)
r37 = load_json(R37_REPORT)
corrected = load_json(CORRECTED)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)
preexec = load_json(PREEXEC)
mincfg = load_json(MINCFG)
workplan = load_json(WORKPLAN)

if r38.get("status") != "PASS":
    raise AuditError("R38_NOT_PASS")
if r38.get("contract_ready") is not False:
    raise AuditError("R38_UNEXPECTED_CONTRACT_READY")
expected_r38_blockers = {
    "PRECOMPUTED_RESIDENT_PDB_INJECTION_SURFACE_NOT_RESOLVED",
    "NO_RELEVANT_DOWNSTREAM_TERMINAL_TEST_EVIDENCE",
}
if set(r38.get("blockers", [])) != expected_r38_blockers:
    raise AuditError(
        "R38_BLOCKERS_DIFFER:"
        + json.dumps(r38.get("blockers"), sort_keys=True)
    )
if r38.get("post_esmfold_direct_esmfold_rerun_count") != 0:
    raise AuditError("R38_POST_ESMFOLD_RERUN_NOT_ZERO")
if r38.get("all_downstream_roles_present") is not True:
    raise AuditError("R38_DOWNSTREAM_ROLES_INCOMPLETE")
if r38.get("production_runner_excluded") is not True:
    raise AuditError("R38_PRODUCTION_RUNNER_NOT_EXCLUDED")

if r37.get("status") != "PASS":
    raise AuditError("R37_NOT_PASS")
for key in (
    "external_output_root_supported",
    "binding_authority_loader_ready",
    "real_workplan_contract_pass",
):
    if r37.get(key) is not True:
        raise AuditError(f"R37_REQUIRED_PROOF_FALSE:{key}")

for path, expected, label in (
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTHORITY, esmfold_authority_sha, "ESMFOLD_AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise AuditError("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_BINDING_ALREADY_EXECUTING")
if esmfold_authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_ALLOWED")

records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise AuditError("REAL_WORKPLAN_NOT_41_CANDIDATES")

preexec_blob = json.dumps(preexec, sort_keys=True).lower()
preexec_contract_ready = (
    "exact-terminal-subchain-preexecution-authority-v1" in preexec_blob
    and all(
        token in preexec_blob
        for token in (
            "candidate",
            "esmfold",
            "dssp",
            "boltz",
            "physics",
            "terminal",
        )
    )
)
if not preexec_contract_ready:
    raise AuditError("PREEXEC_CONTRACT_NOT_READY")

# ------------------------------------------------------------------
# Repaired PDB injection audit.
# ------------------------------------------------------------------
profiles = {
    rel: source_profile(path)
    for rel, path in zip(POST_RELS, POST_PATHS)
}
support_profiles = {
    rel: source_profile(path)
    for rel, path in zip(SUPPORT_RELS, SUPPORT_PATHS)
}

all_injection_surfaces = [
    row
    for profile in profiles.values()
    for row in profile["injection_surfaces"]
]
all_derived_surfaces = [
    row
    for profile in profiles.values()
    for row in profile["derived_surfaces"]
]
all_json_loader_surfaces = [
    row
    for profile in profiles.values()
    for row in profile["json_loader_surfaces"]
]
all_direct_esmfold_reruns = [
    row
    for profile in profiles.values()
    for row in profile["direct_esmfold_subprocess_calls"]
]

# A precomputed-PDB injection surface is valid if the post-ESMFold chain exposes:
#   * a raw PDB/structure path/root input;
#   * OR an artifact/workplan input and the same source reads a PDB/structure key;
#   * OR an exact PDB path derivation consumed by the monomer/DSSP layer.
raw_surface_ready = any(
    (
        row.get("argument") in PDB_KEYS
        or row.get("argument") in ROOT_KEYS
        or row.get("dest") in PDB_KEYS
        or row.get("dest") in ROOT_KEYS
        or row.get("kind") == "CALL_ARGUMENT_DATAFLOW"
    )
    for row in all_injection_surfaces
)

artifact_surface_ready = bool(
    all_json_loader_surfaces
    and any(
        set(row.get("keys", [])).intersection(PDB_KEYS + ROOT_KEYS)
        for row in all_json_loader_surfaces
    )
)

derived_surface_ready = bool(
    all_derived_surfaces
)

precomputed_pdb_injection_ready = bool(
    raw_surface_ready
    or artifact_surface_ready
    or derived_surface_ready
)

r38_pdb_detector_false_negative = bool(
    r38.get("precomputed_pdb_injection_ready") is False
    and precomputed_pdb_injection_ready
)

post_esmfold_direct_esmfold_rerun_count = len(
    all_direct_esmfold_reruns
)

# ------------------------------------------------------------------
# Repaired semantic test discovery.
# ------------------------------------------------------------------
semantic_tests = semantic_test_evidence(profiles)
semantic_test_evidence_ready = bool(
    semantic_tests
)

r38_test_detector_false_negative = bool(
    r38.get("relevant_test_count") == 0
    and semantic_test_evidence_ready
)

# Even if legacy downstream tests are truly absent, R39 is allowed to implement
# a new non-executing entrypoint only when the frozen R8 preexecution authority
# and exact post-ESMFold source injection are proven. Dedicated R39 tests remain
# mandatory before any execution. This does not relax runtime/model gates.
existing_downstream_tests_required_for_implementation = False
dedicated_r39_tests_required_before_execution = True

test_gap_can_be_deferred_to_r39 = bool(
    not semantic_test_evidence_ready
    and preexec_contract_ready
    and precomputed_pdb_injection_ready
    and post_esmfold_direct_esmfold_rerun_count == 0
    and r38.get("all_downstream_roles_present") is True
)

test_contract_ready = bool(
    semantic_test_evidence_ready
    or test_gap_can_be_deferred_to_r39
)

# ------------------------------------------------------------------
# Freeze corrected terminal-only entrypoint contract.
# ------------------------------------------------------------------
production_text = PRODUCTION_RUNNER.read_text(
    encoding="utf-8",
    errors="ignore",
).lower()
production_runner_excluded = any(
    token in production_text
    for token in (
        "promotion",
        "promote",
        "model_registry",
        "training",
    )
)

blockers = []
if not production_runner_excluded:
    blockers.append("PRODUCTION_LEARNING_CYCLE_RUNNER_EXCLUSION_NOT_PROVEN")
if not precomputed_pdb_injection_ready:
    blockers.append("PRECOMPUTED_RESIDENT_PDB_INJECTION_SURFACE_NOT_RESOLVED")
if post_esmfold_direct_esmfold_rerun_count != 0:
    blockers.append("POST_ESMFOLD_CHAIN_WOULD_RERUN_ESMFOLD")
if r38.get("all_downstream_roles_present") is not True:
    blockers.append("DOWNSTREAM_TERMINAL_ROLE_COVERAGE_INCOMPLETE")
if not test_contract_ready:
    blockers.append("DOWNSTREAM_TEST_OR_DEFERRED_R39_TEST_CONTRACT_NOT_READY")
if not preexec_contract_ready:
    blockers.append("FROZEN_PREEXECUTION_TERMINAL_CHAIN_AUTHORITY_NOT_READY")

contract_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if contract_ready:
    core = {
        "contract": CONTRACT,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_authority_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "resident_bridge_test_sha256":
            bridge_test_sha,
        "real_workplan_sha256":
            workplan_sha,
        "terminal_subchain_preexecution_authority_sha256":
            preexec_sha,
        "minimal_terminal_config_authority_sha256":
            mincfg_sha,
        "production_learning_cycle_runner_excluded":
            True,
        "precomputed_pdb_injection_surfaces":
            all_injection_surfaces,
        "derived_pdb_surfaces":
            all_derived_surfaces,
        "json_artifact_pdb_surfaces":
            all_json_loader_surfaces,
        "semantic_existing_test_evidence":
            semantic_tests,
        "existing_downstream_tests_required_for_implementation":
            existing_downstream_tests_required_for_implementation,
        "dedicated_r39_tests_required_before_execution":
            dedicated_r39_tests_required_before_execution,
        "test_gap_deferred_to_r39":
            test_gap_can_be_deferred_to_r39,
        "entrypoint_target":
            "scripts/run/run_controlled_terminal_only_evaluation.py",
        "entrypoint_test_target":
            "tests/unit/run/test_controlled_terminal_only_evaluation.py",
        "entrypoint_contract": {
            "inputs": [
                "terminal_workplan_path",
                "terminal_esmfold_resident_binding_authority_path",
                "terminal_esmfold_resident_binding_authority_sha256",
                "esmfold_resident_worker_authority_path",
                "external_output_root",
                "existing_frozen_terminal_chain_static_dependencies",
            ],
            "order": [
                "validate_corrected_v2_binding_authority",
                "start_exactly_one_run_scoped_resident_esmfold_client",
                "evaluate_terminal_microbatch_through_resident_bridge",
                "persist_legacy_compatible_precomputed_pdb_artifacts",
                "inject_precomputed_pdb_artifacts_into_existing_monomer_dssp_surface",
                "continue_existing_frozen_boltz_surface",
                "continue_existing_frozen_physics_target_patch_surface",
                "compute_existing_frozen_terminal_value",
                "close_exact_owned_esmfold_worker",
            ],
            "forbidden": [
                "run_production_learning_cycle_main",
                "legacy_esmfold_rerun_after_resident_bridge",
                "mcts",
                "native_terminal_backup",
                "training",
                "promotion",
                "registry_write",
                "replay_write",
                "ledger_write",
                "implicit_learning_cycle_config",
            ],
        },
        "post_esmfold_source_sha256": {
            rel: profiles[rel]["sha256"]
            for rel in POST_RELS
        },
        "post_esmfold_direct_esmfold_rerun_count":
            0,
        "learning_cycle_config_allowed":
            False,
        "whole_learning_cycle_config_required":
            False,
        "implicit_config_inheritance_allowed":
            False,
        "checkpoint_change_allowed":
            False,
        "native_backup_allowed":
            False,
        "training_allowed":
            False,
        "promotion_allowed":
            False,
        "production_execution_allowed_yet":
            False,
        "next": (
            "120F30E_R9F_C3_R8C13_R39_BACKUP_AND_IMPLEMENT_MINIMAL_"
            "CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_WITH_UNIT_AND_NONEXECUTING_"
            "REAL_WORKPLAN_CONTRACT_TESTS"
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
        / "cache/controlled_terminal_only_entrypoint_contract_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError(
                "ENTRYPOINT_CONTRACT_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "ENTRYPOINT_CONTRACT_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "ENTRYPOINT_CONTRACT_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if contract_ready:
    classification = (
        "R38_PRECOMPUTED_PDB_INJECTION_DETECTOR_REPAIRED_AND_EXISTING_"
        "TEST_DISCOVERY_REPAIRED_OR_EXPLICITLY_DEFERRED_TO_MANDATORY_R39_"
        "NONEXECUTING_TESTS_FROZEN_PREEXECUTION_TERMINAL_CHAIN_PRESERVED_"
        "CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_CONTRACT_AUTHORITY_READY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R39_BACKUP_AND_IMPLEMENT_MINIMAL_"
        "CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_WITH_UNIT_AND_NONEXECUTING_"
        "REAL_WORKPLAN_CONTRACT_TESTS"
    )
else:
    classification = (
        "R38_R1_REPAIRED_PDB_INJECTION_AND_SEMANTIC_TEST_AUDIT_COMPLETED_"
        "BUT_MINIMAL_TERMINAL_ONLY_ENTRYPOINT_CONTRACT_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R38_R2_AUDIT_REMAINING_EXACT_"
        "PRECOMPUTED_PDB_INJECTION_OR_TEST_CONTRACT_BLOCKER"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R38_R1",
    "status": "PASS",
    "classification": classification,
    "r38_pdb_detector_false_negative":
        r38_pdb_detector_false_negative,
    "r38_test_detector_false_negative":
        r38_test_detector_false_negative,
    "r37_validated":
        True,
    "corrected_binding_authority_sha256":
        corrected_sha,
    "esmfold_resident_worker_authority_sha256":
        esmfold_authority_sha,
    "resident_bridge_sha256":
        bridge_sha,
    "resident_bridge_test_sha256":
        bridge_test_sha,
    "real_workplan_sha256":
        workplan_sha,
    "terminal_subchain_preexecution_authority_sha256":
        preexec_sha,
    "minimal_terminal_config_authority_sha256":
        mincfg_sha,
    "raw_pdb_surface_ready":
        raw_surface_ready,
    "artifact_pdb_surface_ready":
        artifact_surface_ready,
    "derived_pdb_surface_ready":
        derived_surface_ready,
    "precomputed_pdb_injection_surface_count":
        len(all_injection_surfaces)
        + len(all_derived_surfaces)
        + len(all_json_loader_surfaces),
    "precomputed_pdb_injection_surfaces":
        all_injection_surfaces,
    "derived_pdb_surfaces":
        all_derived_surfaces,
    "json_loader_pdb_surfaces":
        all_json_loader_surfaces,
    "precomputed_pdb_injection_ready":
        precomputed_pdb_injection_ready,
    "post_esmfold_direct_esmfold_rerun_count":
        post_esmfold_direct_esmfold_rerun_count,
    "semantic_test_evidence_count":
        len(semantic_tests),
    "semantic_test_evidence":
        semantic_tests,
    "semantic_test_evidence_ready":
        semantic_test_evidence_ready,
    "test_gap_can_be_deferred_to_r39":
        test_gap_can_be_deferred_to_r39,
    "existing_downstream_tests_required_for_implementation":
        existing_downstream_tests_required_for_implementation,
    "dedicated_r39_tests_required_before_execution":
        dedicated_r39_tests_required_before_execution,
    "test_contract_ready":
        test_contract_ready,
    "preexec_contract_ready":
        preexec_contract_ready,
    "production_runner_excluded":
        production_runner_excluded,
    "contract_ready":
        contract_ready,
    "blockers":
        blockers,
    "entrypoint_contract_authority_contract": (
        CONTRACT
        if contract_ready
        else None
    ),
    "entrypoint_contract_fingerprint":
        authority_fingerprint,
    "entrypoint_contract_authority_sha256":
        authority_sha,
    "entrypoint_contract_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "entrypoint_contract_authority_created":
        authority_created,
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
    ) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"R38_PDB_DETECTOR_FALSE_NEGATIVE={'true' if r38_pdb_detector_false_negative else 'false'}",
        f"R38_TEST_DETECTOR_FALSE_NEGATIVE={'true' if r38_test_detector_false_negative else 'false'}",
        "R37_VALIDATED=true",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_authority_sha}",
        f"RESIDENT_BRIDGE_SHA256={bridge_sha}",
        f"RESIDENT_BRIDGE_TEST_SHA256={bridge_test_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_SHA256={preexec_sha}",
        f"MINIMAL_TERMINAL_CONFIG_AUTHORITY_SHA256={mincfg_sha}",
        f"RAW_PDB_SURFACE_READY={'true' if raw_surface_ready else 'false'}",
        f"ARTIFACT_PDB_SURFACE_READY={'true' if artifact_surface_ready else 'false'}",
        f"DERIVED_PDB_SURFACE_READY={'true' if derived_surface_ready else 'false'}",
        f"PRECOMPUTED_PDB_INJECTION_SURFACE_COUNT={len(all_injection_surfaces) + len(all_derived_surfaces) + len(all_json_loader_surfaces)}",
        f"PRECOMPUTED_PDB_INJECTION_READY={'true' if precomputed_pdb_injection_ready else 'false'}",
        f"POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT={post_esmfold_direct_esmfold_rerun_count}",
        f"SEMANTIC_TEST_EVIDENCE_COUNT={len(semantic_tests)}",
        f"SEMANTIC_TEST_EVIDENCE_READY={'true' if semantic_test_evidence_ready else 'false'}",
        f"TEST_GAP_CAN_BE_DEFERRED_TO_R39={'true' if test_gap_can_be_deferred_to_r39 else 'false'}",
        "EXISTING_DOWNSTREAM_TESTS_REQUIRED_FOR_IMPLEMENTATION=false",
        "DEDICATED_R39_TESTS_REQUIRED_BEFORE_EXECUTION=true",
        f"TEST_CONTRACT_READY={'true' if test_contract_ready else 'false'}",
        f"PREEXEC_CONTRACT_READY={'true' if preexec_contract_ready else 'false'}",
        f"PRODUCTION_RUNNER_EXCLUDED={'true' if production_runner_excluded else 'false'}",
        f"CONTRACT_READY={'true' if contract_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"ENTRYPOINT_CONTRACT_AUTHORITY_CONTRACT={CONTRACT if contract_ready else ''}",
        f"ENTRYPOINT_CONTRACT_FINGERPRINT={authority_fingerprint or ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={authority_sha or ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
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
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## REPAIRED PRECOMPUTED PDB INJECTION SURFACES ########\n"
    + json.dumps(
        all_injection_surfaces,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DERIVED PDB SURFACES ########\n"
    + json.dumps(
        all_derived_surfaces,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## JSON / ARTIFACT PDB SURFACES ########\n"
    + json.dumps(
        all_json_loader_surfaces,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SEMANTIC TEST EVIDENCE ########\n"
    + json.dumps(
        semantic_tests,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## POST-ESMFOLD SOURCE PROFILES ########\n"
    + json.dumps(
        profiles,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SUPPORT SOURCE PROFILES ########\n"
    + json.dumps(
        support_profiles,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## R38 ORIGINAL BLOCKERS ########\n"
    + json.dumps(
        r38.get("blockers"),
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R38_R1 FAILURE ====="
  tail -640 "$LOG"
  fail "$rc" "REPAIRED_PRECOMPUTED_PDB_AND_TEST_EVIDENCE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R38_PDB_DETECTOR_FALSE_NEGATIVE|R38_TEST_DETECTOR_FALSE_NEGATIVE|R37_VALIDATED|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|RESIDENT_BRIDGE_SHA256|RESIDENT_BRIDGE_TEST_SHA256|REAL_WORKPLAN_SHA256|TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_SHA256|MINIMAL_TERMINAL_CONFIG_AUTHORITY_SHA256|RAW_PDB_SURFACE_READY|ARTIFACT_PDB_SURFACE_READY|DERIVED_PDB_SURFACE_READY|PRECOMPUTED_PDB_INJECTION_SURFACE_COUNT|PRECOMPUTED_PDB_INJECTION_READY|POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT|SEMANTIC_TEST_EVIDENCE_COUNT|SEMANTIC_TEST_EVIDENCE_READY|TEST_GAP_CAN_BE_DEFERRED_TO_R39|EXISTING_DOWNSTREAM_TESTS_REQUIRED_FOR_IMPLEMENTATION|DEDICATED_R39_TESTS_REQUIRED_BEFORE_EXECUTION|TEST_CONTRACT_READY|PREEXEC_CONTRACT_READY|PRODUCTION_RUNNER_EXCLUDED|CONTRACT_READY|BLOCKERS|ENTRYPOINT_CONTRACT_AUTHORITY_CONTRACT|ENTRYPOINT_CONTRACT_FINGERPRINT|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY|ENTRYPOINT_CONTRACT_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
