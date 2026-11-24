#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36"
TMP_ROOT="/tmp/a_x"

R35_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R35_R1_resident_bridge_install.json"
R35_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R35_R1_repair_deps_json_unbound_and_resume_bridge_install.sh"
R35_SCRIPT_SHA="9ff452d22480d202057e6c9256e3f9f00afc301aef5ca7c036f6927a612138c1"

R34_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R34_adapter_resident_terminal_binding.json"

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

# Exact legacy producer/runner/downstream surfaces.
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

REPORT="${TMP_ROOT}/${STAGE}_exact_binding_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_binding_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_binding_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_exact_binding_audit_excerpts.txt"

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
  "$R35_REPORT" "$R35_SCRIPT" "$R34_REPORT" "$AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R35_SCRIPT" | grep -q "^${R35_SCRIPT_SHA}  " \
  || fail 120 "R35_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "RESIDENT_BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "RESIDENT_BRIDGE_TEST_SHA_DIFFERS"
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
  "$R35_REPORT" "$R34_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" \
  "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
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
    r35_report_s, r34_report_s,
    authority_s, authority_sha,
    bridge_s, bridge_sha,
    bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    sources_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R35_REPORT = Path(r35_report_s).resolve()
R34_REPORT = Path(r34_report_s).resolve()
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

AUTHORITY_CONTRACT = "terminal-esmfold-resident-binding-authority-v1"

RECORDS_HINTS = (
    "requests",
    "records",
    "items",
    "candidates",
    "work_items",
    "terminal_requests",
)
IDENTITY_HINTS = (
    "candidate_id",
    "request_id",
    "record_id",
    "terminal_id",
    "terminal_key",
    "candidate",
    "name",
)
SEQUENCE_HINTS = (
    "sequence",
    "binder_sequence",
    "seq",
)
PDB_PATH_HINTS = (
    "pdb_path",
    "structure_path",
    "monomer_pdb_path",
    "esmfold_pdb_path",
    "output_pdb_path",
)
PDB_ROOT_HINTS = (
    "pdb_root",
    "structure_root",
    "esmfold_root",
    "output_root",
    "monomer_root",
)
PDB_ARTIFACT_HINTS = (
    "pdb_sha256",
    "pdb_path",
    "pdb_root",
    "structure_sha256",
    "esmfold_run_artifact",
    "esmfold_run_artifact_sha256",
    "esmfold_run_sha256",
)
SEQUENCE_FIELD_EXACT_PREFERENCE = ("sequence", "binder_sequence", "seq")
IDENTITY_FIELD_EXACT_PREFERENCE = (
    "candidate_id", "request_id", "record_id", "terminal_id", "terminal_key"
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


def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        return (ast.get_source_segment(text, node) or "").strip()
    except Exception:
        return ""


def literal_str(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


def key_accesses_on_name(node: ast.AST, variable: str) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Subscript) and isinstance(sub.value, ast.Name):
            if sub.value.id != variable:
                continue
            key = literal_str(sub.slice)
            if key is not None:
                keys.add(key)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if not isinstance(sub.func.value, ast.Name):
                continue
            if sub.func.value.id != variable:
                continue
            if sub.func.attr not in {"get", "pop", "setdefault"}:
                continue
            if sub.args:
                key = literal_str(sub.args[0])
                if key is not None:
                    keys.add(key)
    return keys


def direct_key_from_expr(expr: ast.AST) -> str | None:
    # workplan["requests"]
    if isinstance(expr, ast.Subscript):
        return literal_str(expr.slice)

    # workplan.get("requests", [])
    if isinstance(expr, ast.Call) and isinstance(expr.func, ast.Attribute):
        if expr.func.attr == "get" and expr.args:
            return literal_str(expr.args[0])

    return None


def target_names(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, (ast.Tuple, ast.List)):
        result = []
        for elt in node.elts:
            result.extend(target_names(elt))
        return result
    return []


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


def producer_schema_candidates(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        list_vars: dict[str, set[str]] = defaultdict(set)

        # x = []
        for node in ast.walk(fn):
            if isinstance(node, ast.Assign) and len(node.targets) == 1:
                if (
                    isinstance(node.targets[0], ast.Name)
                    and isinstance(node.value, ast.List)
                    and not node.value.elts
                ):
                    list_vars[node.targets[0].id]

        # x.append({...})
        for node in ast.walk(fn):
            if not isinstance(node, ast.Call):
                continue
            if not isinstance(node.func, ast.Attribute):
                continue
            if node.func.attr != "append":
                continue
            if not isinstance(node.func.value, ast.Name):
                continue
            var = node.func.value.id
            if not node.args or not isinstance(node.args[0], ast.Dict):
                continue
            keys = {
                literal_str(key)
                for key in node.args[0].keys
                if literal_str(key) is not None
            }
            list_vars[var].update(keys)

        # records = [{...}, ...] or list comprehension with dict result.
        for node in ast.walk(fn):
            if not isinstance(node, ast.Assign) or len(node.targets) != 1:
                continue
            if not isinstance(node.targets[0], ast.Name):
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

        # Find dict literals mapping top-level key -> list variable.
        for node in ast.walk(fn):
            if not isinstance(node, ast.Dict):
                continue
            for key_node, value_node in zip(node.keys, node.values):
                top_key = literal_str(key_node)
                if top_key is None:
                    continue

                record_keys: set[str] = set()
                list_var = None

                if isinstance(value_node, ast.Name) and value_node.id in list_vars:
                    list_var = value_node.id
                    record_keys = set(list_vars[list_var])

                elif isinstance(value_node, ast.List):
                    for elt in value_node.elts:
                        if isinstance(elt, ast.Dict):
                            record_keys.update(
                                literal_str(key)
                                for key in elt.keys
                                if literal_str(key) is not None
                            )

                elif (
                    isinstance(value_node, ast.ListComp)
                    and isinstance(value_node.elt, ast.Dict)
                ):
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
                        "records_key": top_key,
                        "record_keys": sorted(record_keys),
                        "list_variable": list_var,
                        "dict_excerpt": source_segment(text, node)[:4000],
                    })

    # Deduplicate.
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


