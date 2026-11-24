#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R5_R1"
TMP_ROOT="/tmp/a_x"

R36R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R4_final_binding.json"
R36R4_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R4_prove_candidate_to_fasta_external_pdb_root_and_freeze_corrected_binding_authority.sh"
R36R4_SCRIPT_SHA="d9621e9168799b57ab32f2824bf82b37703618e6512775087b6624ab2274300b"

R36R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R3_focused_binding.json"
R36R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R2_strict_workplan_binding.json"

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
R33R4_RUN_ROOT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R33_R4_run"

ENTRY_SOURCES=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "scripts/run/run_terminal_workplan_esmfold.py"
)

STRICT_PRODUCERS=(
  "scripts/data/build_mcts_portfolio_esmfold_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "src/foldbindrl/terminal/production_workplan.py"
)

DOWNSTREAM_READERS=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

REPORT="${TMP_ROOT}/${STAGE}_transitive_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_transitive_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_transitive_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_transitive_binding_excerpts.txt"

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
  "$R36R4_REPORT" "$R36R4_SCRIPT" "$R36R3_REPORT" "$R36R2_REPORT" \
  "$OLD_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER" \
  "$CLI_CONTRACT" "$R33R4_REPORT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -d "$R33R4_RUN_ROOT" ] || fail 120 "R33_R4_RUN_ROOT_MISSING:$R33R4_RUN_ROOT"

for rel in \
  "${ENTRY_SOURCES[@]}" \
  "${STRICT_PRODUCERS[@]}" \
  "${DOWNSTREAM_READERS[@]}"
do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36R4_SCRIPT" | grep -q "^${R36R4_SCRIPT_SHA}  " \
  || fail 120 "R36_R4_SCRIPT_SHA_DIFFERS"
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

ENTRY_SOURCES_JSON="$(
  printf '%s\n' "${ENTRY_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
STRICT_PRODUCERS_JSON="$(
  printf '%s\n' "${STRICT_PRODUCERS[@]}" |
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
  "$R36R4_REPORT" "$R36R3_REPORT" "$R36R2_REPORT" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$CLI_CONTRACT" "$R33R4_REPORT" "$R33R4_RUN_ROOT" \
  "$ENTRY_SOURCES_JSON" "$STRICT_PRODUCERS_JSON" "$DOWNSTREAM_READERS_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter, defaultdict, deque
from pathlib import Path
from typing import Any, Iterable

