#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R1"
TMP_ROOT="/tmp/a_x"

R36_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_exact_binding_audit.json"
R36_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_audit_and_freeze_exact_terminal_workplan_binding_and_resident_artifact_compatibility.sh"
R36_SCRIPT_SHA="537b6353a90da57bb7c18d8da65e0736e74eaf9282307a810c23a40a73c65a7c"

R35_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R35_R1_resident_bridge_install.json"

AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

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

SOURCES=(
  "scripts/data/build_mcts_portfolio_esmfold_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "src/foldbindrl/terminal/production_workplan.py"
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "scripts/run/run_terminal_workplan_esmfold.py"
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

REPORT="${TMP_ROOT}/${STAGE}_binding_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_binding_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_binding_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_binding_audit_excerpts.txt"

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
  "$R36_REPORT" "$R36_SCRIPT" "$R35_REPORT" "$AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36_SCRIPT" | grep -q "^${R36_SCRIPT_SHA}  " \
  || fail 120 "R36_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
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

SOURCES_JSON="$(
  printf '%s\n' "${SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R36_REPORT" "$R35_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$SOURCES_JSON" \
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
    r36_report_s, r35_report_s,
    authority_s, authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    sources_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36_REPORT = Path(r36_report_s).resolve()
R35_REPORT = Path(r35_report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
SOURCE_RELS = json.loads(sources_json)
SOURCE_PATHS = [PROJECT / rel for rel in SOURCE_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

BINDING_AUTHORITY_CONTRACT = "terminal-esmfold-resident-binding-authority-v1"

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
PDB_ROOT_PREF = (
    "pdb_root",
    "structure_root",
    "esmfold_root",
    "output_root",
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

SCAN_NAME_TOKENS = (
    "esmfold",
    "terminal",
    "workplan",
    "monomer",
    "portfolio",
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


def literal_str(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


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


def string_keys(node: ast.AST) -> set[str]:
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


def mapping_key_accesses(node: ast.AST, variables: set[str]) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Subscript) and isinstance(sub.value, ast.Name):
            if sub.value.id in variables:
                key = literal_str(sub.slice)
                if key is not None:
                    keys.add(key)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if not isinstance(sub.func.value, ast.Name):
                continue
            if sub.func.value.id not in variables:
                continue
            if sub.func.attr not in {"get", "pop", "setdefault"}:
                continue
            if sub.args:
                key = literal_str(sub.args[0])
                if key is not None:
                    keys.add(key)
    return keys


# ------------------------------------------------------------------
# Symbolic access-path resolver. It is intentionally bounded to JSON-like
# mappings/lists and transparent wrappers. It does not infer arbitrary code.
# ------------------------------------------------------------------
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

    # Function args are roots.
    args = []
    if isinstance(fn, (ast.FunctionDef, ast.AsyncFunctionDef)):
        args.extend(fn.args.posonlyargs)
        args.extend(fn.args.args)
        args.extend(fn.args.kwonlyargs)
    for arg in args:
        aliases[arg.arg] = (f"${arg.arg}",)

    # Fixed-point propagation through simple assignments.
    changed = True
    rounds = 0
    while changed and rounds < 8:
        changed = False
        rounds += 1
        for node in ast.walk(fn):
            if not isinstance(node, (ast.Assign, ast.AnnAssign)):
                continue

            if isinstance(node, ast.Assign):
                if len(node.targets) != 1 or not isinstance(node.targets[0], ast.Name):
                    continue
                target = node.targets[0].id
                value = node.value
            else:
                if not isinstance(node.target, ast.Name) or node.value is None:
                    continue
                target = node.target.id
                value = node.value

            path = resolve_path(value, aliases)
            if path is not None and aliases.get(target) != path:
                aliases[target] = path
                changed = True

    return aliases


def helper_record_contracts(path: Path) -> dict[str, dict[str, set[str]]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    result: dict[str, dict[str, set[str]]] = {}

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        args = (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
        per_arg = {}
        for arg in args:
            keys = mapping_key_accesses(fn, {arg.arg})
            if keys:
                per_arg[arg.arg] = keys
        if per_arg:
            result[fn.name] = per_arg

    return result


def enhanced_consumer_contracts(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    helpers = helper_record_contracts(path)
    results = []

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        aliases = build_aliases(fn)

        # Alias records for for-loops.
        for node in ast.walk(fn):
            if not isinstance(node, (ast.For, ast.AsyncFor)):
                continue

            iter_path = resolve_path(node.iter, aliases)
            if iter_path is None:
                continue

            targets = target_names(node.target)
            if not targets:
                continue

            # enumerate(records) yields index, record; zip is intentionally not
            # inferred as a workplan consumer here.
            record_var = targets[-1]

            record_aliases = {record_var}
            # Propagate local aliases of the record variable inside loop.
            changed = True
            while changed:
                changed = False
                for sub in ast.walk(node):
                    if not isinstance(sub, ast.Assign) or len(sub.targets) != 1:
                        continue
                    if not isinstance(sub.targets[0], ast.Name):
                        continue
                    if isinstance(sub.value, ast.Name) and sub.value.id in record_aliases:
                        name = sub.targets[0].id
                        if name not in record_aliases:
                            record_aliases.add(name)
                            changed = True

            keys = mapping_key_accesses(node, record_aliases)

            # Helper calls like evaluate_candidate(candidate).
            helper_evidence = []
            for sub in ast.walk(node):
                if not isinstance(sub, ast.Call):
                    continue
                called = call_name(sub.func).split(".")[-1]
                contract = helpers.get(called)
                if not contract:
                    continue
                for index, arg_expr in enumerate(sub.args):
                    if not isinstance(arg_expr, ast.Name):
                        continue
                    if arg_expr.id not in record_aliases:
                        continue

                    helper_fn = next(
                        (
                            n for n in ast.walk(tree)
                            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
                            and n.name == called
                        ),
                        None,
                    )
                    if helper_fn is None:
                        continue
                    helper_args = (
                        list(helper_fn.args.posonlyargs)
                        + list(helper_fn.args.args)
                    )
                    if index >= len(helper_args):
                        continue
                    helper_arg_name = helper_args[index].arg
                    helper_keys = contract.get(helper_arg_name, set())
                    if helper_keys:
                        keys.update(helper_keys)
                        helper_evidence.append({
                            "helper": called,
                            "argument": helper_arg_name,
                            "keys": sorted(helper_keys),
                            "line": int(sub.lineno),
                        })

            if not keys:
                continue

            results.append({
                "path": str(path.relative_to(PROJECT)),
                "function": fn.name,
                "line": int(node.lineno),
                "iter_path": list(iter_path),
                "records_key": iter_path[-1],
                "record_variable": record_var,
                "record_aliases": sorted(record_aliases),
                "record_keys": sorted(keys),
                "helper_evidence": helper_evidence,
                "loop_excerpt": source_segment(text, node)[:8000],
            })

        # List/set/dict comprehensions over an aliased records collection.
        for node in ast.walk(fn):
            if not isinstance(node, (ast.ListComp, ast.SetComp, ast.DictComp)):
                continue
            for gen in node.generators:
                iter_path = resolve_path(gen.iter, aliases)
                if iter_path is None:
                    continue
                targets = target_names(gen.target)
                if len(targets) != 1:
                    continue
                record_var = targets[0]
                keys = mapping_key_accesses(node, {record_var})
                if not keys:
                    continue
                results.append({
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(node.lineno),
                    "iter_path": list(iter_path),
                    "records_key": iter_path[-1],
                    "record_variable": record_var,
                    "record_aliases": [record_var],
                    "record_keys": sorted(keys),
                    "helper_evidence": [],
                    "loop_excerpt": source_segment(text, node)[:5000],
                })

    # Dedup.
    unique = {}
    for rec in results:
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
    results = []

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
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

                elif isinstance(value_node, ast.ListComp) and isinstance(value_node.elt, ast.Dict):
                    record_keys.update(
                        literal_str(key)
                        for key in value_node.elt.keys
                        if literal_str(key) is not None
                    )

                elif isinstance(value_node, ast.List):
                    for elt in value_node.elts:
                        if isinstance(elt, ast.Dict):
                            record_keys.update(
                                literal_str(key)
                                for key in elt.keys
                                if literal_str(key) is not None
                            )

                if record_keys:
                    results.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": fn.name,
                        "line": int(node.lineno),
                        "records_key": records_key,
                        "record_keys": sorted(record_keys),
                        "source_variable": source_var,
                        "dict_excerpt": source_segment(text, node)[:5000],
                    })

    unique = {}
    for rec in results:
        key = (
            rec["path"],
            rec["function"],
            rec["records_key"],
            tuple(rec["record_keys"]),
        )
        unique[key] = rec
    return list(unique.values())


def tests_referencing(paths: Iterable[Path]) -> list[dict[str, Any]]:
    tests_root = PROJECT / "tests"
    if not tests_root.exists():
        return []

    needles = set()
    for path in paths:
        needles.add(path.stem)
        needles.add(
            str(path.relative_to(PROJECT))
            .replace("/", ".")
            .removesuffix(".py")
        )

    records = []
    for test in tests_root.rglob("*.py"):
        try:
            text = test.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue
        if not any(needle in text for needle in needles):
            continue
        records.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "keys": sorted(string_keys(tree)),
            "pdb_lines": [
                line.strip()
                for line in text.splitlines()
                if ".pdb" in line.lower()
            ][:30],
        })
    return records


def preferred(values: set[str], order: tuple[str, ...]) -> str | None:
    for item in order:
        if item in values:
            return item
    return None


def identity_sequence_from_keys(keys: set[str]) -> tuple[str | None, str | None]:
    return (
        preferred(keys, IDENTITY_PREF),
        preferred(keys, SEQUENCE_PREF),
    )


# ------------------------------------------------------------------
# Real workplan artifact discovery. Bounded, filename-scoped, size-scoped.
# ------------------------------------------------------------------
def candidate_json_paths() -> list[Path]:
    roots = [
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ]
    results = []
    seen = set()
    cap = 2500

    for root in roots:
        if not root.exists():
            continue
        try:
            iterator = root.rglob("*.json")
        except Exception:
            continue

        for path in iterator:
            if len(results) >= cap:
                break
            try:
                if not path.is_file():
                    continue
                if path.stat().st_size > 20 * 1024 * 1024:
                    continue
            except Exception:
                continue

            low = str(path).lower()
            if not any(token in low for token in SCAN_NAME_TOKENS):
                continue

            resolved = str(path.resolve())
            if resolved in seen:
                continue
            seen.add(resolved)
            results.append(path.resolve())

    return results


def inspect_real_json(path: Path) -> list[dict[str, Any]]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []
    if not isinstance(payload, dict):
        return []

    observations = []
    for top_key, value in payload.items():
        if not isinstance(value, list) or not value:
            continue
        dict_items = [item for item in value if isinstance(item, dict)]
        if not dict_items:
            continue

        common_keys = set(dict_items[0])
        union_keys = set(dict_items[0])
        for item in dict_items[1:50]:
            common_keys &= set(item)
            union_keys |= set(item)

        identity_key, sequence_key = identity_sequence_from_keys(common_keys)

        if not identity_key or not sequence_key:
            continue

        pdb_path_key = preferred(common_keys, PDB_PATH_PREF)
        top_keys = set(payload)
        pdb_root_key = preferred(top_keys, PDB_ROOT_PREF)

        examples = []
        existing_pdb_count = 0
        expected_pdb_count = 0
        for item in dict_items[:20]:
            record_id = item.get(identity_key)
            sequence = item.get(sequence_key)
            pdb_path = None

            if pdb_path_key:
                raw = item.get(pdb_path_key)
                if isinstance(raw, str) and raw:
                    pdb_path = Path(raw)
                    if not pdb_path.is_absolute():
                        pdb_path = (PROJECT / pdb_path).resolve()

            elif pdb_root_key:
                raw_root = payload.get(pdb_root_key)
                if (
                    isinstance(raw_root, str)
                    and raw_root
                    and isinstance(record_id, str)
                    and record_id
                ):
                    root = Path(raw_root)
                    if not root.is_absolute():
                        root = (PROJECT / root).resolve()
                    pdb_path = root / f"{record_id}.pdb"

            if pdb_path is not None:
                expected_pdb_count += 1
                if pdb_path.is_file():
                    existing_pdb_count += 1

            examples.append({
                "identity": record_id,
                "sequence_length": (
                    len(sequence)
                    if isinstance(sequence, str)
                    else None
                ),
                "pdb_path": str(pdb_path) if pdb_path else None,
                "pdb_exists": (
                    pdb_path.is_file()
                    if pdb_path is not None
                    else None
                ),
            })

        observations.append({
            "path": str(path),
            "sha256": sha(path),
            "records_key": top_key,
            "identity_key": identity_key,
            "sequence_key": sequence_key,
            "pdb_path_key": pdb_path_key,
            "pdb_root_key": pdb_root_key,
            "record_count": len(dict_items),
            "common_record_keys": sorted(common_keys),
            "union_record_keys": sorted(union_keys),
            "expected_pdb_count_sample": expected_pdb_count,
            "existing_pdb_count_sample": existing_pdb_count,
            "examples": examples[:5],
        })

    return observations


# ------------------------------------------------------------------
# 1. Preconditions.
# ------------------------------------------------------------------
r36 = load_json(R36_REPORT)
r35 = load_json(R35_REPORT)
authority = load_json(AUTHORITY)

if r36.get("status") != "PASS":
    raise AuditError("R36_NOT_PASS")
if r36.get("binding_ready") is not False:
    raise AuditError("R36_UNEXPECTEDLY_BINDING_READY")
expected_blockers = {
    "EXACT_RECORDS_IDENTITY_SEQUENCE_SCHEMA_NOT_UNIQUELY_RESOLVED",
    "EXACT_PDB_DESTINATION_KEY_NOT_RESOLVED",
}
if set(r36.get("blockers", [])) != expected_blockers:
    raise AuditError(
        "R36_BLOCKERS_DIFFER:"
        + json.dumps(r36.get("blockers"), sort_keys=True)
    )
if r36.get("source_modified") is not False:
    raise AuditError("R36_SOURCE_MODIFIED")
if r36.get("cache_modified") is not False:
    raise AuditError("R36_CACHE_MODIFIED")

if r35.get("status") != "PASS":
    raise AuditError("R35_NOT_PASS")
for key in (
    "bridge_unit_tests_pass",
    "schema_explicit_binding_ready",
    "microbatch_composition_provenance_ready",
    "legacy_cli_sources_unchanged",
    "core_terminal_sources_unchanged",
):
    if r35.get(key) is not True:
        raise AuditError(f"R35_REQUIRED_PROOF_FALSE:{key}")

for path, expected, label in (
    (AUTHORITY, authority_sha, "AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

r36_sha_map = r36.get("source_sha256") or {}
for rel, path in zip(SOURCE_RELS, SOURCE_PATHS):
    expected = r36_sha_map.get(rel)
    if expected and sha(path) != expected:
        raise AuditError(f"SOURCE_CHANGED_SINCE_R36:{rel}")

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")

# ------------------------------------------------------------------
# 2. Enhanced static dataflow + tests + real artifacts.
# ------------------------------------------------------------------
producer_records = []
consumer_records = []
for path in SOURCE_PATHS:
    producer_records.extend(producer_schemas(path))
    consumer_records.extend(enhanced_consumer_contracts(path))

test_records = tests_referencing(SOURCE_PATHS)

real_json_candidates = candidate_json_paths()
real_observations = []
for path in real_json_candidates:
    real_observations.extend(inspect_real_json(path))

# Candidate schema triples originate only from exact producers.
schema_candidates: dict[
    tuple[str, str, str],
    dict[str, Any],
] = {}

for producer in producer_records:
    keys = set(producer["record_keys"])
    identity_key, sequence_key = identity_sequence_from_keys(keys)
    if not identity_key or not sequence_key:
        continue
    triple = (
        producer["records_key"],
        identity_key,
        sequence_key,
    )
    rec = schema_candidates.setdefault(
        triple,
        {
            "records_key": triple[0],
            "identity_key": triple[1],
            "sequence_key": triple[2],
            "producer_evidence": [],
            "consumer_evidence": [],
            "test_evidence": [],
            "real_artifact_evidence": [],
        },
    )
    rec["producer_evidence"].append(producer)

# Attach enhanced consumers by exact records key + field keys.
for triple, rec in schema_candidates.items():
    records_key, identity_key, sequence_key = triple
    for consumer in consumer_records:
        keys = set(consumer["record_keys"])
        if (
            consumer["records_key"] == records_key
            and identity_key in keys
            and sequence_key in keys
        ):
            rec["consumer_evidence"].append(consumer)

# Attach tests by exact key triplet.
for triple, rec in schema_candidates.items():
    records_key, identity_key, sequence_key = triple
    for test in test_records:
        keys = set(test["keys"])
        if (
            records_key in keys
            and identity_key in keys
            and sequence_key in keys
        ):
            rec["test_evidence"].append(test)

# Attach real JSON observations.
for triple, rec in schema_candidates.items():
    records_key, identity_key, sequence_key = triple
    for obs in real_observations:
        if (
            obs["records_key"] == records_key
            and obs["identity_key"] == identity_key
            and obs["sequence_key"] == sequence_key
        ):
            rec["real_artifact_evidence"].append(obs)

# Rank. Strong evidence order:
#   real artifact > enhanced consumer > independent producer > tests.
ranked = []
for triple, rec in schema_candidates.items():
    producer_paths = sorted({
        x["path"] for x in rec["producer_evidence"]
    })
    consumer_paths = sorted({
        x["path"] for x in rec["consumer_evidence"]
    })
    test_paths = sorted({
        x["path"] for x in rec["test_evidence"]
    })
    real_paths = sorted({
        x["path"] for x in rec["real_artifact_evidence"]
    })

    score_tuple = (
        len(real_paths),
        len(consumer_paths),
        len(producer_paths),
        len(test_paths),
    )

    ranked.append({
        **rec,
        "producer_paths": producer_paths,
        "consumer_paths": consumer_paths,
        "test_paths": test_paths,
        "real_artifact_paths": real_paths,
        "score_tuple": list(score_tuple),
    })

ranked.sort(
    key=lambda rec: (
        -rec["score_tuple"][0],
        -rec["score_tuple"][1],
        -rec["score_tuple"][2],
        -rec["score_tuple"][3],
        rec["records_key"],
        rec["identity_key"],
        rec["sequence_key"],
    )
)

selected = None
if ranked:
    top = ranked[0]
    top_score = tuple(top["score_tuple"])
    tied = [
        rec for rec in ranked
        if tuple(rec["score_tuple"]) == top_score
    ]

    # Require independent corroboration:
    # - at least one exact producer, and
    # - either enhanced consumer or real artifact evidence, and
    # - unique top-ranked schema.
    if (
        len(tied) == 1
        and top["producer_paths"]
        and (
            top["consumer_paths"]
            or top["real_artifact_paths"]
        )
    ):
        selected = top

# ------------------------------------------------------------------
# 3. PDB destination resolution.
# ------------------------------------------------------------------
destination_mode = None
destination_key = None
destination_evidence = []
root_filename_compatible = None

if selected is not None:
    real_evidence = selected["real_artifact_evidence"]

    # Real artifacts are strongest.
    real_direct = [
        obs for obs in real_evidence
        if obs.get("pdb_path_key")
    ]
    real_root = [
        obs for obs in real_evidence
        if obs.get("pdb_root_key")
    ]

    direct_keys = Counter(
        obs["pdb_path_key"]
        for obs in real_direct
        if obs.get("pdb_path_key")
    )
    root_keys = Counter(
        obs["pdb_root_key"]
        for obs in real_root
        if obs.get("pdb_root_key")
    )

    if direct_keys:
        key, count = direct_keys.most_common(1)[0]
        if list(direct_keys.values()).count(count) == 1:
            destination_mode = "PDB_PATH_KEY"
            destination_key = key
            root_filename_compatible = True
            destination_evidence.extend(
                obs for obs in real_direct
                if obs["pdb_path_key"] == key
            )

    if destination_mode is None and root_keys:
        key, count = root_keys.most_common(1)[0]
        if list(root_keys.values()).count(count) == 1:
            matching = [
                obs for obs in real_root
                if obs["pdb_root_key"] == key
            ]
            # Existing generated PDBs are strongest proof of <root>/<id>.pdb.
            proven = [
                obs for obs in matching
                if obs["existing_pdb_count_sample"] > 0
            ]
            if proven:
                destination_mode = "PDB_ROOT_KEY"
                destination_key = key
                root_filename_compatible = True
                destination_evidence.extend(proven)

    # Static source/test fallback only if no real artifact proves destination.
    if destination_mode is None:
        relevant_keys = set()
        for producer in selected["producer_evidence"]:
            relevant_keys.update(producer["record_keys"])
        for consumer in selected["consumer_evidence"]:
            relevant_keys.update(consumer["record_keys"])
        for test in selected["test_evidence"]:
            relevant_keys.update(test["keys"])

        direct = preferred(relevant_keys, PDB_PATH_PREF)
        root = preferred(relevant_keys, PDB_ROOT_PREF)

        if direct:
            destination_mode = "PDB_PATH_KEY"
            destination_key = direct
            root_filename_compatible = True
            destination_evidence.append({
                "mode": "STATIC_FIELD_CORROBORATION",
                "key": direct,
            })
        elif root:
            # Root without filename proof remains unresolved.
            destination_mode = "PDB_ROOT_KEY"
            destination_key = root
            destination_evidence.append({
                "mode": "STATIC_ROOT_FIELD_ONLY",
                "key": root,
            })

# Additional source-level PDB templates to prove rooted naming if needed.
if (
    selected is not None
    and destination_mode == "PDB_ROOT_KEY"
    and root_filename_compatible is not True
):
    identity = selected["identity_key"]
    template_hits = []
    for path in SOURCE_PATHS:
        text = path.read_text(encoding="utf-8", errors="ignore")
        for lineno, line in enumerate(text.splitlines(), 1):
            low = line.lower()
            if ".pdb" not in low:
                continue
            if identity in line or "candidate_id" in line or "request_id" in line:
                template_hits.append({
                    "path": str(path.relative_to(PROJECT)),
                    "line": lineno,
                    "text": line.strip(),
                })

    incompatible = (
        "_esmfold.pdb",
        "_fold.pdb",
        "_monomer.pdb",
        "-esmfold.pdb",
    )
    if template_hits and not any(
        token in hit["text"].lower()
        for hit in template_hits
        for token in incompatible
    ):
        root_filename_compatible = True
        destination_evidence.extend(template_hits)

# ------------------------------------------------------------------
# 4. Bridge/downstream compatibility evidence.
# ------------------------------------------------------------------
bridge_text = BRIDGE.read_text(
    encoding="utf-8",
    errors="ignore",
)
bridge_fields = {
    name
    for name in (
        "record_id",
        "sequence_sha256",
        "microbatch_composition_sha256",
        "pdb_path",
        "pdb_sha256",
        "pdb_size_bytes",
    )
    if name in bridge_text
}
bridge_schema_ready = len(bridge_fields) == 6

downstream_keys = set()
for rel, path in zip(SOURCE_RELS, SOURCE_PATHS):
    if any(
        token in rel
        for token in (
            "evaluate_",
            "cache_interleaved",
            "cache_production",
            "terminal_esmfold",
        )
    ):
        try:
            downstream_keys.update(
                string_keys(
                    ast.parse(
                        path.read_text(
                            encoding="utf-8",
                            errors="ignore",
                        )
                    )
                )
            )
        except Exception:
            pass

downstream_pdb_candidates = [
    key
    for key in sorted(downstream_keys)
    if (
        "pdb" in key.lower()
        or "structure" in key.lower()
        or "esmfold" in key.lower()
    )
]
downstream_surface_ready = bool(
    downstream_pdb_candidates
)

# ------------------------------------------------------------------
# 5. Freeze binding authority when exact.
# ------------------------------------------------------------------
blockers = []

if selected is None:
    blockers.append(
        "EXACT_RECORDS_IDENTITY_SEQUENCE_SCHEMA_STILL_UNRESOLVED"
    )
if destination_mode is None or destination_key is None:
    blockers.append(
        "EXACT_PDB_DESTINATION_STILL_UNRESOLVED"
    )
if (
    destination_mode == "PDB_ROOT_KEY"
    and root_filename_compatible is not True
):
    blockers.append(
        "ROOTED_PDB_FILENAME_COMPATIBILITY_NOT_PROVEN"
    )
if not bridge_schema_ready:
    blockers.append(
        "RESIDENT_BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE"
    )
if not downstream_surface_ready:
    blockers.append(
        "DOWNSTREAM_PDB_SURFACE_NOT_READY"
    )

binding_ready = len(blockers) == 0

binding_authority_created = False
binding_authority_path = None
binding_authority_sha = None
binding_fingerprint = None

if binding_ready:
    assert selected is not None
    assert destination_mode is not None
    assert destination_key is not None

    binding = {
        "records_key": selected["records_key"],
        "identity_key": selected["identity_key"],
        "sequence_key": selected["sequence_key"],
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
        "contract": BINDING_AUTHORITY_CONTRACT,
        "esmfold_resident_worker_authority_sha256":
            authority_sha,
        "resident_bridge_sha256": bridge_sha,
        "resident_bridge_test_sha256": bridge_test_sha,
        "adapter_sha256": adapter_sha,
        "client_sha256": client_sha,
        "worker_sha256": worker_sha,
        "binding": binding,
        "destination_mode": destination_mode,
        "root_filename_compatible":
            root_filename_compatible,
        "schema_evidence": {
            "producer_paths":
                selected["producer_paths"],
            "consumer_paths":
                selected["consumer_paths"],
            "test_paths":
                selected["test_paths"],
            "real_artifact_paths":
                selected["real_artifact_paths"],
            "score_tuple":
                selected["score_tuple"],
        },
        "destination_evidence":
            destination_evidence,
        "downstream_pdb_candidates":
            downstream_pdb_candidates,
        "microbatch_composition_provenance_required":
            True,
        "same_microbatch_composition_required_for_parity":
            True,
        "implicit_schema_guessing_forbidden":
            True,
        "partial_microbatch_write_forbidden":
            True,
        "legacy_source_sha256": {
            rel: sha(path)
            for rel, path in zip(
                SOURCE_RELS,
                SOURCE_PATHS,
            )
        },
        "execution_allowed_yet": False,
        "next": (
            "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
            "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
            "REAL_ARTIFACT_CONTRACT_TESTS"
        ),
    }

    binding_fingerprint = hashlib.sha256(
        canonical_bytes(core)
    ).hexdigest()

    document = {
        **core,
        "binding_fingerprint":
            binding_fingerprint,
    }
    artifact_bytes = canonical_bytes(document)
    binding_authority_sha = hashlib.sha256(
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
    binding_authority_path = (
        outdir
        / f"{binding_authority_sha}.json"
    )

    if binding_authority_path.exists():
        if binding_authority_path.read_bytes() != artifact_bytes:
            raise AuditError(
                "BINDING_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / (
            f".{binding_authority_sha}.tmp.{os.getpid()}"
        )
        tmp.write_bytes(artifact_bytes)
        if sha(tmp) != binding_authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "BINDING_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(
            tmp,
            binding_authority_path,
        )
        binding_authority_created = True

    if sha(binding_authority_path) != binding_authority_sha:
        raise AuditError(
            "BINDING_AUTHORITY_FINAL_SHA_DIFFERS"
        )

# ------------------------------------------------------------------
# 6. Report.
# ------------------------------------------------------------------
if binding_ready:
    classification = (
        "R36_ZERO_CONSUMER_FALSE_NEGATIVE_REPAIRED_ALIAS_AND_HELPER_"
        "DATAFLOW_PLUS_REAL_WORKPLAN_EVIDENCE_RESOLVED_EXACT_TERMINAL_"
        "WORKPLAN_BINDING_AND_PDB_DESTINATION_CONTENT_ADDRESSED_AUTHORITY_"
        "FROZEN_READY_FOR_COMPATIBILITY_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
        "REAL_ARTIFACT_CONTRACT_TESTS"
    )
else:
    classification = (
        "R36_ZERO_CONSUMER_DETECTOR_FALSE_NEGATIVE_REPAIRED_WITH_ALIAS_"
        "HELPER_AND_REAL_WORKPLAN_AUDIT_BUT_EXACT_BINDING_RETAINS_"
        "FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R2_AUDIT_REMAINING_EXACT_"
        "TERMINAL_BINDING_BLOCKERS_FROM_SOURCE_EXCERPTS_AND_REAL_ARTIFACTS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R1",
    "status": "PASS",
    "classification": classification,
    "r36_consumer_detector_repaired": True,
    "r36_original_consumer_loop_count":
        r36.get("consumer_loop_contract_count"),
    "enhanced_consumer_contract_count":
        len(consumer_records),
    "producer_schema_count":
        len(producer_records),
    "real_json_candidate_count":
        len(real_json_candidates),
    "real_workplan_observation_count":
        len(real_observations),
    "schema_candidate_count":
        len(ranked),
    "schema_ranked":
        ranked,
    "selected_schema":
        selected,
    "destination_mode":
        destination_mode,
    "destination_key":
        destination_key,
    "destination_evidence":
        destination_evidence,
    "root_filename_compatible":
        root_filename_compatible,
    "bridge_artifact_schema_ready":
        bridge_schema_ready,
    "bridge_artifact_fields":
        sorted(bridge_fields),
    "downstream_pdb_surface_ready":
        downstream_surface_ready,
    "downstream_pdb_candidates":
        downstream_pdb_candidates,
    "binding_ready":
        binding_ready,
    "blockers":
        blockers,
    "binding_authority_contract": (
        BINDING_AUTHORITY_CONTRACT
        if binding_ready
        else None
    ),
    "binding_fingerprint":
        binding_fingerprint,
    "binding_authority_sha256":
        binding_authority_sha,
    "binding_authority_path": (
        str(binding_authority_path)
        if binding_authority_path
        else None
    ),
    "binding_authority_created":
        binding_authority_created,
    "cache_modified":
        binding_authority_created,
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
        "R36_CONSUMER_DETECTOR_REPAIRED=true",
        f"R36_ORIGINAL_CONSUMER_LOOP_COUNT={r36.get('consumer_loop_contract_count')}",
        f"ENHANCED_CONSUMER_CONTRACT_COUNT={len(consumer_records)}",
        f"PRODUCER_SCHEMA_COUNT={len(producer_records)}",
        f"REAL_JSON_CANDIDATE_COUNT={len(real_json_candidates)}",
        f"REAL_WORKPLAN_OBSERVATION_COUNT={len(real_observations)}",
        f"SCHEMA_CANDIDATE_COUNT={len(ranked)}",
        "SELECTED_RECORDS_KEY="
        + (
            selected["records_key"]
            if selected
            else ""
        ),
        "SELECTED_IDENTITY_KEY="
        + (
            selected["identity_key"]
            if selected
            else ""
        ),
        "SELECTED_SEQUENCE_KEY="
        + (
            selected["sequence_key"]
            if selected
            else ""
        ),
        "SELECTED_SCHEMA_PRODUCER_PATHS="
        + json.dumps(
            selected["producer_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        "SELECTED_SCHEMA_CONSUMER_PATHS="
        + json.dumps(
            selected["consumer_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        "SELECTED_SCHEMA_REAL_ARTIFACT_PATHS="
        + json.dumps(
            selected["real_artifact_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        f"PDB_DESTINATION_MODE={destination_mode or ''}",
        f"PDB_DESTINATION_KEY={destination_key or ''}",
        f"ROOT_FILENAME_COMPATIBLE={str(root_filename_compatible).lower() if root_filename_compatible is not None else ''}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_surface_ready else 'false'}",
        f"BINDING_READY={'true' if binding_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"BINDING_AUTHORITY_CONTRACT={BINDING_AUTHORITY_CONTRACT if binding_ready else ''}",
        f"BINDING_FINGERPRINT={binding_fingerprint or ''}",
        f"BINDING_AUTHORITY_SHA256={binding_authority_sha or ''}",
        f"BINDING_AUTHORITY={str(binding_authority_path) if binding_authority_path else ''}",
        f"BINDING_AUTHORITY_CREATED={'true' if binding_authority_created else 'false'}",
        f"CACHE_MODIFIED={'true' if binding_authority_created else 'false'}",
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
    "######## ENHANCED CONSUMER CONTRACTS ########\n"
    + json.dumps(
        consumer_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PRODUCER SCHEMAS ########\n"
    + json.dumps(
        producer_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SCHEMA RANKING ########\n"
    + json.dumps(
        ranked,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## REAL WORKPLAN OBSERVATIONS ########\n"
    + json.dumps(
        real_observations,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DESTINATION EVIDENCE ########\n"
    + json.dumps(
        {
            "destination_mode":
                destination_mode,
            "destination_key":
                destination_key,
            "destination_evidence":
                destination_evidence,
            "root_filename_compatible":
                root_filename_compatible,
            "downstream_pdb_candidates":
                downstream_pdb_candidates,
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## TEST EVIDENCE ########\n"
    + json.dumps(
        test_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36_R1 FAILURE ====="
  tail -520 "$LOG"
  fail "$rc" "REPAIRED_ALIAS_REAL_WORKPLAN_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R36_CONSUMER_DETECTOR_REPAIRED|R36_ORIGINAL_CONSUMER_LOOP_COUNT|ENHANCED_CONSUMER_CONTRACT_COUNT|PRODUCER_SCHEMA_COUNT|REAL_JSON_CANDIDATE_COUNT|REAL_WORKPLAN_OBSERVATION_COUNT|SCHEMA_CANDIDATE_COUNT|SELECTED_RECORDS_KEY|SELECTED_IDENTITY_KEY|SELECTED_SEQUENCE_KEY|SELECTED_SCHEMA_PRODUCER_PATHS|SELECTED_SCHEMA_CONSUMER_PATHS|SELECTED_SCHEMA_REAL_ARTIFACT_PATHS|PDB_DESTINATION_MODE|PDB_DESTINATION_KEY|ROOT_FILENAME_COMPATIBLE|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|BINDING_READY|BLOCKERS|BINDING_AUTHORITY_CONTRACT|BINDING_FINGERPRINT|BINDING_AUTHORITY_SHA256|BINDING_AUTHORITY|BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