def consumer_loop_contracts(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        for node in ast.walk(fn):
            if not isinstance(node, (ast.For, ast.AsyncFor)):
                continue
            vars_ = target_names(node.target)
            if len(vars_) != 1:
                continue
            record_var = vars_[0]
            records_key = direct_key_from_expr(node.iter)
            if records_key is None:
                continue

            record_keys = key_accesses_on_name(node, record_var)
            if not record_keys:
                continue

            results.append({
                "path": str(path.relative_to(PROJECT)),
                "function": fn.name,
                "line": int(node.lineno),
                "record_variable": record_var,
                "records_key": records_key,
                "record_keys": sorted(record_keys),
                "loop_excerpt": source_segment(text, node)[:7000],
            })

    return results


def top_level_key_accesses(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    for fn in [
        n for n in ast.walk(tree)
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        variable_counts: Counter[str] = Counter()
        variable_keys: dict[str, set[str]] = defaultdict(set)

        for node in ast.walk(fn):
            if isinstance(node, ast.Subscript) and isinstance(node.value, ast.Name):
                key = literal_str(node.slice)
                if key is not None:
                    variable_counts[node.value.id] += 1
                    variable_keys[node.value.id].add(key)

            elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                if (
                    isinstance(node.func.value, ast.Name)
                    and node.func.attr in {"get", "pop", "setdefault"}
                    and node.args
                ):
                    key = literal_str(node.args[0])
                    if key is not None:
                        variable_counts[node.func.value.id] += 1
                        variable_keys[node.func.value.id].add(key)

        for variable, keys in variable_keys.items():
            results.append({
                "path": str(path.relative_to(PROJECT)),
                "function": fn.name,
                "variable": variable,
                "access_count": variable_counts[variable],
                "keys": sorted(keys),
            })

    return results


def filename_templates(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    for node in ast.walk(tree):
        segment = source_segment(text, node)
        if not segment:
            continue
        low = segment.lower()
        if ".pdb" not in low:
            continue
        if not isinstance(
            node,
            (
                ast.JoinedStr,
                ast.BinOp,
                ast.Call,
                ast.Assign,
                ast.AnnAssign,
            ),
        ):
            continue
        if len(segment) > 2200:
            continue
        results.append({
            "path": str(path.relative_to(PROJECT)),
            "line": int(getattr(node, "lineno", 0)),
            "text": segment,
        })

    # Dedup exact excerpts.
    seen = set()
    unique = []
    for rec in results:
        key = (rec["path"], rec["line"], rec["text"])
        if key not in seen:
            seen.add(key)
            unique.append(rec)
    return unique[:80]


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

    results = []
    for test in tests_root.rglob("*.py"):
        text = test.read_text(encoding="utf-8", errors="ignore")
        if not any(needle in text for needle in needles):
            continue
        keys = sorted(all_string_keys(ast.parse(text)))
        pdb_lines = [
            line.strip()
            for line in text.splitlines()
            if ".pdb" in line.lower()
        ][:30]
        results.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "keys": keys,
            "pdb_lines": pdb_lines,
        })
    return results


def preferred_exact(
    values: set[str],
    preference: tuple[str, ...],
) -> str | None:
    for preferred in preference:
        if preferred in values:
            return preferred
    return None


def hint_values(
    values: set[str],
    hints: tuple[str, ...],
) -> list[str]:
    exact = [value for value in values if value in hints]
    partial = [
        value
        for value in values
        if value not in exact
        and any(hint in value.lower() for hint in hints)
    ]
    return exact + sorted(partial)


def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "keys": sorted(all_string_keys(tree)),
        "producer_schemas": producer_schema_candidates(path),
        "consumer_loops": consumer_loop_contracts(path),
        "top_level_accesses": top_level_key_accesses(path),
        "pdb_filename_templates": filename_templates(path),
    }


# ---------------------------------------------------------------------------
# 1. Preconditions.
# ---------------------------------------------------------------------------
r35 = load_json(R35_REPORT)
r34 = load_json(R34_REPORT)
authority = load_json(AUTHORITY)

if r35.get("status") != "PASS":
    raise AuditError("R35_R1_NOT_PASS")
for key in (
    "bridge_unit_tests_pass",
    "schema_explicit_binding_ready",
    "implicit_schema_guessing_forbidden",
    "atomic_pdb_persistence_ready",
    "microbatch_composition_provenance_ready",
    "partial_microbatch_write_forbidden",
    "adapter_predict_binding_ready",
    "authority_bound",
    "legacy_cli_sources_unchanged",
    "core_terminal_sources_unchanged",
):
    if r35.get(key) is not True:
        raise AuditError(f"R35_REQUIRED_PROOF_FALSE:{key}")
if r35.get("production_execution_allowed") is not False:
    raise AuditError("R35_PRODUCTION_EXECUTION_UNEXPECTEDLY_ALLOWED")

if r34.get("status") != "PASS":
    raise AuditError("R34_NOT_PASS")
if r34.get("contract_ready") is not True:
    raise AuditError("R34_CONTRACT_NOT_READY")
if r34.get("blockers") != []:
    raise AuditError("R34_BLOCKERS_PRESENT")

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

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise AuditError("ESMFOLD_PROTOCOL_DIFFERS")

r34_sha_map = r34.get("source_sha256") or {}
for rel, path in zip(SOURCE_RELS, SOURCE_PATHS):
    expected = r34_sha_map.get(rel)
    if expected and sha(path) != expected:
        raise AuditError(f"LEGACY_SOURCE_CHANGED_SINCE_R34:{rel}")

# ---------------------------------------------------------------------------
# 2. Exact source/test evidence.
# ---------------------------------------------------------------------------
profiles = {
    rel: source_profile(path)
    for rel, path in zip(SOURCE_RELS, SOURCE_PATHS)
}

producer_records = [
    rec
    for profile in profiles.values()
    for rec in profile["producer_schemas"]
]
consumer_records = [
    rec
    for profile in profiles.values()
    for rec in profile["consumer_loops"]
]
filename_records = [
    rec
    for profile in profiles.values()
    for rec in profile["pdb_filename_templates"]
]
test_records = tests_for_sources(SOURCE_PATHS)

# Match producer and consumer on exact records_key.
pairings = []
for producer in producer_records:
    for consumer in consumer_records:
        if producer["records_key"] != consumer["records_key"]:
            continue

        producer_keys = set(producer["record_keys"])
        consumer_keys = set(consumer["record_keys"])
        overlap = producer_keys & consumer_keys
        if not overlap:
            continue

        sequence_key = preferred_exact(
            overlap,
            SEQUENCE_FIELD_EXACT_PREFERENCE,
        )
        identity_key = preferred_exact(
            overlap,
            IDENTITY_FIELD_EXACT_PREFERENCE,
        )

        if sequence_key is None:
            sequence_candidates = hint_values(
                overlap,
                SEQUENCE_HINTS,
            )
            if len(sequence_candidates) == 1:
                sequence_key = sequence_candidates[0]

        if identity_key is None:
            identity_candidates = hint_values(
                overlap,
                IDENTITY_HINTS,
            )
            if len(identity_candidates) == 1:
                identity_key = identity_candidates[0]

        if sequence_key and identity_key:
            pairings.append({
                "records_key": producer["records_key"],
                "identity_key": identity_key,
                "sequence_key": sequence_key,
                "producer": producer,
                "consumer": consumer,
                "producer_consumer_overlap": sorted(overlap),
            })

# Group by exact schema triple.
schema_groups: dict[tuple[str, str, str], list[dict[str, Any]]] = defaultdict(list)
for pairing in pairings:
    key = (
        pairing["records_key"],
        pairing["identity_key"],
        pairing["sequence_key"],
    )
    schema_groups[key].append(pairing)

schema_ranked = sorted(
    (
        {
            "records_key": key[0],
            "identity_key": key[1],
            "sequence_key": key[2],
            "evidence_count": len(rows),
            "distinct_producers": sorted({
                row["producer"]["path"] + "::" + row["producer"]["function"]
                for row in rows
            }),
            "distinct_consumers": sorted({
                row["consumer"]["path"] + "::" + row["consumer"]["function"]
                for row in rows
            }),
            "evidence": rows,
        }
        for key, rows in schema_groups.items()
    ),
    key=lambda rec: (
        -len(rec["distinct_consumers"]),
        -len(rec["distinct_producers"]),
        -rec["evidence_count"],
        rec["records_key"],
        rec["identity_key"],
        rec["sequence_key"],
    ),
)

selected_schema = None
if schema_ranked:
    top = schema_ranked[0]
    top_score = (
        len(top["distinct_consumers"]),
        len(top["distinct_producers"]),
        top["evidence_count"],
    )
    tied = [
        rec for rec in schema_ranked
        if (
            len(rec["distinct_consumers"]),
            len(rec["distinct_producers"]),
            rec["evidence_count"],
        ) == top_score
    ]
    if len(tied) == 1:
        selected_schema = top

# ---------------------------------------------------------------------------
# 3. Resolve PDB destination semantics and downstream compatibility.
# ---------------------------------------------------------------------------
all_top_keys = set()
for profile in profiles.values():
    all_top_keys.update(profile["keys"])

pdb_path_candidates = hint_values(
    all_top_keys,
    PDB_PATH_HINTS,
)
pdb_root_candidates = hint_values(
    all_top_keys,
    PDB_ROOT_HINTS,
)

# Stronger evidence from tests and .pdb source templates.
test_keys = set()
for rec in test_records:
    test_keys.update(rec["keys"])

test_pdb_path_candidates = hint_values(
    test_keys,
    PDB_PATH_HINTS,
)
test_pdb_root_candidates = hint_values(
    test_keys,
    PDB_ROOT_HINTS,
)

# Downstream artifact keys prove whether consumers use direct PDB paths or roots.
downstream_rels = {
    "scripts/data/evaluate_mcts_portfolio_monomer_gate.py",
    "scripts/data/evaluate_production_monomer_gate.py",
    "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
    "scripts/data/cache_production_terminal_evaluations.py",
}
downstream_keys = set()
for rel in downstream_rels:
    profile = profiles[rel]
    downstream_keys.update(profile["keys"])

downstream_pdb_path_candidates = hint_values(
    downstream_keys,
    PDB_PATH_HINTS,
)
downstream_pdb_root_candidates = hint_values(
    downstream_keys,
    PDB_ROOT_HINTS,
)
downstream_artifact_candidates = hint_values(
    downstream_keys,
    PDB_ARTIFACT_HINTS,
)

destination_mode = None
destination_key = None
destination_evidence = []

# Prefer a direct PDB path only when it is present in source + downstream/tests.
for key in pdb_path_candidates:
    if (
        key in downstream_pdb_path_candidates
        or key in test_pdb_path_candidates
    ):
        destination_mode = "PDB_PATH_KEY"
        destination_key = key
        destination_evidence.append(
            f"direct-path:{key}"
        )
        break

# Otherwise resolve a root key.
if destination_mode is None:
    for key in pdb_root_candidates:
        if (
            key in downstream_pdb_root_candidates
            or key in test_pdb_root_candidates
        ):
            destination_mode = "PDB_ROOT_KEY"
            destination_key = key
            destination_evidence.append(
                f"root:{key}"
            )
            break

# If no cross-source direct proof, a unique exact conventional key in source
# plus a PDB filename template can still prove the legacy root/path contract.
if destination_mode is None:
    exact_path = [
        key for key in pdb_path_candidates
        if key == "pdb_path"
    ]
    exact_root = [
        key for key in pdb_root_candidates
        if key == "pdb_root"
    ]
    if len(exact_path) == 1 and filename_records:
        destination_mode = "PDB_PATH_KEY"
        destination_key = "pdb_path"
        destination_evidence.append(
            "exact-source-key:pdb_path+filename-template"
        )
    elif len(exact_root) == 1 and filename_records:
        destination_mode = "PDB_ROOT_KEY"
        destination_key = "pdb_root"
        destination_evidence.append(
            "exact-source-key:pdb_root+filename-template"
        )

# Determine whether legacy naming is compatible with bridge rooted default:
# <pdb_root>/<record_id>.pdb. Do not guess if templates are ambiguous.
root_filename_compatible = None
filename_binding_evidence = []
if (
    destination_mode == "PDB_ROOT_KEY"
    and selected_schema is not None
):
    identity_key = selected_schema["identity_key"]
    relevant_templates = [
        rec for rec in filename_records
        if ".pdb" in rec["text"].lower()
    ]
    positive = [
        rec for rec in relevant_templates
        if (
            identity_key in rec["text"]
            or "candidate_id" in rec["text"]
            or "request_id" in rec["text"]
        )
    ]
    filename_binding_evidence = positive

    if positive:
        # Fail closed on obvious suffix/prefix transformations.
        incompatible_tokens = (
            "_esmfold.pdb",
            "_fold.pdb",
            "_monomer.pdb",
            "-esmfold.pdb",
        )
        if any(
            token in rec["text"].lower()
            for rec in positive
            for token in incompatible_tokens
        ):
            root_filename_compatible = False
        else:
            root_filename_compatible = True

if destination_mode == "PDB_PATH_KEY":
    root_filename_compatible = True

# Current bridge artifact evidence.
bridge_text = BRIDGE.read_text(
    encoding="utf-8",
    errors="ignore",
)
bridge_required_fields = {
    "record_id",
    "sequence_sha256",
    "microbatch_composition_sha256",
    "pdb_path",
    "pdb_sha256",
    "pdb_size_bytes",
}
bridge_fields_present = {
    field
    for field in bridge_required_fields
    if field in bridge_text
}

bridge_artifact_schema_ready = (
    bridge_fields_present == bridge_required_fields
)

# Downstream compatibility requires at least one PDB path/root/artifact surface
# in the existing monomer/evaluation chain.
downstream_pdb_surface_ready = bool(
    downstream_pdb_path_candidates
    or downstream_pdb_root_candidates
    or downstream_artifact_candidates
)

# ---------------------------------------------------------------------------
# 4. Freeze exact binding authority only when all pieces are resolved.
# ---------------------------------------------------------------------------
blockers = []

if selected_schema is None:
    blockers.append(
        "EXACT_RECORDS_IDENTITY_SEQUENCE_SCHEMA_NOT_UNIQUELY_RESOLVED"
    )
if destination_mode is None or destination_key is None:
    blockers.append(
        "EXACT_PDB_DESTINATION_KEY_NOT_RESOLVED"
    )
if destination_mode == "PDB_ROOT_KEY" and root_filename_compatible is not True:
    blockers.append(
        "ROOTED_PDB_FILENAME_COMPATIBILITY_NOT_PROVEN"
    )
if not bridge_artifact_schema_ready:
    blockers.append(
        "RESIDENT_BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE"
    )
if not downstream_pdb_surface_ready:
    blockers.append(
        "DOWNSTREAM_PDB_ARTIFACT_SURFACE_NOT_RESOLVED"
    )
if not test_records:
    blockers.append(
        "NO_RELEVANT_TEST_EVIDENCE"
    )

binding_ready = len(blockers) == 0

authority_created = False
binding_authority_path = None
binding_authority_sha = None
binding_fingerprint = None

if binding_ready:
    assert selected_schema is not None
    assert destination_mode is not None
    assert destination_key is not None

    binding = {
        "records_key": selected_schema["records_key"],
        "identity_key": selected_schema["identity_key"],
        "sequence_key": selected_schema["sequence_key"],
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
        "contract": AUTHORITY_CONTRACT,
        "esmfold_resident_worker_authority_sha256":
            authority_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "resident_bridge_test_sha256":
            bridge_test_sha,
        "adapter_sha256": adapter_sha,
        "client_sha256": client_sha,
        "worker_sha256": worker_sha,
        "binding": binding,
        "destination_mode": destination_mode,
        "root_filename_compatible":
            root_filename_compatible,
        "microbatch_composition_provenance_required":
            True,
        "implicit_schema_guessing_forbidden":
            True,
        "partial_microbatch_write_forbidden":
            True,
        "same_composition_parity_required_for_regression":
            True,
        "legacy_source_sha256": {
            rel: profiles[rel]["sha256"]
            for rel in SOURCE_RELS
        },
        "producer_consumer_evidence":
            selected_schema,
        "destination_evidence":
            destination_evidence,
        "filename_binding_evidence":
            filename_binding_evidence,
        "downstream_artifact_candidates":
            downstream_artifact_candidates,
        "relevant_tests": test_records,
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
        authority_created = True

    if sha(binding_authority_path) != binding_authority_sha:
        raise AuditError(
            "BINDING_AUTHORITY_FINAL_SHA_DIFFERS"
        )

# ---------------------------------------------------------------------------
# 5. Classification / next stage.
# ---------------------------------------------------------------------------
if binding_ready:
    classification = (
        "EXACT_TERMINAL_WORKPLAN_RECORD_ID_SEQUENCE_AND_PDB_DESTINATION_"
        "BINDING_RESOLVED_RESIDENT_ARTIFACT_SCHEMA_AND_DOWNSTREAM_PDB_"
        "SURFACE_COMPATIBLE_CONTENT_ADDRESSED_AUTHORITY_FROZEN_READY_"
        "FOR_EXACT_COMPATIBILITY_ADAPTER_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_ADAPTER_AND_"
        "REAL_ARTIFACT_CONTRACT_TESTS"
    )
else:
    classification = (
        "TERMINAL_WORKPLAN_BINDING_AUDIT_COMPLETED_BUT_EXACT_SCHEMA_OR_"
        "PDB_ARTIFACT_COMPATIBILITY_RETAINS_FOCUSED_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R1_AUDIT_REMAINING_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36",
    "status": "PASS",
    "classification": classification,
    "r35_validated": True,
    "esmfold_authority_sha256": authority_sha,
    "bridge_sha256": bridge_sha,
    "bridge_test_sha256": bridge_test_sha,
    "adapter_sha256": adapter_sha,
    "client_sha256": client_sha,
    "worker_sha256": worker_sha,
    "source_sha256": {
        rel: profiles[rel]["sha256"]
        for rel in SOURCE_RELS
    },
    "producer_schema_count": len(producer_records),
    "consumer_loop_contract_count": len(consumer_records),
    "schema_pairing_count": len(pairings),
    "schema_ranked": schema_ranked,
    "selected_schema": selected_schema,
    "pdb_path_candidates": pdb_path_candidates,
    "pdb_root_candidates": pdb_root_candidates,
    "downstream_pdb_path_candidates":
        downstream_pdb_path_candidates,
    "downstream_pdb_root_candidates":
        downstream_pdb_root_candidates,
    "downstream_artifact_candidates":
        downstream_artifact_candidates,
    "destination_mode": destination_mode,
    "destination_key": destination_key,
    "destination_evidence": destination_evidence,
    "filename_binding_evidence": filename_binding_evidence,
    "root_filename_compatible": root_filename_compatible,
    "bridge_artifact_schema_ready":
        bridge_artifact_schema_ready,
    "bridge_artifact_fields_present":
        sorted(bridge_fields_present),
    "downstream_pdb_surface_ready":
        downstream_pdb_surface_ready,
    "relevant_test_count": len(test_records),
    "test_evidence": test_records,
    "binding_ready": binding_ready,
    "blockers": blockers,
    "binding_authority_contract": (
        AUTHORITY_CONTRACT
        if binding_ready
        else None
    ),
    "binding_fingerprint":
        binding_fingerprint,
    "binding_authority_sha256":
        binding_authority_sha,
    "binding_authority_path": (
        str(binding_authority_path)
        if binding_authority_path is not None
        else None
    ),
    "binding_authority_created":
        authority_created,
    "cache_modified":
        authority_created,
    "source_modified": False,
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
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "production_execution_allowed": False,
    "next": next_stage,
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
        "R35_VALIDATED=true",
        f"ESMFOLD_AUTHORITY_SHA256={authority_sha}",
        f"BRIDGE_SHA256={bridge_sha}",
        f"BRIDGE_TEST_SHA256={bridge_test_sha}",
        f"PRODUCER_SCHEMA_COUNT={len(producer_records)}",
        f"CONSUMER_LOOP_CONTRACT_COUNT={len(consumer_records)}",
        f"SCHEMA_PAIRING_COUNT={len(pairings)}",
        "SELECTED_RECORDS_KEY="
        + (
            selected_schema["records_key"]
            if selected_schema
            else ""
        ),
        "SELECTED_IDENTITY_KEY="
        + (
            selected_schema["identity_key"]
            if selected_schema
            else ""
        ),
        "SELECTED_SEQUENCE_KEY="
        + (
            selected_schema["sequence_key"]
            if selected_schema
            else ""
        ),
        f"PDB_DESTINATION_MODE={destination_mode or ''}",
        f"PDB_DESTINATION_KEY={destination_key or ''}",
        f"ROOT_FILENAME_COMPATIBLE={str(root_filename_compatible).lower() if root_filename_compatible is not None else ''}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_artifact_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_pdb_surface_ready else 'false'}",
        f"RELEVANT_TEST_COUNT={len(test_records)}",
        f"BINDING_READY={'true' if binding_ready else 'false'}",
        "BLOCKERS=" + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"BINDING_AUTHORITY_CONTRACT={AUTHORITY_CONTRACT if binding_ready else ''}",
        f"BINDING_FINGERPRINT={binding_fingerprint or ''}",
        f"BINDING_AUTHORITY_SHA256={binding_authority_sha or ''}",
        f"BINDING_AUTHORITY={str(binding_authority_path) if binding_authority_path else ''}",
        f"BINDING_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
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
    ])
    + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## PRODUCER SCHEMAS ########\n"
    + json.dumps(
        producer_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CONSUMER LOOP CONTRACTS ########\n"
    + json.dumps(
        consumer_records,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SCHEMA RANKING ########\n"
    + json.dumps(
        schema_ranked,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SOURCE PROFILES ########\n"
    + json.dumps(
        profiles,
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
    + "\n\n######## DESTINATION / FILENAME EVIDENCE ########\n"
    + json.dumps(
        {
            "pdb_path_candidates":
                pdb_path_candidates,
            "pdb_root_candidates":
                pdb_root_candidates,
            "downstream_pdb_path_candidates":
                downstream_pdb_path_candidates,
            "downstream_pdb_root_candidates":
                downstream_pdb_root_candidates,
            "downstream_artifact_candidates":
                downstream_artifact_candidates,
            "destination_mode":
                destination_mode,
            "destination_key":
                destination_key,
            "destination_evidence":
                destination_evidence,
            "filename_records":
                filename_records,
            "filename_binding_evidence":
                filename_binding_evidence,
            "root_filename_compatible":
                root_filename_compatible,
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36 FAILURE ====="
  tail -500 "$LOG"
  fail "$rc" "EXACT_TERMINAL_WORKPLAN_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R35_VALIDATED|ESMFOLD_AUTHORITY_SHA256|BRIDGE_SHA256|BRIDGE_TEST_SHA256|PRODUCER_SCHEMA_COUNT|CONSUMER_LOOP_CONTRACT_COUNT|SCHEMA_PAIRING_COUNT|SELECTED_RECORDS_KEY|SELECTED_IDENTITY_KEY|SELECTED_SEQUENCE_KEY|PDB_DESTINATION_MODE|PDB_DESTINATION_KEY|ROOT_FILENAME_COMPATIBLE|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|RELEVANT_TEST_COUNT|BINDING_READY|BLOCKERS|BINDING_AUTHORITY_CONTRACT|BINDING_FINGERPRINT|BINDING_AUTHORITY_SHA256|BINDING_AUTHORITY|BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