(
    _,
    project_s,
    r36r4_report_s, r36r3_report_s, r36r2_report_s,
    old_binding_s, old_binding_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    cli_contract_s, r33r4_report_s, r33r4_run_root_s,
    entry_sources_json, strict_producers_json, downstream_readers_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R4 = Path(r36r4_report_s).resolve()
R36R3 = Path(r36r3_report_s).resolve()
R36R2 = Path(r36r2_report_s).resolve()
OLD_BINDING = Path(old_binding_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
CLI_CONTRACT = Path(cli_contract_s).resolve()
R33R4_REPORT = Path(r33r4_report_s).resolve()
R33R4_RUN_ROOT = Path(r33r4_run_root_s).resolve()
ENTRY_SOURCE_RELS = json.loads(entry_sources_json)
STRICT_PRODUCER_RELS = json.loads(strict_producers_json)
DOWNSTREAM_READER_RELS = json.loads(downstream_readers_json)
ENTRY_SOURCES = [PROJECT / rel for rel in ENTRY_SOURCE_RELS]
STRICT_PRODUCERS = [PROJECT / rel for rel in STRICT_PRODUCER_RELS]
DOWNSTREAM_READERS = [PROJECT / rel for rel in DOWNSTREAM_READER_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CORRECTED_CONTRACT = "terminal-esmfold-resident-binding-authority-v2"

REACHABLE_SOURCE_ROOTS = (
    PROJECT / "src/foldbindrl",
    PROJECT / "scripts/run",
    PROJECT / "scripts/data",
    PROJECT / "scripts/diagnostics",
)
ARTIFACT_ROOTS = (
    PROJECT / "cache",
    PROJECT / "runs",
    PROJECT / "outputs",
    Path("/tmp/a_x"),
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


def all_string_literals(node: ast.AST) -> set[str]:
    return {
        sub.value
        for sub in ast.walk(node)
        if isinstance(sub, ast.Constant)
        and isinstance(sub.value, str)
    }


def all_mapping_keys(node: ast.AST) -> set[str]:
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


def module_name_for_path(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[0] == "src" and len(parts) >= 3 and parts[1] == "foldbindrl":
        parts = parts[1:]
    elif parts[0] == "scripts":
        parts = parts
    else:
        return None

    if parts[-1] == "__init__.py":
        parts = parts[:-1]
    elif parts[-1].endswith(".py"):
        parts[-1] = parts[-1][:-3]
    else:
        return None

    return ".".join(parts)


def build_module_index() -> dict[str, Path]:
    index = {}
    for root in REACHABLE_SOURCE_ROOTS:
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                module = module_name_for_path(path)
            except Exception:
                continue
            if module:
                index[module] = path.resolve()
    return index


MODULE_INDEX = build_module_index()


def resolve_import_modules(
    current_module: str,
    node: ast.AST,
) -> list[str]:
    result = []

    if isinstance(node, ast.Import):
        for alias in node.names:
            result.append(alias.name)

    elif isinstance(node, ast.ImportFrom):
        level = node.level or 0
        module = node.module or ""

        if level > 0:
            current_parts = current_module.split(".")
            base = current_parts[:-level]
            if module:
                base += module.split(".")
            full_base = ".".join(base)
        else:
            full_base = module

        if full_base:
            result.append(full_base)

        for alias in node.names:
            if alias.name == "*":
                continue
            if full_base:
                result.append(full_base + "." + alias.name)

    return result


def import_targets(path: Path) -> list[Path]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []

    current_module = module_name_for_path(path)
    if not current_module:
        return []

    targets = []
    seen = set()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Import, ast.ImportFrom)):
            continue
        for module in resolve_import_modules(current_module, node):
            candidate = MODULE_INDEX.get(module)
            if candidate and candidate != path and candidate not in seen:
                seen.add(candidate)
                targets.append(candidate)

            # From a.b import c may refer to symbol c inside module a.b rather
            # than module a.b.c. Add the parent module too.
            parent = module.rsplit(".", 1)[0] if "." in module else None
            if parent:
                candidate = MODULE_INDEX.get(parent)
                if candidate and candidate != path and candidate not in seen:
                    seen.add(candidate)
                    targets.append(candidate)

    return targets


def reachable_sources(
    entries: Iterable[Path],
    max_depth: int = 6,
) -> list[dict[str, Any]]:
    queue = deque(
        (path.resolve(), 0, None)
        for path in entries
    )
    visited: dict[Path, dict[str, Any]] = {}

    while queue:
        path, depth, parent = queue.popleft()
        if path in visited:
            continue
        if not path.is_file():
            continue

        visited[path] = {
            "path": path,
            "depth": depth,
            "parent": parent,
        }

        if depth >= max_depth:
            continue

        for target in import_targets(path):
            if target not in visited:
                queue.append(
                    (
                        target,
                        depth + 1,
                        str(path.relative_to(PROJECT)),
                    )
                )

    return [
        {
            "path": str(rec["path"].relative_to(PROJECT)),
            "sha256": sha(rec["path"]),
            "depth": rec["depth"],
            "parent": rec["parent"],
        }
        for rec in sorted(
            visited.values(),
            key=lambda x: (
                x["depth"],
                str(x["path"]),
            ),
        )
    ]


def function_profiles(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return []

    results = []
    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        body = source_segment(text, fn)
        low = body.lower()
        literals = sorted(all_string_literals(fn))
        keys = sorted(all_mapping_keys(fn))

        calls = [
            {
                "line": int(call.lineno),
                "name": call_name(call.func),
                "text": source_segment(text, call)[:2200],
            }
            for call in ast.walk(fn)
            if isinstance(call, ast.Call)
        ]

        results.append({
            "path": str(path.relative_to(PROJECT)),
            "function": fn.name,
            "line": int(fn.lineno),
            "end_line": int(getattr(fn, "end_lineno", fn.lineno)),
            "literals": literals,
            "keys": keys,
            "calls": calls,
            "body": body[:18000],
            "mentions_terminal_key": "terminal_key" in low,
            "mentions_sequence": "sequence" in low,
            "mentions_fasta": "fasta" in low,
            "mentions_pdb": "pdb" in low,
            "mentions_subprocess": "subprocess" in low,
        })

    return results


def source_fasta_evidence(profiles: list[dict[str, Any]]) -> list[dict[str, Any]]:
    evidence = []

    for profile in profiles:
        low_body = profile["body"].lower()
        keys = set(profile["keys"])
        literals = set(profile["literals"])

        identity_sequence = (
            "terminal_key" in keys
            and "sequence" in keys
        )

        fasta_surface = bool(
            profile["mentions_fasta"]
            or "write_fasta" in low_body
            or ".fasta" in low_body
            or ".fa\"" in low_body
            or ".fa'" in low_body
            or ">" in profile["body"]
        )

        write_surface = any(
            token in low_body
            for token in (
                ".write(",
                "write_text(",
                "writelines(",
                "seqio.write",
            )
        )

        fasta_calls = [
            call
            for call in profile["calls"]
            if "fasta" in call["name"].lower()
            or "write" in call["name"].lower()
        ]

        if identity_sequence and (
            fasta_surface
            or write_surface
            or fasta_calls
        ):
            evidence.append({
                "mode": "SAME_FUNCTION_IDENTITY_SEQUENCE_FASTA_SURFACE",
                **profile,
                "fasta_calls": fasta_calls,
            })

        # A function explicitly named for FASTA that takes mapping-style records
        # is also useful when identity/sequence are read by a helper.
        elif (
            profile["mentions_fasta"]
            and (
                "terminal_key" in low_body
                or "sequence" in low_body
            )
        ):
            evidence.append({
                "mode": "FASTA_FUNCTION_SEMANTIC_SURFACE",
                **profile,
                "fasta_calls": fasta_calls,
            })

    return evidence


def source_command_evidence(
    profiles: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    evidence = []

    # Direct same-function command.
    for profile in profiles:
        literals = set(profile["literals"])
        body = profile["body"]
        low = body.lower()

        has_fasta = "--fasta" in literals or "--fasta" in body
        has_pdb = "--pdb" in literals or "--pdb" in body
        subprocess_calls = [
            call
            for call in profile["calls"]
            if (
                call["name"].startswith("subprocess.")
                or call["name"].split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
            )
        ]

        if has_fasta and has_pdb and subprocess_calls:
            evidence.append({
                "mode": "DIRECT_SAME_FUNCTION",
                "path": profile["path"],
                "function": profile["function"],
                "line": profile["line"],
                "subprocess_calls": subprocess_calls,
                "body": body,
            })

    # Symbolic module-local builder -> executor relation.
    by_path: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for profile in profiles:
        by_path[profile["path"]].append(profile)

    for path, rows in by_path.items():
        builders = []
        executors = []

        for profile in rows:
            body = profile["body"]
            literals = set(profile["literals"])
            has_fasta = "--fasta" in literals or "--fasta" in body
            has_pdb = "--pdb" in literals or "--pdb" in body
            if has_fasta and has_pdb:
                builders.append(profile)

            if any(
                call["name"].startswith("subprocess.")
                or call["name"].split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
                for call in profile["calls"]
            ):
                executors.append(profile)

        for builder in builders:
            for executor in executors:
                if builder["function"] == executor["function"]:
                    continue

                builder_called = any(
                    call["name"].split(".")[-1] == builder["function"]
                    for call in executor["calls"]
                )
                if builder_called:
                    evidence.append({
                        "mode": "MODULE_LOCAL_BUILDER_TO_EXECUTOR",
                        "path": path,
                        "builder_function": builder["function"],
                        "builder_line": builder["line"],
                        "executor_function": executor["function"],
                        "executor_line": executor["line"],
                        "builder_body": builder["body"],
                        "executor_body": executor["body"],
                    })

    # Cross-module builder symbol called by reachable executor.
    builder_names = {
        profile["function"]: profile
        for profile in profiles
        if (
            ("--fasta" in set(profile["literals"]) or "--fasta" in profile["body"])
            and ("--pdb" in set(profile["literals"]) or "--pdb" in profile["body"])
        )
    }

    for executor in profiles:
        subprocess_calls = [
            call
            for call in executor["calls"]
            if (
                call["name"].startswith("subprocess.")
                or call["name"].split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
            )
        ]
        if not subprocess_calls:
            continue

        for call in executor["calls"]:
            called = call["name"].split(".")[-1]
            builder = builder_names.get(called)
            if builder and builder["path"] != executor["path"]:
                evidence.append({
                    "mode": "CROSS_MODULE_BUILDER_TO_EXECUTOR",
                    "builder_path": builder["path"],
                    "builder_function": builder["function"],
                    "executor_path": executor["path"],
                    "executor_function": executor["function"],
                    "subprocess_calls": subprocess_calls,
                    "builder_body": builder["body"],
                    "executor_body": executor["body"],
                })

    # Dedup.
    unique = {}
    for rec in evidence:
        key = json.dumps(
            {
                k: rec.get(k)
                for k in (
                    "mode",
                    "path",
                    "function",
                    "builder_path",
                    "builder_function",
                    "executor_path",
                    "executor_function",
                )
            },
            sort_keys=True,
        )
        unique[key] = rec
    return list(unique.values())


def nested_strings(value: Any) -> list[tuple[str, str]]:
    out = []

    def walk(obj: Any, path: str) -> None:
        if isinstance(obj, dict):
            for key, child in obj.items():
                next_path = f"{path}.{key}" if path else str(key)
                if isinstance(child, str):
                    out.append((next_path, child))
                else:
                    walk(child, next_path)
        elif isinstance(obj, list):
            for idx, child in enumerate(obj[:500]):
                next_path = f"{path}[{idx}]"
                if isinstance(child, str):
                    out.append((next_path, child))
                else:
                    walk(child, next_path)

    walk(value, "")
    return out


def reference_artifacts(
    workplan_path: Path,
    workplan_sha: str,
    terminal_keys: set[str],
) -> list[dict[str, Any]]:
    results = []
    seen = set()
    cap = 3000

    for root in ARTIFACT_ROOTS:
        if not root.exists():
            continue

        for path in root.rglob("*.json"):
            if len(seen) >= cap:
                break

            try:
                if not path.is_file():
                    continue
                if path.resolve() in {R36R4, R36R3, R36R2, OLD_BINDING}:
                    continue
                if path.stat().st_size > 20 * 1024 * 1024:
                    continue
            except Exception:
                continue

            path_key = str(path.resolve())
            if path_key in seen:
                continue
            seen.add(path_key)

            low_path = path_key.lower()
            if not any(
                token in low_path
                for token in (
                    "esmfold",
                    "terminal",
                    "workplan",
                    "structure",
                    "monomer",
                )
            ):
                continue

            try:
                payload = json.loads(
                    path.read_text(
                        encoding="utf-8",
                        errors="strict",
                    )
                )
            except Exception:
                continue

            strings = nested_strings(payload)
            values = [value for _, value in strings]
            exact_workplan_ref = (
                workplan_sha in values
                or str(workplan_path) in values
            )

            terminal_key_hits = sorted(
                terminal_keys
                & set(values)
            )

            semantic_strings = [
                {
                    "path": key,
                    "value": value,
                }
                for key, value in strings
                if any(
                    token in key.lower()
                    for token in (
                        "workplan",
                        "fasta",
                        "pdb",
                        "output",
                        "esmfold",
                        "command",
                        "argv",
                        "terminal",
                    )
                )
            ][:120]

            if exact_workplan_ref or len(terminal_key_hits) >= 2:
                results.append({
                    "path": path_key,
                    "sha256": sha(path),
                    "exact_workplan_reference":
                        exact_workplan_ref,
                    "terminal_key_hit_count":
                        len(terminal_key_hits),
                    "terminal_key_hits":
                        terminal_key_hits[:30],
                    "semantic_strings":
                        semantic_strings,
                })

    results.sort(
        key=lambda rec: (
            not rec["exact_workplan_reference"],
            -rec["terminal_key_hit_count"],
            rec["path"],
        )
    )
    return results[:80]


def fasta_artifacts(
    workplan_records: dict[str, str],
) -> list[dict[str, Any]]:
    results = []
    seen = set()
    cap = 2000

    for root in ARTIFACT_ROOTS:
        if not root.exists():
            continue

        for suffix in ("*.fasta", "*.fa", "*.faa"):
            for path in root.rglob(suffix):
                if len(seen) >= cap:
                    break
                try:
                    if not path.is_file():
                        continue
                    if path.stat().st_size > 5 * 1024 * 1024:
                        continue
                except Exception:
                    continue

                key = str(path.resolve())
                if key in seen:
                    continue
                seen.add(key)

                low = key.lower()
                if not any(
                    token in low
                    for token in (
                        "esmfold",
                        "terminal",
                        "workplan",
                        "portfolio",
                        "r33",
                    )
                ):
                    continue

                try:
                    text = path.read_text(
                        encoding="utf-8",
                        errors="ignore",
                    )
                except Exception:
                    continue

                records = {}
                header = None
                seq_parts = []

                def flush() -> None:
                    nonlocal header, seq_parts
                    if header is not None:
                        records[header] = "".join(seq_parts)
                    header = None
                    seq_parts = []

                for line in text.splitlines():
                    line = line.strip()
                    if not line:
                        continue
                    if line.startswith(">"):
                        flush()
                        header = line[1:].strip().split()[0]
                    else:
                        seq_parts.append(line)
                flush()

                matched = []
                exact_sequence_matches = []
                for terminal_key, sequence in workplan_records.items():
                    if terminal_key in records:
                        matched.append(terminal_key)
                        if records[terminal_key].strip().upper() == sequence.upper():
                            exact_sequence_matches.append(terminal_key)

                if exact_sequence_matches:
                    results.append({
                        "path": key,
                        "sha256": sha(path),
                        "header_count": len(records),
                        "matched_terminal_key_count":
                            len(matched),
                        "exact_sequence_match_count":
                            len(exact_sequence_matches),
                        "exact_sequence_matches":
                            exact_sequence_matches[:50],
                    })

    results.sort(
        key=lambda rec: (
            -rec["exact_sequence_match_count"],
            -rec["matched_terminal_key_count"],
            rec["path"],
        )
    )
    return results[:80]


def pdb_parent_evidence(
    terminal_keys: set[str],
) -> list[dict[str, Any]]:
    groups: dict[str, set[str]] = defaultdict(set)
    cap = 12000
    scanned = 0

    for root in ARTIFACT_ROOTS:
        if not root.exists():
            continue

        for path in root.rglob("*.pdb"):
            if scanned >= cap:
                break
            scanned += 1

            try:
                if not path.is_file():
                    continue
            except Exception:
                continue

            if path.stem in terminal_keys:
                groups[str(path.parent.resolve())].add(
                    path.stem
                )

    results = [
        {
            "pdb_root": root,
            "terminal_key_pdb_count":
                len(keys),
            "terminal_key_pdb_stems":
                sorted(keys)[:50],
        }
        for root, keys in groups.items()
    ]
    results.sort(
        key=lambda rec: (
            -rec["terminal_key_pdb_count"],
            rec["pdb_root"],
        )
    )
    return results[:40]


def r33_header_to_pdb_evidence(
    run_root: Path,
) -> list[dict[str, Any]]:
    results = []
    for fasta in sorted(run_root.glob("cli_*.fasta")):
        label = fasta.stem
        outdir = run_root / f"{label}_out"
        if not outdir.is_dir():
            continue

        headers = []
        for line in fasta.read_text(
            encoding="utf-8",
            errors="ignore",
        ).splitlines():
            if line.startswith(">"):
                header = line[1:].strip().split()[0]
                if header:
                    headers.append(header)

        pdb_stems = sorted(
            path.stem
            for path in outdir.rglob("*.pdb")
            if path.is_file()
        )

        results.append({
            "fasta": str(fasta),
            "output_dir": str(outdir),
            "headers": headers,
            "pdb_stems": pdb_stems,
            "header_set_equals_pdb_stem_set":
                set(headers) == set(pdb_stems),
        })

    return results


def downstream_profiles(
    paths: Iterable[Path],
) -> list[dict[str, Any]]:
    result = []
    for path in paths:
        text = path.read_text(
            encoding="utf-8",
            errors="ignore",
        )
        tree = ast.parse(text)
        keys = all_mapping_keys(tree)
        result.append({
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
    return result


# ------------------------------------------------------------------
# 1. Preconditions.
# ------------------------------------------------------------------
r36r4 = load_json(R36R4)
r36r3 = load_json(R36R3)
r36r2 = load_json(R36R2)
old_binding = load_json(OLD_BINDING)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)
cli_contract = load_json(CLI_CONTRACT)
r33r4 = load_json(R33R4_REPORT)

if r36r4.get("status") != "PASS":
    raise AuditError("R36_R4_NOT_PASS")
if r36r4.get("source_truth_ready") is not False:
    raise AuditError(
        "R36_R4_UNEXPECTED_SOURCE_TRUTH_READY"
    )
if set(r36r4.get("blockers", [])) != {
    "CANDIDATE_TO_FASTA_CONSUMER_FLOW_NOT_PROVEN",
    "LEGACY_ESMFOLD_COMMAND_FLAGS_NOT_PROVEN",
    "EXTERNAL_PDB_OUTPUT_ROOT_NOT_PROVEN",
}:
    raise AuditError(
        "R36_R4_BLOCKERS_DIFFER:"
        + json.dumps(
            r36r4.get("blockers"),
            sort_keys=True,
        )
    )

if r36r4.get("real_workplan_schema_exact") is not True:
    raise AuditError("R36_R4_REAL_WORKPLAN_NOT_EXACT")
if r36r4.get("header_to_pdb_ready") is not True:
    raise AuditError("R36_R4_HEADER_TO_PDB_NOT_READY")
if r36r4.get("no_competing_workplan_destination") is not True:
    raise AuditError(
        "R36_R4_COMPETING_WORKPLAN_DESTINATION"
    )
if r36r4.get("bridge_artifact_schema_ready") is not True:
    raise AuditError("R36_R4_BRIDGE_SCHEMA_NOT_READY")
if r36r4.get("downstream_pdb_surface_ready") is not True:
    raise AuditError("R36_R4_DOWNSTREAM_PDB_NOT_READY")

if r36r3.get("candidate_real_workplan_count") != 1:
    raise AuditError(
        "R36_R3_REAL_WORKPLAN_COUNT_DIFFERS"
    )
if r36r2.get("old_binding_authority_valid_for_production_use") is not False:
    raise AuditError("OLD_V1_NOT_INVALIDATED")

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
        raise AuditError(
            f"R33_R4_REQUIRED_PROOF_FALSE:{key}"
        )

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

records_key = r36r4.get("records_key")
identity_key = r36r4.get("identity_key")
sequence_key = r36r4.get("sequence_key")

# R36_R4 report contract uses "real_workplan_path".  The failed R36_R5
# incorrectly consumed a non-existent "real_workplan" key, causing KeyError
# before any source/cache write.  Fail closed on the exact R36_R4 schema here.
real_workplan_path_value = r36r4.get("real_workplan_path")
if not isinstance(real_workplan_path_value, str) or not real_workplan_path_value:
    raise AuditError(
        "R36_R4_REAL_WORKPLAN_PATH_KEY_MISSING_OR_INVALID:"
        + json.dumps(
            {
                "expected_key": "real_workplan_path",
                "available_keys": sorted(r36r4),
            },
            sort_keys=True,
        )
    )
if "real_workplan" in r36r4:
    raise AuditError(
        "R36_R4_UNEXPECTED_LEGACY_REAL_WORKPLAN_KEY_PRESENT"
    )

real_workplan_path = Path(
    real_workplan_path_value
).resolve()
real_workplan_sha = r36r4.get(
    "real_workplan_sha256"
)
if not isinstance(real_workplan_sha, str) or len(real_workplan_sha) != 64:
    raise AuditError(
        "R36_R4_REAL_WORKPLAN_SHA_KEY_MISSING_OR_INVALID"
    )

r36r3_real_rows = r36r3.get("candidate_real_workplans")
if not isinstance(r36r3_real_rows, list) or len(r36r3_real_rows) != 1:
    raise AuditError(
        "R36_R3_REAL_WORKPLAN_EVIDENCE_NOT_SINGLETON"
    )
r36r3_real_path = r36r3_real_rows[0].get("path")
if not isinstance(r36r3_real_path, str) or not r36r3_real_path:
    raise AuditError(
        "R36_R3_REAL_WORKPLAN_EVIDENCE_PATH_INVALID"
    )
if Path(r36r3_real_path).resolve() != real_workplan_path:
    raise AuditError(
        "R36_R3_R36_R4_REAL_WORKPLAN_PATH_DIFFERS:"
        + json.dumps(
            {
                "r36_r3": str(Path(r36r3_real_path).resolve()),
                "r36_r4": str(real_workplan_path),
            },
            sort_keys=True,
        )
    )

if r36r4.get("real_workplan_record_count") != 41:
    raise AuditError(
        "R36_R4_REAL_WORKPLAN_RECORD_COUNT_DIFFERS:"
        + repr(r36r4.get("real_workplan_record_count"))
    )

r36r4_report_schema_repaired = True

if (records_key, identity_key, sequence_key) != (
    "candidates",
    "terminal_key",
    "sequence",
):
    raise AuditError(
        "R36_R4_WORKPLAN_TRIPLE_DIFFERS:"
        + json.dumps(
            [records_key, identity_key, sequence_key]
        )
    )
if not real_workplan_path.is_file():
    raise AuditError(
        f"REAL_WORKPLAN_MISSING:{real_workplan_path}"
    )
if sha(real_workplan_path) != real_workplan_sha:
    raise AuditError("REAL_WORKPLAN_SHA_DIFFERS")

workplan = load_json(real_workplan_path)
raw_records = workplan.get(records_key)
if not isinstance(raw_records, list) or not raw_records:
    raise AuditError(
        "REAL_WORKPLAN_CANDIDATES_NOT_NONEMPTY_LIST"
    )

workplan_records: dict[str, str] = {}
for index, row in enumerate(raw_records):
    if not isinstance(row, dict):
        raise AuditError(
            f"REAL_WORKPLAN_ROW_NOT_OBJECT:{index}"
        )
    terminal_key = row.get(identity_key)
    sequence = row.get(sequence_key)
    if not isinstance(terminal_key, str) or not terminal_key:
        raise AuditError(
            f"REAL_WORKPLAN_TERMINAL_KEY_INVALID:{index}"
        )
    if not isinstance(sequence, str) or not sequence:
        raise AuditError(
            f"REAL_WORKPLAN_SEQUENCE_INVALID:{index}"
        )
    if terminal_key in workplan_records:
        raise AuditError(
            f"REAL_WORKPLAN_DUPLICATE_TERMINAL_KEY:{terminal_key}"
        )
    workplan_records[terminal_key] = sequence.strip().upper()

terminal_keys = set(workplan_records)

# ------------------------------------------------------------------
# 2. Transitive project-local source graph from real terminal entry surfaces.
# ------------------------------------------------------------------
reachable = reachable_sources(
    ENTRY_SOURCES,
    max_depth=6,
)
reachable_paths = [
    PROJECT / rec["path"]
    for rec in reachable
]

profiles = []
for path in reachable_paths:
    profiles.extend(
        function_profiles(path)
    )

fasta_source_evidence = source_fasta_evidence(
    profiles
)
command_source_evidence = source_command_evidence(
    profiles
)

# ------------------------------------------------------------------
# 3. Real artifact evidence tied to the exact 41-record workplan.
# ------------------------------------------------------------------
referenced_artifacts = reference_artifacts(
    real_workplan_path,
    real_workplan_sha,
    terminal_keys,
)
real_fasta_evidence = fasta_artifacts(
    workplan_records,
)
real_pdb_roots = pdb_parent_evidence(
    terminal_keys,
)

header_pdb_evidence = r33_header_to_pdb_evidence(
    R33R4_RUN_ROOT
)
header_to_pdb_ready = bool(
    header_pdb_evidence
    and all(
        rec["header_set_equals_pdb_stem_set"]
        for rec in header_pdb_evidence
    )
)

# Artifact command/argv evidence.
artifact_command_evidence = []
for artifact in referenced_artifacts:
    semantic = artifact.get("semantic_strings") or []
    combined = " ".join(
        str(rec.get("value", ""))
        for rec in semantic
    )
    if "--fasta" in combined and "--pdb" in combined:
        artifact_command_evidence.append(
            artifact
        )

# Strong exact workplan->FASTA evidence:
# exact terminal-key header AND exact sequence match in a real FASTA.
real_fasta_ready = bool(
    real_fasta_evidence
    and real_fasta_evidence[0][
        "exact_sequence_match_count"
    ] > 0
)

source_fasta_ready = bool(
    fasta_source_evidence
)

candidate_to_fasta_ready = bool(
    real_fasta_ready
    and source_fasta_ready
)

# Project-side CLI command is proven either from transitive source or from a
# run artifact that references the exact workplan and records the exact flags.
source_command_ready = bool(
    command_source_evidence
)
artifact_command_ready = bool(
    artifact_command_evidence
)

legacy_command_ready = bool(
    source_command_ready
    or artifact_command_ready
)

# External root is proven by project-side --pdb command semantics + R33 exact
# header->PDB behavior. Actual terminal-key PDBs strengthen but are not required
# because the exact workplan may have been produced without being executed.
external_output_root_ready = bool(
    legacy_command_ready
    and header_to_pdb_ready
    and cli_contract["output_invocation"]["token"]
        == "--pdb"
)

# If real terminal-key PDBs exist, retain their roots as additional evidence.
actual_terminal_pdb_evidence_present = bool(
    real_pdb_roots
)

# No destination exists in workplan itself (already proven R36_R4); therefore
# external output root is the only valid legacy-compatible destination mode.
destination_mode = (
    "EXTERNAL_OUTPUT_ROOT"
    if external_output_root_ready
    else None
)

bridge_text = BRIDGE.read_text(
    encoding="utf-8",
    errors="ignore",
)
bridge_external_output_root_supported = (
    "external_output_root" in bridge_text
)
bridge_extension_required = bool(
    external_output_root_ready
    and not bridge_external_output_root_supported
)

downstream = downstream_profiles(
    DOWNSTREAM_READERS
)
downstream_pdb_surface_ready = any(
    rec["pdb_related_keys"]
    for rec in downstream
)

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
bridge_artifact_schema_ready = (
    len(bridge_fields) == 6
)

# ------------------------------------------------------------------
# 4. Freeze corrected v2 authority only when the last three R36_R4 blockers are
# all closed by transitive source + exact real artifact evidence.
# ------------------------------------------------------------------
blockers = []

if not candidate_to_fasta_ready:
    blockers.append(
        "TRANSITIVE_SOURCE_PLUS_REAL_FASTA_CANDIDATE_FLOW_NOT_PROVEN"
    )
if not legacy_command_ready:
    blockers.append(
        "TRANSITIVE_PROJECT_ESMFOLD_COMMAND_NOT_PROVEN"
    )
if not external_output_root_ready:
    blockers.append(
        "EXTERNAL_PDB_OUTPUT_ROOT_NOT_PROVEN"
    )
if not bridge_artifact_schema_ready:
    blockers.append(
        "BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE"
    )
if not downstream_pdb_surface_ready:
    blockers.append(
        "DOWNSTREAM_PDB_SURFACE_NOT_READY"
    )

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
            "R36_R1 selected downstream result artifacts instead of the strict ESMFold workplan chain.",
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
        "legacy_esmfold_cli": {
            "fasta_flag":
                "--fasta",
            "pdb_output_root_flag":
                "--pdb",
            "fasta_header_to_pdb_filename":
                "<header>.pdb",
        },
        "strict_real_workplan": {
            "path":
                str(real_workplan_path),
            "sha256":
                real_workplan_sha,
            "record_count":
                len(workplan_records),
        },
        "reachable_source_sha256": {
            rec["path"]: rec["sha256"]
            for rec in reachable
        },
        "candidate_to_fasta_source_evidence":
            fasta_source_evidence,
        "candidate_to_fasta_real_artifact_evidence":
            real_fasta_evidence[:20],
        "legacy_command_source_evidence":
            command_source_evidence,
        "legacy_command_artifact_evidence":
            artifact_command_evidence[:20],
        "exact_workplan_reference_artifacts":
            referenced_artifacts[:20],
        "actual_terminal_pdb_root_evidence":
            real_pdb_roots[:20],
        "header_to_pdb_evidence":
            header_pdb_evidence,
        "bridge_external_output_root_extension_required":
            bridge_extension_required,
        "bridge_artifact_schema_ready":
            True,
        "downstream_pdb_surface_ready":
            True,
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

# ------------------------------------------------------------------
# 5. Classification.
# ------------------------------------------------------------------
if source_truth_ready and bridge_extension_required:
    classification = (
        "R36_R4_LAST_BLOCKERS_CLOSED_BY_TRANSITIVE_PROJECT_SOURCE_AND_"
        "EXACT_REAL_FASTA_WORKPLAN_EVIDENCE_CORRECTED_V2_BINDING_AUTHORITY_"
        "FROZEN_EXTERNAL_OUTPUT_ROOT_CONFIRMED_R35_BRIDGE_REQUIRES_EXTENSION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_"
        "ESMFOLD_RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_"
        "AND_REAL_WORKPLAN_CONTRACT_TESTS"
    )
elif source_truth_ready:
    classification = (
        "R36_R4_LAST_BLOCKERS_CLOSED_CORRECTED_V2_BINDING_AUTHORITY_"
        "FROZEN_EXISTING_BRIDGE_ALREADY_SUPPORTS_REQUIRED_EXTERNAL_ROOT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_COMPATIBILITY_AND_REAL_ARTIFACT_TESTS"
    )
else:
    classification = (
        "TRANSITIVE_SOURCE_AND_REAL_ARTIFACT_AUDIT_COMPLETED_LAST_R36_R4_"
        "BLOCKERS_NARROWED_BUT_ONE_FINAL_EXACT_SOURCE_OR_ARTIFACT_PROOF_"
        "REMAINS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R6_AUDIT_FINAL_TRANSITIVE_"
        "ESMFOLD_SOURCE_OR_ARTIFACT_BLOCKER"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R5_R1",
    "status": "PASS",
    "r36_r5_keyerror_repaired": True,
    "r36_r5_failure_reason": (
        "R36_R5 consumed r36r4['real_workplan'], but the R36_R4 report "
        "contract publishes the exact field real_workplan_path."
    ),
    "r36_r4_report_schema_repaired": r36r4_report_schema_repaired,
    "classification": (
        "R36_R5_REAL_WORKPLAN_REPORT_KEY_MISMATCH_REPAIRED_"
        + classification
    ),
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
    "real_workplan_record_count":
        len(workplan_records),
    "reachable_source_count":
        len(reachable),
    "reachable_sources":
        reachable,
    "function_profile_count":
        len(profiles),
    "fasta_source_evidence_count":
        len(fasta_source_evidence),
    "fasta_source_evidence":
        fasta_source_evidence,
    "real_fasta_evidence_count":
        len(real_fasta_evidence),
    "real_fasta_evidence":
        real_fasta_evidence,
    "source_fasta_ready":
        source_fasta_ready,
    "real_fasta_ready":
        real_fasta_ready,
    "candidate_to_fasta_ready":
        candidate_to_fasta_ready,
    "command_source_evidence_count":
        len(command_source_evidence),
    "command_source_evidence":
        command_source_evidence,
    "referenced_artifact_count":
        len(referenced_artifacts),
    "referenced_artifacts":
        referenced_artifacts,
    "artifact_command_evidence_count":
        len(artifact_command_evidence),
    "legacy_command_ready":
        legacy_command_ready,
    "header_to_pdb_ready":
        header_to_pdb_ready,
    "header_to_pdb_evidence":
        header_pdb_evidence,
    "terminal_pdb_root_evidence_count":
        len(real_pdb_roots),
    "terminal_pdb_root_evidence":
        real_pdb_roots,
    "actual_terminal_pdb_evidence_present":
        actual_terminal_pdb_evidence_present,
    "destination_mode":
        destination_mode,
    "external_output_root_ready":
        external_output_root_ready,
    "bridge_external_output_root_supported":
        bridge_external_output_root_supported,
    "bridge_extension_required":
        bridge_extension_required,
    "bridge_artifact_schema_ready":
        bridge_artifact_schema_ready,
    "downstream_pdb_surface_ready":
        downstream_pdb_surface_ready,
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
        f"CLASSIFICATION={result['classification']}",
        "R36_R5_KEYERROR_REPAIRED=true",
        "R36_R4_REPORT_SCHEMA_REPAIRED=true",
        "R36_R4_REAL_WORKPLAN_REPORT_KEY=real_workplan_path",
        f"OLD_V1_BINDING_AUTHORITY_SHA256={old_binding_sha}",
        "OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE=false",
        "OLD_V1_BINDING_AUTHORITY_MUTATED=false",
        f"RECORDS_KEY={records_key}",
        f"IDENTITY_KEY={identity_key}",
        f"SEQUENCE_KEY={sequence_key}",
        f"REAL_WORKPLAN={real_workplan_path}",
        f"REAL_WORKPLAN_SHA256={real_workplan_sha}",
        f"REAL_WORKPLAN_RECORD_COUNT={len(workplan_records)}",
        f"REACHABLE_SOURCE_COUNT={len(reachable)}",
        f"FUNCTION_PROFILE_COUNT={len(profiles)}",
        f"FASTA_SOURCE_EVIDENCE_COUNT={len(fasta_source_evidence)}",
        f"REAL_FASTA_EVIDENCE_COUNT={len(real_fasta_evidence)}",
        f"SOURCE_FASTA_READY={'true' if source_fasta_ready else 'false'}",
        f"REAL_FASTA_READY={'true' if real_fasta_ready else 'false'}",
        f"CANDIDATE_TO_FASTA_READY={'true' if candidate_to_fasta_ready else 'false'}",
        f"COMMAND_SOURCE_EVIDENCE_COUNT={len(command_source_evidence)}",
        f"REFERENCED_ARTIFACT_COUNT={len(referenced_artifacts)}",
        f"ARTIFACT_COMMAND_EVIDENCE_COUNT={len(artifact_command_evidence)}",
        f"LEGACY_COMMAND_READY={'true' if legacy_command_ready else 'false'}",
        f"HEADER_TO_PDB_READY={'true' if header_to_pdb_ready else 'false'}",
        f"TERMINAL_PDB_ROOT_EVIDENCE_COUNT={len(real_pdb_roots)}",
        f"ACTUAL_TERMINAL_PDB_EVIDENCE_PRESENT={'true' if actual_terminal_pdb_evidence_present else 'false'}",
        f"PDB_DESTINATION_MODE={destination_mode or ''}",
        f"EXTERNAL_OUTPUT_ROOT_READY={'true' if external_output_root_ready else 'false'}",
        f"BRIDGE_EXTERNAL_OUTPUT_ROOT_SUPPORTED={'true' if bridge_external_output_root_supported else 'false'}",
        f"BRIDGE_EXTENSION_REQUIRED={'true' if bridge_extension_required else 'false'}",
        f"BRIDGE_ARTIFACT_SCHEMA_READY={'true' if bridge_artifact_schema_ready else 'false'}",
        f"DOWNSTREAM_PDB_SURFACE_READY={'true' if downstream_pdb_surface_ready else 'false'}",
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
    "######## REACHABLE SOURCE GRAPH ########\n"
    + json.dumps(
        reachable,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CANDIDATE TO FASTA SOURCE EVIDENCE ########\n"
    + json.dumps(
        fasta_source_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## LEGACY COMMAND SOURCE EVIDENCE ########\n"
    + json.dumps(
        command_source_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## EXACT WORKPLAN REFERENCE ARTIFACTS ########\n"
    + json.dumps(
        referenced_artifacts,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## REAL FASTA EVIDENCE ########\n"
    + json.dumps(
        real_fasta_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## TERMINAL PDB ROOT EVIDENCE ########\n"
    + json.dumps(
        real_pdb_roots,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## HEADER TO PDB EVIDENCE ########\n"
    + json.dumps(
        header_pdb_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM PDB PROFILES ########\n"
    + json.dumps(
        downstream,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R36_R5_R1 FAILURE ====="
  tail -620 "$LOG"
  fail "$rc" "TRANSITIVE_ESMFOLD_SOURCE_AND_REAL_ARTIFACT_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R36_R5_KEYERROR_REPAIRED|R36_R4_REPORT_SCHEMA_REPAIRED|R36_R4_REAL_WORKPLAN_REPORT_KEY|OLD_V1_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|OLD_V1_BINDING_AUTHORITY_MUTATED|RECORDS_KEY|IDENTITY_KEY|SEQUENCE_KEY|REAL_WORKPLAN|REAL_WORKPLAN_SHA256|REAL_WORKPLAN_RECORD_COUNT|REACHABLE_SOURCE_COUNT|FUNCTION_PROFILE_COUNT|FASTA_SOURCE_EVIDENCE_COUNT|REAL_FASTA_EVIDENCE_COUNT|SOURCE_FASTA_READY|REAL_FASTA_READY|CANDIDATE_TO_FASTA_READY|COMMAND_SOURCE_EVIDENCE_COUNT|REFERENCED_ARTIFACT_COUNT|ARTIFACT_COMMAND_EVIDENCE_COUNT|LEGACY_COMMAND_READY|HEADER_TO_PDB_READY|TERMINAL_PDB_ROOT_EVIDENCE_COUNT|ACTUAL_TERMINAL_PDB_EVIDENCE_PRESENT|PDB_DESTINATION_MODE|EXTERNAL_OUTPUT_ROOT_READY|BRIDGE_EXTERNAL_OUTPUT_ROOT_SUPPORTED|BRIDGE_EXTENSION_REQUIRED|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|SOURCE_TRUTH_READY|BLOCKERS|CORRECTED_BINDING_AUTHORITY_CONTRACT|CORRECTED_BINDING_FINGERPRINT|CORRECTED_BINDING_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY|CORRECTED_BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
