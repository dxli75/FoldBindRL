#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R2"
TMP_ROOT="/tmp/a_x"

R36R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R1_binding_audit.json"
R36R1_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R1_repair_alias_consumer_and_real_workplan_binding_audit.sh"
R36R1_SCRIPT_SHA="c69a0dddb7d825e0a2bcca80decab5a1f9d09fbb237401ec11dfbcefe7fb1dd8"

OLD_BINDING_SHA="4528f26e304b488afd92ef15101ce05079fcddf1f472bad277d2543456ae1ed7"
OLD_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${OLD_BINDING_SHA}.json"

R35_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R35_R1_resident_bridge_install.json"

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

REPORT="${TMP_ROOT}/${STAGE}_strict_workplan_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_strict_workplan_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_strict_workplan_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_strict_workplan_binding_excerpts.txt"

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
  "$R36R1_REPORT" "$R36R1_SCRIPT" "$OLD_BINDING" "$R35_REPORT" \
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

sha256sum "$R36R1_SCRIPT" | grep -q "^${R36R1_SCRIPT_SHA}  " \
  || fail 120 "R36_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$OLD_BINDING" | grep -q "^${OLD_BINDING_SHA}  " \
  || fail 120 "OLD_BINDING_AUTHORITY_SHA_DIFFERS"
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
  "$R36R1_REPORT" "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$R35_REPORT" \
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
    r36r1_report_s, old_binding_s, old_binding_sha,
    r35_report_s,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    strict_producers_json, strict_consumers_json, downstream_readers_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R1_REPORT = Path(r36r1_report_s).resolve()
