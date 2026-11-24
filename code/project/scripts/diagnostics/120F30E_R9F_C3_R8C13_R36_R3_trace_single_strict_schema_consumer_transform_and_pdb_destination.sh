#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R3"
TMP_ROOT="/tmp/a_x"

R36R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R2_strict_workplan_binding.json"
R36R2_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R2_supersede_downstream_results_false_binding_and_freeze_true_esmfold_workplan_contract.sh"
R36R2_SCRIPT_SHA="be9e1ced66c39aa4ca9f15ca372848c8b848cda7fedfc19b71b2cda0538d02ce"

R36R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R1_binding_audit.json"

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

STRICT_PRODUCERS=(
  "scripts/data/build_mcts_portfolio_esmfold_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "src/foldbindrl/terminal/production_workplan.py"
)

STRICT_CONSUMERS=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "scripts/run/run_terminal_workplan_esmfold.py"
)

DOWNSTREAM_READERS=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

REPORT="${TMP_ROOT}/${STAGE}_focused_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_focused_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_focused_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_binding_excerpts.txt"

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
  "$R36R2_REPORT" "$R36R2_SCRIPT" "$R36R1_REPORT" "$OLD_BINDING" \
  "$ESMFOLD_AUTHORITY" "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in \
  "${STRICT_PRODUCERS[@]}" \
  "${STRICT_CONSUMERS[@]}" \
  "${DOWNSTREAM_READERS[@]}"
do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36R2_SCRIPT" | grep -q "^${R36R2_SCRIPT_SHA}  " \
  || fail 120 "R36_R2_SCRIPT_SHA_DIFFERS"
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

STRICT_PRODUCERS_JSON="$(
  printf '%s\n' "${STRICT_PRODUCERS[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
STRICT_CONSUMERS_JSON="$(
  printf '%s\n' "${STRICT_CONSUMERS[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
DOWNSTREAM_READERS_JSON="$(
  printf '%s\n' "${DOWNSTREAM_READERS[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R36R2_REPORT" "$R36R1_REPORT" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$STRICT_PRODUCERS_JSON" "$STRICT_CONSUMERS_JSON" "$DOWNSTREAM_READERS_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable

(
    _,
    project_s,
    r36r2_report_s, r36r1_report_s,
    old_binding_s, old_binding_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    strict_producers_json, strict_consumers_json, downstream_readers_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R2 = Path(r36r2_report_s).resolve()
R36R1 = Path(r36r1_report_s).resolve()
OLD_BINDING = Path(old_binding_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
STRICT_PRODUCER_RELS = json.loads(strict_producers_json)
STRICT_CONSUMER_RELS = json.loads(strict_consumers_json)
DOWNSTREAM_READER_RELS = json.loads(downstream_readers_json)
STRICT_PRODUCERS = [PROJECT / rel for rel in STRICT_PRODUCER_RELS]
STRICT_CONSUMERS = [PROJECT / rel for rel in STRICT_CONSUMER_RELS]
DOWNSTREAM_READERS = [PROJECT / rel for rel in DOWNSTREAM_READER_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CORRECTED_CONTRACT = "terminal-esmfold-resident-binding-authority-v2"

IDENTITY_PREF = (
    "candidate_id",
    "request_id",
    "record_id",
    "terminal_id",
    "terminal_key",
)
SEQUENCE_PREF = (
    "sequence",
    "binder_sequence",
    "seq",
)
PDB_PATH_PREF = (
    "pdb_path",
    "structure_path",
    "monomer_pdb_path",
    "esmfold_pdb_path",
    "output_pdb_path",
)
ROOT_PREF = (
    "pdb_root",
    "output_dir",
    "output_root",
    "structure_root",
    "esmfold_root",
    "monomer_root",
)
RECORDS_PREF = (
    "requests",
    "records",
    "items",
    "candidates",
    "terminal_requests",
    "work_items",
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


def target_names(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, (ast.Tuple, ast.List)):
        result = []
        for elt in node.elts:
            result.extend(target_names(elt))
        return result
    return []


def preferred(values: set[str], order: tuple[str, ...]) -> str | None:
    for item in order:
        if item in values:
            return item
    return None


def mapping_key_accesses(node: ast.AST, variables: set[str]) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Subscript) and isinstance(sub.value, ast.Name):
            if sub.value.id in variables:
                key = literal_str(sub.slice)
                if key is not None:
                    keys.add(key)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if (
                isinstance(sub.func.value, ast.Name)
                and sub.func.value.id in variables
                and sub.func.attr in {"get", "pop", "setdefault"}
                and sub.args
            ):
                key = literal_str(sub.args[0])
                if key is not None:
                    keys.add(key)
    return keys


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


TRANSPARENT_WRAPPERS = {
    "list",
    "tuple",
    "iter",
    "sorted",
    "reversed",
    "enumerate",
    "require_list",
    "require_mapping",
    "require_dict",
    "_require_list",
    "_require_mapping",
    "_require_dict",
}


def resolve_path(
    expr: ast.AST,
    aliases: dict[str, tuple[str, ...]],
) -> tuple[str, ...] | None:
    if isinstance(expr, ast.Name):
        return aliases.get(expr.id)

    if isinstance(expr, ast.Subscript):
        parent = resolve_path(expr.value, aliases)
        key = literal_str(expr.slice)
        if parent is not None and key is not None:
            return parent + (key,)
        return None

    if isinstance(expr, ast.Call):
        if isinstance(expr.func, ast.Attribute):
            if expr.func.attr == "get" and expr.args:
                parent = resolve_path(expr.func.value, aliases)
                key = literal_str(expr.args[0])
                if parent is not None and key is not None:
                    return parent + (key,)

        name = call_name(expr.func).split(".")[-1]
        if name in TRANSPARENT_WRAPPERS and expr.args:
            return resolve_path(expr.args[0], aliases)

    return None


def build_aliases(fn: ast.AST) -> dict[str, tuple[str, ...]]:
    aliases: dict[str, tuple[str, ...]] = {}

    if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
        for arg in (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        ):
            aliases[arg.arg] = (f"${arg.arg}",)

    changed = True
    rounds = 0
    while changed and rounds < 12:
        changed = False
        rounds += 1

        for node in ast.walk(fn):
            if isinstance(node, ast.Assign):
                if len(node.targets) != 1 or not isinstance(node.targets[0], ast.Name):
                    continue
                target = node.targets[0].id
                value = node.value
            elif isinstance(node, ast.AnnAssign):
                if not isinstance(node.target, ast.Name) or node.value is None:
                    continue
                target = node.target.id
                value = node.value
            else:
                continue

            path = resolve_path(value, aliases)
            if path is not None and aliases.get(target) != path:
                aliases[target] = path
                changed = True

    return aliases


def helper_contracts(path: Path) -> dict[str, dict[str, set[str]]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    result: dict[str, dict[str, set[str]]] = {}

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        per_arg = {}
        args = (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
        for arg in args:
            keys = mapping_key_accesses(fn, {arg.arg})
            if keys:
                per_arg[arg.arg] = keys
        if per_arg:
            result[fn.name] = per_arg

    return result


def consumer_contracts(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    helpers = helper_contracts(path)
    functions = {
        node.name: node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    result = []

    for fn in functions.values():
        aliases = build_aliases(fn)

        for node in ast.walk(fn):
            if not isinstance(node, (ast.For, ast.AsyncFor)):
                continue

            iter_path = resolve_path(node.iter, aliases)
            if iter_path is None:
                continue

            names = target_names(node.target)
            if not names:
                continue
            record_var = names[-1]
            record_aliases = {record_var}

            changed = True
            while changed:
                changed = False
                for sub in ast.walk(node):
                    if (
                        isinstance(sub, ast.Assign)
                        and len(sub.targets) == 1
                        and isinstance(sub.targets[0], ast.Name)
                        and isinstance(sub.value, ast.Name)
                        and sub.value.id in record_aliases
                    ):
                        new_name = sub.targets[0].id
                        if new_name not in record_aliases:
                            record_aliases.add(new_name)
                            changed = True

            keys = mapping_key_accesses(node, record_aliases)
            helper_evidence = []

            for sub in ast.walk(node):
                if not isinstance(sub, ast.Call):
                    continue
                called = call_name(sub.func).split(".")[-1]
                helper_fn = functions.get(called)
                helper = helpers.get(called)
                if helper_fn is None or not helper:
                    continue

                helper_args = (
                    list(helper_fn.args.posonlyargs)
                    + list(helper_fn.args.args)
                )

                for index, arg_expr in enumerate(sub.args):
                    if index >= len(helper_args):
                        continue
                    if not isinstance(arg_expr, ast.Name):
                        continue
                    if arg_expr.id not in record_aliases:
                        continue

                    helper_arg_name = helper_args[index].arg
                    helper_keys = helper.get(helper_arg_name, set())
                    if helper_keys:
                        keys.update(helper_keys)
                        helper_evidence.append({
                            "helper": called,
                            "line": int(sub.lineno),
                            "helper_arg": helper_arg_name,
                            "keys": sorted(helper_keys),
                        })

            if keys:
                result.append({
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(node.lineno),
                    "iter_path": list(iter_path),
                    "records_key": iter_path[-1],
                    "record_variable": record_var,
                    "record_keys": sorted(keys),
                    "helper_evidence": helper_evidence,
                    "loop_excerpt": source_segment(text, node)[:10000],
                })

    unique = {}
    for rec in result:
        key = (
            rec["path"],
            rec["function"],
            rec["records_key"],
            tuple(rec["record_keys"]),
        )
        unique[key] = rec
    return list(unique.values())


def producer_schemas(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    result = []

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        list_vars: dict[str, set[str]] = defaultdict(set)

        for node in ast.walk(fn):
            if (
                isinstance(node, ast.Assign)
                and len(node.targets) == 1
                and isinstance(node.targets[0], ast.Name)
                and isinstance(node.value, ast.List)
                and not node.value.elts
            ):
                list_vars[node.targets[0].id]

        for node in ast.walk(fn):
            if (
                isinstance(node, ast.Call)
                and isinstance(node.func, ast.Attribute)
                and node.func.attr == "append"
                and isinstance(node.func.value, ast.Name)
                and node.args
                and isinstance(node.args[0], ast.Dict)
            ):
                var = node.func.value.id
                keys = {
                    literal_str(key)
                    for key in node.args[0].keys
                    if literal_str(key) is not None
                }
                list_vars[var].update(keys)

        for node in ast.walk(fn):
            if not isinstance(node, ast.Dict):
                continue

            for key_node, value_node in zip(node.keys, node.values):
                records_key = literal_str(key_node)
                if records_key is None:
                    continue

                record_keys = set()
                source_var = None

                if isinstance(value_node, ast.Name) and value_node.id in list_vars:
                    source_var = value_node.id
                    record_keys.update(list_vars[source_var])

                elif isinstance(value_node, ast.List):
                    for elt in value_node.elts:
                        if isinstance(elt, ast.Dict):
                            record_keys.update(
                                literal_str(key)
                                for key in elt.keys
                                if literal_str(key) is not None
                            )

                elif isinstance(value_node, ast.ListComp) and isinstance(value_node.elt, ast.Dict):
                    record_keys.update(
                        literal_str(key)
                        for key in value_node.elt.keys
                        if literal_str(key) is not None
                    )

                if record_keys:
                    result.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": fn.name,
                        "line": int(node.lineno),
                        "records_key": records_key,
                        "record_keys": sorted(record_keys),
                        "source_variable": source_var,
                        "dict_excerpt": source_segment(text, node)[:8000],
                    })

    unique = {}
    for rec in result:
        key = (
            rec["path"],
            rec["function"],
            rec["records_key"],
            tuple(rec["record_keys"]),
        )
        unique[key] = rec
    return list(unique.values())


def dict_transformations(
    path: Path,
    candidate_identity: str,
    candidate_sequence: str,
) -> list[dict[str, Any]]:
    """Find exact dict rewrites that preserve identity/sequence semantics."""

    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    result = []

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        for node in ast.walk(fn):
            if not isinstance(node, ast.Dict):
                continue

            mapping = {}
            source_vars = set()

            for key_node, value_node in zip(node.keys, node.values):
                out_key = literal_str(key_node)
                if out_key is None:
                    continue

                in_key = None
                in_var = None

                if isinstance(value_node, ast.Subscript) and isinstance(value_node.value, ast.Name):
                    in_var = value_node.value.id
                    in_key = literal_str(value_node.slice)

                elif (
                    isinstance(value_node, ast.Call)
                    and isinstance(value_node.func, ast.Attribute)
                    and isinstance(value_node.func.value, ast.Name)
                    and value_node.func.attr == "get"
                    and value_node.args
                ):
                    in_var = value_node.func.value.id
                    in_key = literal_str(value_node.args[0])

                if in_key is not None:
                    mapping[out_key] = {
                        "input_variable": in_var,
                        "input_key": in_key,
                        "value_excerpt": source_segment(text, value_node)[:1200],
                    }
                    if in_var:
                        source_vars.add(in_var)

            if not mapping:
                continue

            preserves_identity = any(
                out_key in IDENTITY_PREF
                and spec["input_key"] == candidate_identity
                for out_key, spec in mapping.items()
            )
            preserves_sequence = any(
                out_key in SEQUENCE_PREF
                and spec["input_key"] == candidate_sequence
                for out_key, spec in mapping.items()
            )

            if preserves_identity or preserves_sequence:
                result.append({
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(node.lineno),
                    "mapping": mapping,
                    "preserves_identity": preserves_identity,
                    "preserves_sequence": preserves_sequence,
                    "source_variables": sorted(source_vars),
                    "dict_excerpt": source_segment(text, node)[:6000],
                })

    return result


def tests_for_sources(paths: Iterable[Path]) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []

    needles = set()
    for path in paths:
        needles.add(path.stem)
        needles.add(
            str(path.relative_to(PROJECT))
            .replace("/", ".")
            .removesuffix(".py")
        )

    result = []
    for test in root.rglob("*.py"):
        try:
            text = test.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue

        if not any(needle in text for needle in needles):
            continue

        result.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "keys": sorted(all_string_keys(tree)),
            "pdb_lines": [
                line.strip()
                for line in text.splitlines()
                if ".pdb" in line.lower()
            ][:50],
        })

    return result


def strict_real_workplan_paths() -> list[Path]:
    roots = [
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ]
    result = []
    seen = set()
    cap = 2500

    for root in roots:
        if not root.exists():
            continue

        for path in root.rglob("*.json"):
            if len(result) >= cap:
                break

            try:
                if not path.is_file():
                    continue
                if path.stat().st_size > 20 * 1024 * 1024:
                    continue
            except Exception:
                continue

            low = str(path).lower()
            if "workplan" not in low:
                continue
            if not (
                "esmfold" in low
                or "structure_terminal" in low
                or "terminal" in low
                or "mcts_portfolio" in low
            ):
                continue
            if any(
                token in low
                for token in (
                    "monomer_gate",
                    "anchor_realization",
                    "complex_interface",
                    "interface_chemistry",
                    "terminal_evaluation",
                    "boltz",
                    "physics",
                )
            ):
                continue

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            result.append(path.resolve())

    return result


def inspect_workplan(path: Path) -> list[dict[str, Any]]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []

    if not isinstance(payload, dict):
        return []

    root_keys = set(payload)
    observations = []

    for top_key, value in payload.items():
        if not isinstance(value, list) or not value:
            continue

        rows = [
            row
            for row in value
            if isinstance(row, dict)
        ]
        if not rows:
            continue

        common_keys = set(rows[0])
        union_keys = set(rows[0])
        for row in rows[1:100]:
            common_keys &= set(row)
            union_keys |= set(row)

        identity = preferred(common_keys, IDENTITY_PREF)
        sequence = preferred(common_keys, SEQUENCE_PREF)

        if identity is None or sequence is None:
            continue

        observations.append({
            "path": str(path),
            "sha256": sha(path),
            "records_key": top_key,
            "identity_key": identity,
            "sequence_key": sequence,
            "record_count": len(rows),
            "root_keys": sorted(root_keys),
            "common_record_keys": sorted(common_keys),
            "union_record_keys": sorted(union_keys),
            "record_pdb_path_key":
                preferred(common_keys, PDB_PATH_PREF),
            "root_destination_key":
                preferred(root_keys, ROOT_PREF),
            "examples": [
                {
                    "identity": row.get(identity),
                    "sequence_length": (
                        len(row.get(sequence))
                        if isinstance(row.get(sequence), str)
                        else None
                    ),
                    "record_pdb_path": (
                        row.get(
                            preferred(common_keys, PDB_PATH_PREF)
                        )
                        if preferred(common_keys, PDB_PATH_PREF)
                        else None
                    ),
                }
                for row in rows[:5]
            ],
        })

    return observations


def source_pdb_destination_evidence(
    paths: Iterable[Path],
    identity_key: str,
) -> list[dict[str, Any]]:
    result = []

    for path in paths:
        text = path.read_text(encoding="utf-8", errors="ignore")
        tree = ast.parse(text)

        # Parser args / function args mentioning output/pdb root.
        for node in ast.walk(tree):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                if node.func.attr == "add_argument":
                    options = [
                        arg.value
                        for arg in node.args
                        if isinstance(arg, ast.Constant)
                        and isinstance(arg.value, str)
                    ]
                    if options and any(
                        token in " ".join(options).lower()
                        for token in ("pdb", "output", "out")
                    ):
                        result.append({
                            "path": str(path.relative_to(PROJECT)),
                            "kind": "argparse",
                            "line": int(node.lineno),
                            "options": options,
                            "text": source_segment(text, node)[:2000],
                        })

        for lineno, line in enumerate(text.splitlines(), 1):
            low = line.lower()
            if ".pdb" not in low:
                continue
            if (
                identity_key in line
                or "candidate_id" in line
                or "request_id" in line
                or "record_id" in line
            ):
                result.append({
                    "path": str(path.relative_to(PROJECT)),
                    "kind": "pdb_filename",
                    "line": lineno,
                    "text": line.strip(),
                })

    return result[:180]


# ------------------------------------------------------------------
# 1. Preconditions.
# ------------------------------------------------------------------
r36r2 = load_json(R36R2)
r36r1 = load_json(R36R1)
old_binding = load_json(OLD_BINDING)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)

if r36r2.get("status") != "PASS":
    raise AuditError("R36_R2_NOT_PASS")
if r36r2.get("old_binding_authority_valid_for_production_use") is not False:
    raise AuditError("OLD_V1_AUTHORITY_NOT_MARKED_INVALID")
if r36r2.get("old_binding_authority_supersession_required") is not True:
    raise AuditError("OLD_V1_SUPERSESSION_NOT_REQUIRED")
if r36r2.get("corrected_binding_ready") is not False:
    raise AuditError("R36_R2_UNEXPECTED_CORRECTED_BINDING_READY")
if set(r36r2.get("blockers", [])) != {
    "STRICT_ESMFOLD_WORKPLAN_SCHEMA_NOT_UNIQUELY_RESOLVED",
    "STRICT_ESMFOLD_PDB_DESTINATION_NOT_RESOLVED",
}:
    raise AuditError(
        "R36_R2_BLOCKERS_DIFFER:"
        + json.dumps(r36r2.get("blockers"), sort_keys=True)
    )
if r36r2.get("source_modified") is not False:
    raise AuditError("R36_R2_SOURCE_MODIFIED")

if sha(OLD_BINDING) != old_binding_sha:
    raise AuditError("OLD_BINDING_SHA_DIFFERS")
if sha(ESMFOLD_AUTHORITY) != esmfold_authority_sha:
    raise AuditError("ESMFOLD_AUTHORITY_SHA_DIFFERS")
for path, expected, label in (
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

# ------------------------------------------------------------------
# 2. Extract the single strict producer candidate from R36_R2 and recompute
# focused source evidence.
# ------------------------------------------------------------------
ranked_r36r2 = r36r2.get("strict_schema_ranked")
if not isinstance(ranked_r36r2, list) or len(ranked_r36r2) != 1:
    raise AuditError(
        "EXPECTED_EXACTLY_ONE_R36_R2_SCHEMA_CANDIDATE:"
        + json.dumps(ranked_r36r2, sort_keys=True, default=str)
    )

candidate = ranked_r36r2[0]
candidate_records_key = candidate.get("records_key")
candidate_identity = candidate.get("identity_key")
candidate_sequence = candidate.get("sequence_key")

if not all(
    isinstance(value, str) and value
    for value in (
        candidate_records_key,
        candidate_identity,
        candidate_sequence,
    )
):
    raise AuditError("R36_R2_CANDIDATE_TRIPLE_INCOMPLETE")

strict_producers = []
strict_consumers = []
for path in STRICT_PRODUCERS:
    strict_producers.extend(producer_schemas(path))
for path in STRICT_CONSUMERS:
    strict_consumers.extend(consumer_contracts(path))

candidate_producers = [
    rec
    for rec in strict_producers
    if (
        rec["records_key"] == candidate_records_key
        and candidate_identity in rec["record_keys"]
        and candidate_sequence in rec["record_keys"]
    )
]

consumer_comparison = []
candidate_exact_consumers = []
for consumer in strict_consumers:
    keys = set(consumer["record_keys"])
    comparison = {
        "path": consumer["path"],
        "function": consumer["function"],
        "line": consumer["line"],
        "records_key": consumer["records_key"],
        "record_keys": consumer["record_keys"],
        "records_key_matches":
            consumer["records_key"] == candidate_records_key,
        "identity_key_matches":
            candidate_identity in keys,
        "sequence_key_matches":
            candidate_sequence in keys,
        "helper_evidence":
            consumer["helper_evidence"],
        "loop_excerpt":
            consumer["loop_excerpt"],
    }
    comparison["exact_candidate_consumer"] = bool(
        comparison["records_key_matches"]
        and comparison["identity_key_matches"]
        and comparison["sequence_key_matches"]
    )
    consumer_comparison.append(comparison)
    if comparison["exact_candidate_consumer"]:
        candidate_exact_consumers.append(consumer)

transformations = []
for path in STRICT_CONSUMERS:
    transformations.extend(
        dict_transformations(
            path,
            candidate_identity,
            candidate_sequence,
        )
    )

full_semantic_transformations = [
    rec
    for rec in transformations
    if rec["preserves_identity"]
    and rec["preserves_sequence"]
]

# ------------------------------------------------------------------
# 3. Strict real workplan observations and exact match to candidate triple.
# ------------------------------------------------------------------
real_paths = strict_real_workplan_paths()
real_observations = []
for path in real_paths:
    real_observations.extend(inspect_workplan(path))

candidate_real_workplans = [
    obs
    for obs in real_observations
    if (
        obs["records_key"] == candidate_records_key
        and obs["identity_key"] == candidate_identity
        and obs["sequence_key"] == candidate_sequence
    )
]

tests = tests_for_sources(
    STRICT_PRODUCERS + STRICT_CONSUMERS
)
candidate_tests = [
    rec
    for rec in tests
    if {
        candidate_records_key,
        candidate_identity,
        candidate_sequence,
    }.issubset(set(rec["keys"]))
]

producer_ready = bool(candidate_producers)
real_workplan_ready = bool(candidate_real_workplans)
exact_consumer_ready = bool(candidate_exact_consumers)
semantic_transform_ready = bool(full_semantic_transformations)

# Consumer compatibility may be either direct exact consumption or a unique
# explicit dict transformation preserving identity+sequence before execution.
consumer_compatibility_ready = bool(
    exact_consumer_ready
    or (
        semantic_transform_ready
        and len(full_semantic_transformations) == 1
    )
)

# ------------------------------------------------------------------
# 4. Focused PDB destination audit.
# ------------------------------------------------------------------
destination_mode = None
destination_key = None
root_filename_compatible = None
destination_evidence = []
bridge_extension_required = False

# Strongest: real workplan fields.
record_path_counter = Counter(
    obs["record_pdb_path_key"]
    for obs in candidate_real_workplans
    if obs.get("record_pdb_path_key")
)
root_counter = Counter(
    obs["root_destination_key"]
    for obs in candidate_real_workplans
    if obs.get("root_destination_key")
)

if record_path_counter:
    key, count = record_path_counter.most_common(1)[0]
    if list(record_path_counter.values()).count(count) == 1:
        destination_mode = "PDB_PATH_KEY"
        destination_key = key
        root_filename_compatible = True
        destination_evidence.extend(
            obs
            for obs in candidate_real_workplans
            if obs.get("record_pdb_path_key") == key
        )

if destination_mode is None and root_counter:
    key, count = root_counter.most_common(1)[0]
    if list(root_counter.values()).count(count) == 1:
        # Distinguish a workplan-contained PDB root from an external output dir.
        if key in ("output_dir", "output_root"):
            destination_mode = "EXTERNAL_OUTPUT_ROOT"
            destination_key = key
            bridge_extension_required = True
        else:
            destination_mode = "PDB_ROOT_KEY"
            destination_key = key

        destination_evidence.extend(
            obs
            for obs in candidate_real_workplans
            if obs.get("root_destination_key") == key
        )

source_destination = source_pdb_destination_evidence(
    STRICT_CONSUMERS,
    candidate_identity,
)
destination_evidence.extend(source_destination)

# If real JSON does not contain destination, use exact runner CLI/function
# evidence. This may resolve EXTERNAL_OUTPUT_ROOT without guessing a workplan key.
if destination_mode is None:
    option_hits = []
    filename_hits = []
    for rec in source_destination:
        if rec.get("kind") == "argparse":
            option_hits.append(rec)
        if rec.get("kind") == "pdb_filename":
            filename_hits.append(rec)

    # Unique output-like CLI option + filename construction => external root.
    output_option_hits = []
    for rec in option_hits:
        opts = rec.get("options", [])
        blob = " ".join(opts).lower()
        if "output" in blob or "pdb" in blob or "out" in blob:
            output_option_hits.append(rec)

    if len(output_option_hits) == 1 and filename_hits:
        destination_mode = "EXTERNAL_OUTPUT_ROOT"
        destination_key = (
            next(
                (
                    opt
                    for opt in output_option_hits[0]["options"]
                    if opt.startswith("--")
                ),
                output_option_hits[0]["options"][0],
            )
        )
        bridge_extension_required = True

if destination_mode == "PDB_ROOT_KEY":
    incompatible_tokens = (
        "_esmfold.pdb",
        "_fold.pdb",
        "_monomer.pdb",
        "-esmfold.pdb",
    )
    filename_hits = [
        rec
        for rec in source_destination
        if rec.get("kind") == "pdb_filename"
    ]
    if filename_hits:
        root_filename_compatible = not any(
            token in rec["text"].lower()
            for rec in filename_hits
            for token in incompatible_tokens
        )

if destination_mode == "PDB_PATH_KEY":
    root_filename_compatible = True

# ------------------------------------------------------------------
# 5. Downstream artifact compatibility remains separate.
# ------------------------------------------------------------------
downstream_profiles = []
for path in DOWNSTREAM_READERS:
    text = path.read_text(encoding="utf-8", errors="ignore")
    keys = all_string_keys(ast.parse(text))
    downstream_profiles.append({
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "pdb_related_keys": sorted(
            key
            for key in keys
            if (
                "pdb" in key.lower()
                or "structure" in key.lower()
                or "esmfold" in key.lower()
            )
        ),
    })

downstream_pdb_surface_ready = any(
    rec["pdb_related_keys"]
    for rec in downstream_profiles
)

bridge_text = BRIDGE.read_text(encoding="utf-8", errors="ignore")
bridge_fields = {
    field
    for field in (
        "record_id",
        "sequence_sha256",
        "microbatch_composition_sha256",
        "pdb_path",
        "pdb_sha256",
        "pdb_size_bytes",
    )
    if field in bridge_text
}
bridge_artifact_schema_ready = len(bridge_fields) == 6

# ------------------------------------------------------------------
# 6. Decide exact next action. The old v1 authority remains immutable and
# permanently not eligible for production use.
# ------------------------------------------------------------------
blockers = []

if not producer_ready:
    blockers.append("STRICT_PRODUCER_EVIDENCE_MISSING")
if not real_workplan_ready:
    blockers.append("STRICT_REAL_WORKPLAN_EVIDENCE_MISSING")
if not consumer_compatibility_ready:
    blockers.append("STRICT_CONSUMER_COMPATIBILITY_NOT_PROVEN")
if destination_mode is None:
    blockers.append("PDB_DESTINATION_NOT_PROVEN")
if (
    destination_mode == "PDB_ROOT_KEY"
    and root_filename_compatible is not True
):
    blockers.append("ROOT_FILENAME_COMPATIBILITY_NOT_PROVEN")
if not bridge_artifact_schema_ready:
    blockers.append("BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE")
if not downstream_pdb_surface_ready:
    blockers.append("DOWNSTREAM_PDB_SURFACE_NOT_READY")

workplan_schema_ready = bool(
    producer_ready
    and real_workplan_ready
    and consumer_compatibility_ready
)

corrected_authority_ready = bool(
    workplan_schema_ready
    and destination_mode in {"PDB_PATH_KEY", "PDB_ROOT_KEY"}
    and not bridge_extension_required
    and len(blockers) == 0
)

new_authority_created = False
new_authority_path = None
new_authority_sha = None
new_fingerprint = None

if corrected_authority_ready:
    binding = {
        "records_key": candidate_records_key,
        "identity_key": candidate_identity,
        "sequence_key": candidate_sequence,
        "pdb_path_key": (
            destination_key
            if destination_mode == "PDB_PATH_KEY"
            else None
        ),
        "pdb_root_key": (
            destination_key
            if destination_mode == "PDB_ROOT_KEY"
            else None
        ),
        "pdb_suffix": ".pdb",
    }

    core = {
        "contract": CORRECTED_CONTRACT,
        "supersedes_binding_authority_sha256":
            old_binding_sha,
        "superseded_v1_not_for_production_use":
            True,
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
        "binding":
            binding,
        "destination_mode":
            destination_mode,
        "root_filename_compatible":
            root_filename_compatible,
        "strict_producer_evidence":
            candidate_producers,
        "strict_consumer_evidence":
            candidate_exact_consumers,
        "strict_consumer_transform_evidence":
            full_semantic_transformations,
        "strict_real_workplan_evidence":
            candidate_real_workplans,
        "strict_test_evidence":
            candidate_tests,
        "destination_evidence":
            destination_evidence,
        "downstream_profiles":
            downstream_profiles,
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
            "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
            "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
            "REAL_ARTIFACT_CONTRACT_TESTS"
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
    artifact_bytes = canonical_bytes(document)
    new_authority_sha = hashlib.sha256(
        artifact_bytes
    ).hexdigest()

    outdir = (
        PROJECT
        / "cache/terminal_esmfold_resident_binding_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    new_authority_path = outdir / (
        f"{new_authority_sha}.json"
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
        tmp.write_bytes(artifact_bytes)
        if sha(tmp) != new_authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "CORRECTED_V2_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, new_authority_path)
        new_authority_created = True

    if sha(new_authority_path) != new_authority_sha:
        raise AuditError(
            "CORRECTED_V2_AUTHORITY_FINAL_SHA_DIFFERS"
        )

# ------------------------------------------------------------------
# 7. Classification.
# ------------------------------------------------------------------
if corrected_authority_ready:
    classification = (
        "SINGLE_STRICT_ESMFOLD_WORKPLAN_SCHEMA_TRACED_FROM_PRODUCER_"
        "THROUGH_CONSUMER_AND_REAL_WORKPLAN_PDB_DESTINATION_RESOLVED_"
        "OLD_FALSE_V1_REMAINS_SUPERSEDED_CORRECTED_V2_AUTHORITY_FROZEN_"
        "READY_FOR_R37_COMPATIBILITY_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
        "REAL_ARTIFACT_CONTRACT_TESTS"
    )
elif (
    workplan_schema_ready
    and destination_mode == "EXTERNAL_OUTPUT_ROOT"
    and bridge_extension_required
):
    classification = (
        "SINGLE_STRICT_ESMFOLD_WORKPLAN_SCHEMA_TRACED_AND_REAL_WORKPLAN_"
        "CONFIRMED_CONSUMER_COMPATIBILITY_PROVEN_PDB_DESTINATION_IS_EXTERNAL_"
        "OUTPUT_ROOT_R35_BRIDGE_REQUIRES_EXPLICIT_EXTENSION_BEFORE_V2_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_ESMFOLD_"
        "RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_AND_TESTS"
    )
else:
    classification = (
        "FOCUSED_SINGLE_STRICT_ESMFOLD_SCHEMA_AUDIT_COMPLETED_"
        "R36_R2_BLOCKERS_NARROWED_BUT_EXACT_BINDING_STILL_REQUIRES_"
        "ONE_MORE_SOURCE_SLICE_OR_ARTIFACT_PROOF"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R4_AUDIT_FINAL_STRICT_"
        "ESMFOLD_WORKPLAN_BINDING_BLOCKER"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R3",
    "status": "PASS",
    "classification": classification,
    "old_v1_binding_authority_sha256":
        old_binding_sha,
    "old_v1_binding_authority_valid_for_production_use":
        False,
    "old_v1_binding_authority_mutated":
        False,
    "candidate_records_key":
        candidate_records_key,
    "candidate_identity_key":
        candidate_identity,
    "candidate_sequence_key":
        candidate_sequence,
    "candidate_producer_count":
        len(candidate_producers),
    "candidate_exact_consumer_count":
        len(candidate_exact_consumers),
    "consumer_contract_count":
        len(strict_consumers),
    "consumer_comparison":
        consumer_comparison,
    "semantic_transform_count":
        len(full_semantic_transformations),
    "semantic_transformations":
        full_semantic_transformations,
    "strict_real_workplan_candidate_count":
        len(real_paths),
    "strict_real_workplan_observation_count":
        len(real_observations),
    "candidate_real_workplan_count":
        len(candidate_real_workplans),
    "candidate_real_workplans":
        candidate_real_workplans,
    "candidate_test_count":
        len(candidate_tests),
    "workplan_schema_ready":
        workplan_schema_ready,
    "destination_mode":
        destination_mode,
    "destination_key":
        destination_key,
    "root_filename_compatible":
        root_filename_compatible,
    "destination_evidence":
        destination_evidence,
    "bridge_extension_required":
        bridge_extension_required,
    "bridge_artifact_schema_ready":
        bridge_artifact_schema_ready,
    "downstream_pdb_surface_ready":
        downstream_pdb_surface_ready,
    "corrected_authority_ready":
        corrected_authority_ready,
    "blockers":
        blockers,
    "corrected_binding_authority_contract": (
        CORRECTED_CONTRACT
        if corrected_authority_ready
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
        f"CANDIDATE_RECORDS_KEY={candidate_records_key}",
        f"CANDIDATE_IDENTITY_KEY={candidate_identity}",
        f"CANDIDATE_SEQUENCE_KEY={candidate_sequence}",
        f"CANDIDATE_PRODUCER_COUNT={len(candidate_producers)}",
        f"CANDIDATE_EXACT_CONSUMER_COUNT={len(candidate_exact_consumers)}",
        f"CONSUMER_CONTRACT_COUNT={len(strict_consumers)}",
        f"SEMANTIC_TRANSFORM_COUNT={len(full_semantic_transformations)}",
        f"STRICT_REAL_WORKPLAN_CANDIDATE_COUNT={len(real_paths)}",
        f"STRICT_REAL_WORKPLAN_OBSERVATION_COUNT={len(real_observations)}",
        f"CANDIDATE_REAL_WORKPLAN_COUNT={len(candidate_real_workplans)}",
        f"CANDIDATE_TEST_COUNT={len(candidate_tests)}",
        f"WORKPLAN_SCHEMA_READY={'true' if workplan_schema_ready else 'false'}",
        f"PDB_DESTINATION_MODE={destination_mode or ''}",
        f"PDB_DESTINATION_KEY={destination_key or ''}",
        f"ROOT_FILENAME_COMPATIBLE={str(root_filename_compatible).lower() if root_filename_compatible is not None else ''}",
        f"BRIDGE_EXTENSION_REQUIRED={'true' if bridge_extension_required else 'false'}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_artifact_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_pdb_surface_ready else 'false'}",
        f"CORRECTED_AUTHORITY_READY={'true' if corrected_authority_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"CORRECTED_BINDING_AUTHORITY_CONTRACT={CORRECTED_CONTRACT if corrected_authority_ready else ''}",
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
    "######## R36_R2 SINGLE CANDIDATE ########\n"
    + json.dumps(
        candidate,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CANDIDATE PRODUCER EVIDENCE ########\n"
    + json.dumps(
        candidate_producers,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CONSUMER COMPARISON ########\n"
    + json.dumps(
        consumer_comparison,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SEMANTIC DICT TRANSFORMATIONS ########\n"
    + json.dumps(
        full_semantic_transformations,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT REAL WORKPLANS ########\n"
    + json.dumps(
        real_observations,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CANDIDATE REAL WORKPLANS ########\n"
    + json.dumps(
        candidate_real_workplans,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PDB DESTINATION EVIDENCE ########\n"
    + json.dumps(
        {
            "mode":
                destination_mode,
            "key":
                destination_key,
            "root_filename_compatible":
                root_filename_compatible,
            "bridge_extension_required":
                bridge_extension_required,
            "evidence":
                destination_evidence,
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM PDB PROFILES ########\n"
    + json.dumps(
        downstream_profiles,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CANDIDATE TEST EVIDENCE ########\n"
    + json.dumps(
        candidate_tests,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36_R3 FAILURE ====="
  tail -560 "$LOG"
  fail "$rc" "FOCUSED_STRICT_WORKPLAN_TRANSFORM_DESTINATION_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|OLD_V1_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|OLD_V1_BINDING_AUTHORITY_MUTATED|CANDIDATE_RECORDS_KEY|CANDIDATE_IDENTITY_KEY|CANDIDATE_SEQUENCE_KEY|CANDIDATE_PRODUCER_COUNT|CANDIDATE_EXACT_CONSUMER_COUNT|CONSUMER_CONTRACT_COUNT|SEMANTIC_TRANSFORM_COUNT|STRICT_REAL_WORKPLAN_CANDIDATE_COUNT|STRICT_REAL_WORKPLAN_OBSERVATION_COUNT|CANDIDATE_REAL_WORKPLAN_COUNT|CANDIDATE_TEST_COUNT|WORKPLAN_SCHEMA_READY|PDB_DESTINATION_MODE|PDB_DESTINATION_KEY|ROOT_FILENAME_COMPATIBLE|BRIDGE_EXTENSION_REQUIRED|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|CORRECTED_AUTHORITY_READY|BLOCKERS|CORRECTED_BINDING_AUTHORITY_CONTRACT|CORRECTED_BINDING_FINGERPRINT|CORRECTED_BINDING_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY|CORRECTED_BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