OLD_BINDING = Path(old_binding_s).resolve()
R35_REPORT = Path(r35_report_s).resolve()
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
PDB_ROOT_PREF = (
    "pdb_root",
    "structure_root",
    "esmfold_root",
    "output_root",
    "monomer_root",
)
OUTPUT_DIR_PREF = (
    "output_dir",
    "output_root",
    "pdb_root",
    "structure_root",
)
WORKPLAN_TOP_HINTS = (
    "esmfold",
    "workplan",
    "request",
    "candidate",
    "sequence",
)
EXCLUDED_ARTIFACT_PATH_TOKENS = (
    "monomer_gate",
    "monomer_gates",
    "anchor_realization",
    "complex_interface",
    "interface_chemistry",
    "terminal_evaluation",
    "terminal_evaluations",
    "physics",
    "boltz",
)
RELEVANT_PATH_TOKENS = (
    "esmfold",
    "workplan",
    "structure_terminal",
    "mcts_portfolio",
    "terminal",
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
        args = (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
        for arg in args:
            aliases[arg.arg] = (f"${arg.arg}",)

    changed = True
    rounds = 0
    while changed and rounds < 10:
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


def consumer_contracts(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    helpers = helper_contracts(path)
    function_by_name = {
        node.name: node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }
    results = []

    for fn in function_by_name.values():
        aliases = build_aliases(fn)

        for node in ast.walk(fn):
            if not isinstance(node, (ast.For, ast.AsyncFor)):
                continue

            iter_path = resolve_path(node.iter, aliases)
            if iter_path is None:
                continue

            targets = target_names(node.target)
            if not targets:
                continue
            record_var = targets[-1]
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
                helper = function_by_name.get(called)
                contract = helpers.get(called)
                if helper is None or not contract:
                    continue

                helper_args = list(helper.args.posonlyargs) + list(helper.args.args)
                for index, arg_expr in enumerate(sub.args):
                    if index >= len(helper_args):
                        continue
                    if not isinstance(arg_expr, ast.Name):
                        continue
                    if arg_expr.id not in record_aliases:
                        continue

                    helper_arg = helper_args[index].arg
                    helper_keys = contract.get(helper_arg, set())
                    if helper_keys:
                        keys.update(helper_keys)
                        helper_evidence.append({
                            "helper": called,
                            "line": int(sub.lineno),
                            "argument": helper_arg,
                            "keys": sorted(helper_keys),
                        })

            if keys:
                results.append({
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn.name,
                    "line": int(node.lineno),
                    "iter_path": list(iter_path),
                    "records_key": iter_path[-1],
                    "record_variable": record_var,
                    "record_keys": sorted(keys),
                    "helper_evidence": helper_evidence,
                    "loop_excerpt": source_segment(text, node)[:8000],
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


def producer_schemas(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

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

        # Assignments with list/list-comp of dicts.
        for node in ast.walk(fn):
            if (
                not isinstance(node, ast.Assign)
                or len(node.targets) != 1
                or not isinstance(node.targets[0], ast.Name)
            ):
                continue
            var = node.targets[0].id
            value = node.value
            keys = set()

            if isinstance(value, ast.List):
                for elt in value.elts:
                    if isinstance(elt, ast.Dict):
                        keys.update(
                            literal_str(key)
                            for key in elt.keys
                            if literal_str(key) is not None
                        )
            elif isinstance(value, ast.ListComp) and isinstance(value.elt, ast.Dict):
                keys.update(
                    literal_str(key)
                    for key in value.elt.keys
                    if literal_str(key) is not None
                )

            if keys:
                list_vars[var].update(keys)

        # Top-level dict field that points at record list.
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
                    results.append({
                        "path": str(path.relative_to(PROJECT)),
                        "function": fn.name,
                        "line": int(node.lineno),
                        "records_key": records_key,
                        "record_keys": sorted(record_keys),
                        "source_variable": source_var,
                        "dict_excerpt": source_segment(text, node)[:6000],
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


def preferred(values: set[str], order: tuple[str, ...]) -> str | None:
    for item in order:
        if item in values:
            return item
    return None


def identity_sequence(keys: set[str]) -> tuple[str | None, str | None]:
    return (
        preferred(keys, IDENTITY_PREF),
        preferred(keys, SEQUENCE_PREF),
    )


def tests_for_sources(paths: Iterable[Path]) -> list[dict[str, Any]]:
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

    result = []
    for test in tests_root.rglob("*.py"):
        try:
            text = test.read_text(encoding="utf-8", errors="ignore")
            tree = ast.parse(text)
        except Exception:
            continue

        if not any(needle in text for needle in needles):
            continue

        keys = set()
        for node in ast.walk(tree):
            if isinstance(node, ast.Dict):
                for key in node.keys:
                    value = literal_str(key)
                    if value is not None:
                        keys.add(value)
            elif isinstance(node, ast.Subscript):
                value = literal_str(node.slice)
                if value is not None:
                    keys.add(value)

        result.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "keys": sorted(keys),
            "pdb_lines": [
                line.strip()
                for line in text.splitlines()
                if ".pdb" in line.lower()
            ][:40],
        })
    return result


def strict_real_json_candidates() -> list[Path]:
    roots = [
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ]
    results = []
    seen = set()
    cap = 2000

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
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
            if "workplan" not in low:
                continue
            if not any(token in low for token in RELEVANT_PATH_TOKENS):
                continue
            if any(token in low for token in EXCLUDED_ARTIFACT_PATH_TOKENS):
                continue

            resolved = str(path.resolve())
            if resolved in seen:
                continue
            seen.add(resolved)
            results.append(path.resolve())

    return results


def inspect_real_workplan(path: Path) -> list[dict[str, Any]]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return []
    if not isinstance(payload, dict):
        return []

    payload_keys = set(payload)
    semantic_blob = json.dumps(
        {
            "path": str(path),
            "keys": sorted(payload_keys),
            "string_values": [
                value
                for value in payload.values()
                if isinstance(value, str)
            ][:50],
        },
        sort_keys=True,
    ).lower()

    # Require a real workplan semantic signal, not just a coincidental filename.
    if not (
        "workplan" in semantic_blob
        or "esmfold" in semantic_blob
        or any(
            key in payload_keys
            for key in ("requests", "records", "candidates", "items")
        )
    ):
        return []

    observations = []
    for top_key, value in payload.items():
        if not isinstance(value, list) or not value:
            continue

        dict_items = [
            item
            for item in value
            if isinstance(item, dict)
        ]
        if not dict_items:
            continue

        common_keys = set(dict_items[0])
        union_keys = set(dict_items[0])
        for item in dict_items[1:100]:
            common_keys &= set(item)
            union_keys |= set(item)

        identity_key, sequence_key = identity_sequence(common_keys)
        if not identity_key or not sequence_key:
            continue

        pdb_path_key = preferred(common_keys, PDB_PATH_PREF)
        pdb_root_key = preferred(payload_keys, PDB_ROOT_PREF)
        output_dir_key = preferred(payload_keys, OUTPUT_DIR_PREF)

        examples = []
        for item in dict_items[:5]:
            examples.append({
                "identity": item.get(identity_key),
                "sequence_length": (
                    len(item.get(sequence_key))
                    if isinstance(item.get(sequence_key), str)
                    else None
                ),
                "record_pdb_path": (
                    item.get(pdb_path_key)
                    if pdb_path_key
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
            "output_dir_key": output_dir_key,
            "record_count": len(dict_items),
            "root_keys": sorted(payload_keys),
            "common_record_keys": sorted(common_keys),
            "union_record_keys": sorted(union_keys),
            "examples": examples,
        })

    return observations


def previous_authority_provenance_audit(
    r36r1: dict[str, Any],
    old_binding: dict[str, Any],
) -> dict[str, Any]:
    selected = r36r1.get("selected_schema") or {}
    producer_paths = selected.get("producer_paths") or []
    consumer_paths = selected.get("consumer_paths") or []
    real_paths = selected.get("real_artifact_paths") or []

    downstream_tokens = (
        "monomer_gate",
        "monomer_gates",
        "anchor_realization",
        "complex_interface",
        "interface_chemistry",
    )

    downstream_real_paths = [
        path
        for path in real_paths
        if any(token in path.lower() for token in downstream_tokens)
    ]

    strict_producer_set = set(STRICT_PRODUCER_RELS)
    selected_producer_is_strict = bool(
        producer_paths
        and all(path in strict_producer_set for path in producer_paths)
    )

    real_workplan_paths = [
        path
        for path in real_paths
        if "workplan" in path.lower()
    ]

    valid = bool(
        selected_producer_is_strict
        and consumer_paths
        and real_workplan_paths
    )

    reasons = []
    if not selected_producer_is_strict:
        reasons.append(
            "SELECTED_PRODUCER_IS_NOT_STRICT_ESMFOLD_WORKPLAN_PRODUCER"
        )
    if not consumer_paths:
        reasons.append(
            "SELECTED_SCHEMA_HAS_NO_CONSUMER_PATH_EVIDENCE"
        )
    if not real_workplan_paths:
        reasons.append(
            "SELECTED_REAL_ARTIFACT_EVIDENCE_CONTAINS_NO_WORKPLAN_PATH"
        )
    if downstream_real_paths:
        reasons.append(
            "DOWNSTREAM_RESULT_ARTIFACTS_CONTAMINATED_SCHEMA_RANKING"
        )

    old_binding_value = old_binding.get("binding") or {}
    report_binding = {
        "records_key": selected.get("records_key"),
        "identity_key": selected.get("identity_key"),
        "sequence_key": selected.get("sequence_key"),
        "pdb_path_key": (
            r36r1.get("destination_key")
            if r36r1.get("destination_mode") == "PDB_PATH_KEY"
            else None
        ),
        "pdb_root_key": (
            r36r1.get("destination_key")
            if r36r1.get("destination_mode") == "PDB_ROOT_KEY"
            else None
        ),
    }

    authority_matches_report = all(
        old_binding_value.get(key) == value
        for key, value in report_binding.items()
        if value is not None
    )

    return {
        "valid_for_production_use": valid,
        "supersession_required": not valid,
        "reasons": reasons,
        "selected_producer_paths": producer_paths,
        "selected_consumer_paths": consumer_paths,
        "selected_real_artifact_paths": real_paths,
        "downstream_real_artifact_paths": downstream_real_paths,
        "strict_producer_match": selected_producer_is_strict,
        "real_workplan_path_count": len(real_workplan_paths),
        "old_authority_binding_matches_r36r1_report":
            authority_matches_report,
    }


def source_filename_evidence(
    paths: Iterable[Path],
    identity_key: str | None,
) -> list[dict[str, Any]]:
    results = []
    for path in paths:
        text = path.read_text(encoding="utf-8", errors="ignore")
        for lineno, line in enumerate(text.splitlines(), 1):
            low = line.lower()
            if ".pdb" not in low:
                continue
            if (
                identity_key
                and identity_key not in line
                and "candidate_id" not in line
                and "request_id" not in line
            ):
                continue
            results.append({
                "path": str(path.relative_to(PROJECT)),
                "line": lineno,
                "text": line.strip(),
            })
    return results[:120]


# ------------------------------------------------------------------
# 1. Preconditions and old authority safety audit.
# ------------------------------------------------------------------
r36r1 = load_json(R36R1_REPORT)
old_binding = load_json(OLD_BINDING)
r35 = load_json(R35_REPORT)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)

if r36r1.get("status") != "PASS":
    raise AuditError("R36_R1_NOT_PASS")
if r36r1.get("binding_authority_sha256") != old_binding_sha:
    raise AuditError("R36_R1_OLD_BINDING_SHA_DIFFERS")
if r36r1.get("binding_ready") is not True:
    raise AuditError("R36_R1_BINDING_NOT_READY")
if r36r1.get("source_modified") is not False:
    raise AuditError("R36_R1_SOURCE_MODIFIED")

if r35.get("status") != "PASS":
    raise AuditError("R35_NOT_PASS")
if r35.get("bridge_unit_tests_pass") is not True:
    raise AuditError("R35_BRIDGE_TESTS_NOT_PASS")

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

old_provenance = previous_authority_provenance_audit(
    r36r1,
    old_binding,
)

# ------------------------------------------------------------------
# 2. Strict producer/consumer/test evidence.
# ------------------------------------------------------------------
strict_producers = []
for path in STRICT_PRODUCERS:
    strict_producers.extend(producer_schemas(path))

strict_consumers = []
for path in STRICT_CONSUMERS:
    strict_consumers.extend(consumer_contracts(path))

strict_tests = tests_for_sources(
    STRICT_PRODUCERS + STRICT_CONSUMERS
)

real_candidate_paths = strict_real_json_candidates()
real_workplans = []
for path in real_candidate_paths:
    real_workplans.extend(inspect_real_workplan(path))

# Build only from strict producer schemas.
schema_map: dict[tuple[str, str, str], dict[str, Any]] = {}

for producer in strict_producers:
    keys = set(producer["record_keys"])
    identity_key, sequence_key = identity_sequence(keys)
    if not identity_key or not sequence_key:
        continue

    triple = (
        producer["records_key"],
        identity_key,
        sequence_key,
    )
    rec = schema_map.setdefault(
        triple,
        {
            "records_key": triple[0],
            "identity_key": triple[1],
            "sequence_key": triple[2],
            "producer_evidence": [],
            "consumer_evidence": [],
            "test_evidence": [],
            "real_workplan_evidence": [],
        },
    )
    rec["producer_evidence"].append(producer)

for triple, rec in schema_map.items():
    records_key, identity_key, sequence_key = triple

    for consumer in strict_consumers:
        keys = set(consumer["record_keys"])
        if (
            consumer["records_key"] == records_key
            and identity_key in keys
            and sequence_key in keys
        ):
            rec["consumer_evidence"].append(consumer)

    for test in strict_tests:
        keys = set(test["keys"])
        if (
            records_key in keys
            and identity_key in keys
            and sequence_key in keys
        ):
            rec["test_evidence"].append(test)

    for obs in real_workplans:
        if (
            obs["records_key"] == records_key
            and obs["identity_key"] == identity_key
            and obs["sequence_key"] == sequence_key
        ):
            rec["real_workplan_evidence"].append(obs)

ranked = []
for rec in schema_map.values():
    producer_paths = sorted({
        row["path"]
        for row in rec["producer_evidence"]
    })
    consumer_paths = sorted({
        row["path"]
        for row in rec["consumer_evidence"]
    })
    test_paths = sorted({
        row["path"]
        for row in rec["test_evidence"]
    })
    real_paths = sorted({
        row["path"]
        for row in rec["real_workplan_evidence"]
    })

    score = (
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
        "real_workplan_paths": real_paths,
        "score": list(score),
    })

ranked.sort(
    key=lambda rec: (
        -rec["score"][0],
        -rec["score"][1],
        -rec["score"][2],
        -rec["score"][3],
        rec["records_key"],
        rec["identity_key"],
        rec["sequence_key"],
    )
)

selected = None
if ranked:
    top = ranked[0]
    top_score = tuple(top["score"])
    tied = [
        rec
        for rec in ranked
        if tuple(rec["score"]) == top_score
    ]

    # Strong production-binding rule:
    # exact strict producer + exact strict consumer + either real workplan or test.
    if (
        len(tied) == 1
        and top["producer_paths"]
        and top["consumer_paths"]
        and (
            top["real_workplan_paths"]
            or top["test_paths"]
        )
    ):
        selected = top

# ------------------------------------------------------------------
# 3. Exact PDB destination semantics for the selected *workplan*.
# ------------------------------------------------------------------
destination_mode = None
destination_key = None
destination_evidence = []
root_filename_compatible = None
bridge_contract_extension_required = False

if selected is not None:
    real_obs = selected["real_workplan_evidence"]

    direct_counter = Counter(
        obs["pdb_path_key"]
        for obs in real_obs
        if obs.get("pdb_path_key")
    )
    root_counter = Counter(
        obs["pdb_root_key"]
        for obs in real_obs
        if obs.get("pdb_root_key")
    )
    output_counter = Counter(
        obs["output_dir_key"]
        for obs in real_obs
        if obs.get("output_dir_key")
    )

    if direct_counter:
        key, count = direct_counter.most_common(1)[0]
        if list(direct_counter.values()).count(count) == 1:
            destination_mode = "PDB_PATH_KEY"
            destination_key = key
            root_filename_compatible = True
            destination_evidence.extend(
                obs
                for obs in real_obs
                if obs.get("pdb_path_key") == key
            )

    if destination_mode is None and root_counter:
        key, count = root_counter.most_common(1)[0]
        if list(root_counter.values()).count(count) == 1:
            destination_mode = "PDB_ROOT_KEY"
            destination_key = key
            destination_evidence.extend(
                obs
                for obs in real_obs
                if obs.get("pdb_root_key") == key
            )

    # Some legacy runners receive output directory outside the JSON workplan.
    if destination_mode is None and output_counter:
        key, count = output_counter.most_common(1)[0]
        if list(output_counter.values()).count(count) == 1:
            destination_mode = "EXTERNAL_OUTPUT_ROOT"
            destination_key = key
            destination_evidence.extend(
                obs
                for obs in real_obs
                if obs.get("output_dir_key") == key
            )
            bridge_contract_extension_required = True

    # Static fallback from strict producer/consumer/test key surfaces.
    if destination_mode is None:
        key_surface = set()
        for evidence in (
            selected["producer_evidence"]
            + selected["consumer_evidence"]
        ):
            key_surface.update(evidence.get("record_keys", []))
        for test in selected["test_evidence"]:
            key_surface.update(test.get("keys", []))

        direct = preferred(key_surface, PDB_PATH_PREF)
        root = preferred(key_surface, PDB_ROOT_PREF)
        output = preferred(key_surface, OUTPUT_DIR_PREF)

        if direct:
            destination_mode = "PDB_PATH_KEY"
            destination_key = direct
            root_filename_compatible = True
            destination_evidence.append({
                "mode": "STRICT_STATIC_DIRECT_PATH",
                "key": direct,
            })
        elif root:
            destination_mode = "PDB_ROOT_KEY"
            destination_key = root
            destination_evidence.append({
                "mode": "STRICT_STATIC_ROOT",
                "key": root,
            })
        elif output:
            destination_mode = "EXTERNAL_OUTPUT_ROOT"
            destination_key = output
            bridge_contract_extension_required = True
            destination_evidence.append({
                "mode": "STRICT_STATIC_EXTERNAL_OUTPUT_ROOT",
                "key": output,
            })

    # Prove <root>/<identity>.pdb where root mode is used.
    if destination_mode == "PDB_ROOT_KEY":
        filename_evidence = source_filename_evidence(
            STRICT_CONSUMERS,
            selected["identity_key"],
        )
        incompatible = (
            "_esmfold.pdb",
            "_fold.pdb",
            "_monomer.pdb",
            "-esmfold.pdb",
        )
        if filename_evidence:
            if any(
                token in rec["text"].lower()
                for rec in filename_evidence
                for token in incompatible
            ):
                root_filename_compatible = False
            else:
                root_filename_compatible = True
            destination_evidence.extend(filename_evidence)

# ------------------------------------------------------------------
# 4. Downstream artifact compatibility is checked separately from workplan
# schema selection so downstream results can never define the workplan schema.
# ------------------------------------------------------------------
downstream_keys = set()
downstream_profiles = []
for path in DOWNSTREAM_READERS:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    keys = set()

    for node in ast.walk(tree):
        if isinstance(node, ast.Dict):
            for key_node in node.keys:
                key = literal_str(key_node)
                if key is not None:
                    keys.add(key)
        elif isinstance(node, ast.Subscript):
            key = literal_str(node.slice)
            if key is not None:
                keys.add(key)
        elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
            if node.func.attr in {"get", "pop", "setdefault"} and node.args:
                key = literal_str(node.args[0])
                if key is not None:
                    keys.add(key)

    downstream_keys.update(keys)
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
    profile["pdb_related_keys"]
    for profile in downstream_profiles
)

bridge_text = BRIDGE.read_text(encoding="utf-8", errors="ignore")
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
bridge_artifact_schema_ready = len(bridge_fields) == 6

# ------------------------------------------------------------------
# 5. Corrected binding authority. Old v1 is never mutated/deleted.
# ------------------------------------------------------------------
blockers = []

if old_provenance["valid_for_production_use"]:
    # This would be surprising given the R36_R1 evidence, but keep fail-closed.
    blockers.append(
        "OLD_BINDING_AUTHORITY_UNEXPECTEDLY_PASSES_STRICT_PROVENANCE_AUDIT"
    )

if selected is None:
    blockers.append(
        "STRICT_ESMFOLD_WORKPLAN_SCHEMA_NOT_UNIQUELY_RESOLVED"
    )
if destination_mode is None or destination_key is None:
    blockers.append(
        "STRICT_ESMFOLD_PDB_DESTINATION_NOT_RESOLVED"
    )
if (
    destination_mode == "PDB_ROOT_KEY"
    and root_filename_compatible is not True
):
    blockers.append(
        "STRICT_ROOTED_PDB_FILENAME_COMPATIBILITY_NOT_PROVEN"
    )
if bridge_contract_extension_required:
    blockers.append(
        "RESIDENT_BRIDGE_REQUIRES_EXTERNAL_OUTPUT_ROOT_EXTENSION"
    )
if not bridge_artifact_schema_ready:
    blockers.append(
        "RESIDENT_BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE"
    )
if not downstream_pdb_surface_ready:
    blockers.append(
        "DOWNSTREAM_PDB_SURFACE_NOT_READY"
    )

corrected_binding_ready = len(blockers) == 0

new_authority_path = None
new_authority_sha = None
new_fingerprint = None
new_authority_created = False

if corrected_binding_ready:
    assert selected is not None
    assert destination_mode in {"PDB_PATH_KEY", "PDB_ROOT_KEY"}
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
        "contract": CORRECTED_CONTRACT,
        "supersedes_binding_authority_sha256":
            old_binding_sha,
        "superseded_authority_not_for_production_use":
            True,
        "supersession_reasons":
            old_provenance["reasons"],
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
        "strict_workplan_producer_paths":
            selected["producer_paths"],
        "strict_workplan_consumer_paths":
            selected["consumer_paths"],
        "strict_real_workplan_paths":
            selected["real_workplan_paths"],
        "strict_test_paths":
            selected["test_paths"],
        "destination_evidence":
            destination_evidence,
        "downstream_pdb_profiles":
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
        "source_sha256": {
            str(path.relative_to(PROJECT)):
                sha(path)
            for path in (
                STRICT_PRODUCERS
                + STRICT_CONSUMERS
                + DOWNSTREAM_READERS
            )
        },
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
                "CORRECTED_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / (
            f".{new_authority_sha}.tmp.{os.getpid()}"
        )
        tmp.write_bytes(artifact_bytes)
        if sha(tmp) != new_authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "CORRECTED_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(
            tmp,
            new_authority_path,
        )
        new_authority_created = True

    if sha(new_authority_path) != new_authority_sha:
        raise AuditError(
            "CORRECTED_AUTHORITY_FINAL_SHA_DIFFERS"
        )

# ------------------------------------------------------------------
# 6. Classification.
# ------------------------------------------------------------------
if corrected_binding_ready:
    classification = (
        "R36_R1_DOWNSTREAM_RESULTS_SCHEMA_FALSE_BINDING_CAUGHT_"
        "OLD_V1_AUTHORITY_SUPERSEDED_WITHOUT_MUTATION_STRICT_ESMFOLD_"
        "WORKPLAN_PRODUCER_CONSUMER_REAL_ARTIFACT_CONTRACT_RESOLVED_"
        "CORRECTED_V2_AUTHORITY_FROZEN_READY_FOR_R37"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
        "REAL_ARTIFACT_CONTRACT_TESTS"
    )
elif bridge_contract_extension_required and selected is not None:
    classification = (
        "R36_R1_DOWNSTREAM_RESULTS_SCHEMA_FALSE_BINDING_CAUGHT_"
        "OLD_V1_AUTHORITY_NOT_FOR_PRODUCTION_USE_STRICT_ESMFOLD_WORKPLAN_"
        "SCHEMA_RESOLVED_BUT_RESIDENT_BRIDGE_NEEDS_EXTERNAL_OUTPUT_ROOT_"
        "EXTENSION_BEFORE_CORRECTED_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_ESMFOLD_"
        "RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_WITH_TESTS"
    )
else:
    classification = (
        "R36_R1_DOWNSTREAM_RESULTS_SCHEMA_FALSE_BINDING_CAUGHT_"
        "OLD_V1_AUTHORITY_NOT_FOR_PRODUCTION_USE_STRICT_ESMFOLD_WORKPLAN_"
        "AUDIT_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R3_AUDIT_REMAINING_STRICT_"
        "ESMFOLD_WORKPLAN_BINDING_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R2",
    "status": "PASS",
    "classification": classification,
    "old_binding_authority_sha256":
        old_binding_sha,
    "old_binding_authority_mutated":
        False,
    "old_binding_authority_provenance":
        old_provenance,
    "old_binding_authority_valid_for_production_use":
        old_provenance["valid_for_production_use"],
    "old_binding_authority_supersession_required":
        old_provenance["supersession_required"],
    "strict_producer_schema_count":
        len(strict_producers),
    "strict_consumer_contract_count":
        len(strict_consumers),
    "strict_test_count":
        len(strict_tests),
    "strict_real_json_candidate_count":
        len(real_candidate_paths),
    "strict_real_workplan_observation_count":
        len(real_workplans),
    "strict_schema_candidate_count":
        len(ranked),
    "strict_schema_ranked":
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
    "bridge_contract_extension_required":
        bridge_contract_extension_required,
    "bridge_artifact_schema_ready":
        bridge_artifact_schema_ready,
    "downstream_pdb_surface_ready":
        downstream_pdb_surface_ready,
    "corrected_binding_ready":
        corrected_binding_ready,
    "blockers":
        blockers,
    "corrected_binding_authority_contract": (
        CORRECTED_CONTRACT
        if corrected_binding_ready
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
        f"OLD_BINDING_AUTHORITY_SHA256={old_binding_sha}",
        "OLD_BINDING_AUTHORITY_MUTATED=false",
        f"OLD_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE={'true' if old_provenance['valid_for_production_use'] else 'false'}",
        f"OLD_BINDING_AUTHORITY_SUPERSESSION_REQUIRED={'true' if old_provenance['supersession_required'] else 'false'}",
        "OLD_BINDING_AUTHORITY_INVALID_REASONS="
        + json.dumps(
            old_provenance["reasons"],
            separators=(",", ":"),
        ),
        f"STRICT_PRODUCER_SCHEMA_COUNT={len(strict_producers)}",
        f"STRICT_CONSUMER_CONTRACT_COUNT={len(strict_consumers)}",
        f"STRICT_TEST_COUNT={len(strict_tests)}",
        f"STRICT_REAL_JSON_CANDIDATE_COUNT={len(real_candidate_paths)}",
        f"STRICT_REAL_WORKPLAN_OBSERVATION_COUNT={len(real_workplans)}",
        f"STRICT_SCHEMA_CANDIDATE_COUNT={len(ranked)}",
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
        "SELECTED_STRICT_PRODUCER_PATHS="
        + json.dumps(
            selected["producer_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        "SELECTED_STRICT_CONSUMER_PATHS="
        + json.dumps(
            selected["consumer_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        "SELECTED_REAL_WORKPLAN_PATHS="
        + json.dumps(
            selected["real_workplan_paths"]
            if selected
            else [],
            separators=(",", ":"),
        ),
        f"PDB_DESTINATION_MODE={destination_mode or ''}",
        f"PDB_DESTINATION_KEY={destination_key or ''}",
        f"ROOT_FILENAME_COMPATIBLE={str(root_filename_compatible).lower() if root_filename_compatible is not None else ''}",
        f"BRIDGE_CONTRACT_EXTENSION_REQUIRED={'true' if bridge_contract_extension_required else 'false'}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_artifact_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_pdb_surface_ready else 'false'}",
        f"CORRECTED_BINDING_READY={'true' if corrected_binding_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"CORRECTED_BINDING_AUTHORITY_CONTRACT={CORRECTED_CONTRACT if corrected_binding_ready else ''}",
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
    "######## OLD V1 AUTHORITY PROVENANCE AUDIT ########\n"
    + json.dumps(
        old_provenance,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT PRODUCER SCHEMAS ########\n"
    + json.dumps(
        strict_producers,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT CONSUMER CONTRACTS ########\n"
    + json.dumps(
        strict_consumers,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT SCHEMA RANKING ########\n"
    + json.dumps(
        ranked,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT REAL WORKPLANS ########\n"
    + json.dumps(
        real_workplans,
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
            "bridge_contract_extension_required":
                bridge_contract_extension_required,
            "downstream_profiles":
                downstream_profiles,
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT TEST EVIDENCE ########\n"
    + json.dumps(
        strict_tests,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36_R2 FAILURE ====="
  tail -540 "$LOG"
  fail "$rc" "STRICT_ESMFOLD_WORKPLAN_SUPERSESSION_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|OLD_BINDING_AUTHORITY_SHA256|OLD_BINDING_AUTHORITY_MUTATED|OLD_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|OLD_BINDING_AUTHORITY_SUPERSESSION_REQUIRED|OLD_BINDING_AUTHORITY_INVALID_REASONS|STRICT_PRODUCER_SCHEMA_COUNT|STRICT_CONSUMER_CONTRACT_COUNT|STRICT_TEST_COUNT|STRICT_REAL_JSON_CANDIDATE_COUNT|STRICT_REAL_WORKPLAN_OBSERVATION_COUNT|STRICT_SCHEMA_CANDIDATE_COUNT|SELECTED_RECORDS_KEY|SELECTED_IDENTITY_KEY|SELECTED_SEQUENCE_KEY|SELECTED_STRICT_PRODUCER_PATHS|SELECTED_STRICT_CONSUMER_PATHS|SELECTED_REAL_WORKPLAN_PATHS|PDB_DESTINATION_MODE|PDB_DESTINATION_KEY|ROOT_FILENAME_COMPATIBLE|BRIDGE_CONTRACT_EXTENSION_REQUIRED|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|CORRECTED_BINDING_READY|BLOCKERS|CORRECTED_BINDING_AUTHORITY_CONTRACT|CORRECTED_BINDING_FINGERPRINT|CORRECTED_BINDING_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY|CORRECTED_BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
