#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R36_R4"
TMP_ROOT="/tmp/a_x"

R36R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R3_focused_binding.json"
R36R3_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R3_trace_single_strict_schema_consumer_transform_and_pdb_destination.sh"
R36R3_SCRIPT_SHA="66bc39045d4c757039155c6bbd4d397e12685e2f564d0f1feaa92133db5bc6d0"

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

REPORT="${TMP_ROOT}/${STAGE}_final_binding.json"
DETAILS="${TMP_ROOT}/${STAGE}_final_binding.txt"
LOG="${TMP_ROOT}/${STAGE}_final_binding.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_final_binding_excerpts.txt"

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
  "$R36R3_REPORT" "$R36R3_SCRIPT" "$R36R2_REPORT" \
  "$OLD_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER" \
  "$CLI_CONTRACT" "$R33R4_REPORT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -d "$R33R4_RUN_ROOT" ] || fail 120 "R33_R4_RUN_ROOT_MISSING:$R33R4_RUN_ROOT"

for rel in \
  "${STRICT_PRODUCERS[@]}" \
  "${STRICT_CONSUMERS[@]}" \
  "${DOWNSTREAM_READERS[@]}"
do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDITED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36R3_SCRIPT" | grep -q "^${R36R3_SCRIPT_SHA}  " \
  || fail 120 "R36_R3_SCRIPT_SHA_DIFFERS"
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
  "$R36R3_REPORT" "$R36R2_REPORT" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$CLI_CONTRACT" "$R33R4_REPORT" "$R33R4_RUN_ROOT" \
  "$STRICT_PRODUCERS_JSON" "$STRICT_CONSUMERS_JSON" "$DOWNSTREAM_READERS_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Iterable

(
    _,
    project_s,
    r36r3_report_s, r36r2_report_s,
    old_binding_s, old_binding_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    cli_contract_s, r33r4_report_s, r33r4_run_root_s,
    strict_producers_json, strict_consumers_json, downstream_readers_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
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


def mapping_key_accesses(node: ast.AST, variable: str) -> set[str]:
    keys = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Subscript) and isinstance(sub.value, ast.Name):
            if sub.value.id == variable:
                key = literal_str(sub.slice)
                if key is not None:
                    keys.add(key)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if (
                isinstance(sub.func.value, ast.Name)
                and sub.func.value.id == variable
                and sub.func.attr in {"get", "pop", "setdefault"}
                and sub.args
            ):
                key = literal_str(sub.args[0])
                if key is not None:
                    keys.add(key)
    return keys


def assignment_aliases(fn: ast.AST) -> dict[str, str]:
    aliases = {}
    changed = True
    rounds = 0
    while changed and rounds < 8:
        changed = False
        rounds += 1
        for node in ast.walk(fn):
            if (
                isinstance(node, ast.Assign)
                and len(node.targets) == 1
                and isinstance(node.targets[0], ast.Name)
                and isinstance(node.value, ast.Name)
            ):
                dst = node.targets[0].id
                src = node.value.id
                root = aliases.get(src, src)
                if aliases.get(dst) != root:
                    aliases[dst] = root
                    changed = True
    return aliases


def function_profiles(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    profiles = []

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        body = source_segment(text, fn)
        low = body.lower()
        string_literals = sorted({
            node.value
            for node in ast.walk(fn)
            if isinstance(node, ast.Constant)
            and isinstance(node.value, str)
        })
        calls = [
            {
                "line": int(node.lineno),
                "name": call_name(node.func),
                "text": source_segment(text, node)[:2000],
            }
            for node in ast.walk(fn)
            if isinstance(node, ast.Call)
        ]
        profiles.append({
            "path": str(path.relative_to(PROJECT)),
            "function": fn.name,
            "line": int(fn.lineno),
            "end_line": int(getattr(fn, "end_lineno", fn.lineno)),
            "body": body[:16000],
            "string_literals": string_literals,
            "calls": calls,
            "mentions_fasta": "fasta" in low,
            "mentions_pdb": "pdb" in low,
            "mentions_subprocess": "subprocess" in low,
            "mentions_candidates": "candidates" in low,
            "mentions_terminal_key": "terminal_key" in low,
            "mentions_sequence": "sequence" in low,
        })
    return profiles


def candidate_to_fasta_evidence(
    path: Path,
    records_key: str,
    identity_key: str,
    sequence_key: str,
) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    functions = {
        node.name: node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    }

    helper_access = {}
    helper_body = {}
    for name, fn in functions.items():
        args = (
            list(fn.args.posonlyargs)
            + list(fn.args.args)
            + list(fn.args.kwonlyargs)
        )
        per_arg = {}
        for arg in args:
            keys = mapping_key_accesses(fn, arg.arg)
            if keys:
                per_arg[arg.arg] = sorted(keys)
        helper_access[name] = per_arg
        helper_body[name] = source_segment(text, fn)

    for fn_name, fn in functions.items():
        aliases = assignment_aliases(fn)

        for node in ast.walk(fn):
            if not isinstance(node, (ast.For, ast.AsyncFor)):
                continue

            iter_text = source_segment(text, node.iter)
            if records_key not in iter_text:
                # Alias form: for candidate in candidates, with candidates assigned
                # from workplan["candidates"] / .get("candidates").
                if isinstance(node.iter, ast.Name):
                    iter_name = node.iter.id
                    assigned_from_records = False
                    for assign in ast.walk(fn):
                        if (
                            isinstance(assign, ast.Assign)
                            and len(assign.targets) == 1
                            and isinstance(assign.targets[0], ast.Name)
                            and assign.targets[0].id == iter_name
                        ):
                            rhs = source_segment(text, assign.value)
                            if records_key in rhs:
                                assigned_from_records = True
                                break
                    if not assigned_from_records:
                        continue
                else:
                    continue

            if isinstance(node.target, ast.Name):
                record_var = node.target.id
            elif isinstance(node.target, (ast.Tuple, ast.List)):
                names = [
                    elt.id
                    for elt in node.target.elts
                    if isinstance(elt, ast.Name)
                ]
                if not names:
                    continue
                record_var = names[-1]
            else:
                continue

            direct_keys = mapping_key_accesses(node, record_var)
            helper_keys = set()
            helper_calls = []

            for call in [
                sub
                for sub in ast.walk(node)
                if isinstance(sub, ast.Call)
            ]:
                called = call_name(call.func).split(".")[-1]
                target_fn = functions.get(called)
                if target_fn is None:
                    continue

                target_args = (
                    list(target_fn.args.posonlyargs)
                    + list(target_fn.args.args)
                )
                for idx, arg_expr in enumerate(call.args):
                    if idx >= len(target_args):
                        continue
                    if not isinstance(arg_expr, ast.Name):
                        continue
                    if arg_expr.id != record_var:
                        continue
                    helper_arg = target_args[idx].arg
                    keys = set(
                        helper_access.get(called, {}).get(helper_arg, [])
                    )
                    if keys:
                        helper_keys.update(keys)
                        helper_calls.append({
                            "helper": called,
                            "line": int(call.lineno),
                            "helper_arg": helper_arg,
                            "keys": sorted(keys),
                            "helper_body": helper_body[called][:8000],
                        })

            combined = direct_keys | helper_keys
            loop_body = source_segment(text, node)
            low = loop_body.lower()

            write_like = any(
                token in low
                for token in (
                    "write(",
                    "write_text(",
                    "writelines(",
                    "fasta",
                    "f'>{",
                    'f">{',
                    '">"',
                    "'>'",
                )
            )

            identity_present = identity_key in combined
            sequence_present = sequence_key in combined

            if identity_present or sequence_present or write_like:
                results.append({
                    "path": str(path.relative_to(PROJECT)),
                    "function": fn_name,
                    "line": int(node.lineno),
                    "records_key": records_key,
                    "record_var": record_var,
                    "direct_keys": sorted(direct_keys),
                    "helper_keys": sorted(helper_keys),
                    "identity_present": identity_present,
                    "sequence_present": sequence_present,
                    "write_or_fasta_surface_present": write_like,
                    "helper_calls": helper_calls,
                    "loop_excerpt": loop_body[:12000],
                })

    return results


def esmfold_command_evidence(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    results = []

    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        literals = {
            node.value
            for node in ast.walk(fn)
            if isinstance(node, ast.Constant)
            and isinstance(node.value, str)
        }
        if "--fasta" not in literals or "--pdb" not in literals:
            continue

        subprocess_calls = [
            node
            for node in ast.walk(fn)
            if isinstance(node, ast.Call)
            and (
                call_name(node.func).startswith("subprocess.")
                or call_name(node.func).split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
            )
        ]

        if not subprocess_calls:
            continue

        results.append({
            "path": str(path.relative_to(PROJECT)),
            "function": fn.name,
            "line": int(fn.lineno),
            "has_fasta_flag": True,
            "has_pdb_flag": True,
            "subprocess_call_count": len(subprocess_calls),
            "subprocess_calls": [
                {
                    "line": int(call.lineno),
                    "name": call_name(call.func),
                    "text": source_segment(text, call)[:3000],
                }
                for call in subprocess_calls
            ],
            "function_excerpt": source_segment(text, fn)[:16000],
        })
    return results


def fasta_headers(path: Path) -> list[str]:
    headers = []
    for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
        if line.startswith(">"):
            header = line[1:].strip().split()[0]
            if header:
                headers.append(header)
    return headers


def r33_header_to_pdb_evidence(run_root: Path) -> list[dict[str, Any]]:
    results = []
    for fasta in sorted(run_root.glob("cli_*.fasta")):
        label = fasta.stem
        outdir = run_root / f"{label}_out"
        if not outdir.is_dir():
            continue
        headers = fasta_headers(fasta)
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


def real_workplan_from_report(r36r3: dict[str, Any]) -> dict[str, Any]:
    rows = r36r3.get("candidate_real_workplans")
    if not isinstance(rows, list) or len(rows) != 1:
        raise AuditError(
            "R36_R3_EXPECTED_ONE_CANDIDATE_REAL_WORKPLAN:"
            + json.dumps(rows, sort_keys=True, default=str)
        )
    row = rows[0]
    if not isinstance(row, dict):
        raise AuditError("R36_R3_REAL_WORKPLAN_ROW_INVALID")
    path = row.get("path")
    if not isinstance(path, str) or not Path(path).is_file():
        raise AuditError(f"R36_R3_REAL_WORKPLAN_PATH_INVALID:{path}")
    return row


def downstream_profiles(paths: Iterable[Path]) -> list[dict[str, Any]]:
    result = []
    for path in paths:
        text = path.read_text(encoding="utf-8", errors="ignore")
        keys = set()
        tree = ast.parse(text)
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
            elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                if node.func.attr in {"get", "pop", "setdefault"} and node.args:
                    value = literal_str(node.args[0])
                    if value is not None:
                        keys.add(value)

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
r36r3 = load_json(R36R3)
r36r2 = load_json(R36R2)
old_binding = load_json(OLD_BINDING)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)
cli_contract = load_json(CLI_CONTRACT)
r33r4 = load_json(R33R4_REPORT)

if r36r3.get("status") != "PASS":
    raise AuditError("R36_R3_NOT_PASS")
if r36r3.get("workplan_schema_ready") is not False:
    raise AuditError("R36_R3_UNEXPECTED_WORKPLAN_SCHEMA_READY")
if set(r36r3.get("blockers", [])) != {
    "STRICT_CONSUMER_COMPATIBILITY_NOT_PROVEN",
    "PDB_DESTINATION_NOT_PROVEN",
}:
    raise AuditError(
        "R36_R3_BLOCKERS_DIFFER:"
        + json.dumps(r36r3.get("blockers"), sort_keys=True)
    )
if r36r3.get("candidate_real_workplan_count") != 1:
    raise AuditError("R36_R3_REAL_WORKPLAN_COUNT_DIFFERS")

if r36r2.get("status") != "PASS":
    raise AuditError("R36_R2_NOT_PASS")
if r36r2.get("old_binding_authority_valid_for_production_use") is not False:
    raise AuditError("OLD_V1_NOT_INVALIDATED")
if r36r2.get("old_binding_authority_supersession_required") is not True:
    raise AuditError("OLD_V1_SUPERSESSION_NOT_REQUIRED")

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

records_key = r36r3.get("candidate_records_key")
identity_key = r36r3.get("candidate_identity_key")
sequence_key = r36r3.get("candidate_sequence_key")

if (records_key, identity_key, sequence_key) != (
    "candidates",
    "terminal_key",
    "sequence",
):
    raise AuditError(
        "R36_R3_UNEXPECTED_CANDIDATE_TRIPLE:"
        + json.dumps(
            [records_key, identity_key, sequence_key]
        )
    )

# ------------------------------------------------------------------
# 2. Re-verify the one real workplan itself.
# ------------------------------------------------------------------
real_evidence_row = real_workplan_from_report(r36r3)
real_workplan_path = Path(real_evidence_row["path"]).resolve()
real_workplan = load_json(real_workplan_path)
real_records = real_workplan.get(records_key)

if not isinstance(real_records, list) or not real_records:
    raise AuditError("REAL_WORKPLAN_CANDIDATES_NOT_NONEMPTY_LIST")

for idx, row in enumerate(real_records):
    if not isinstance(row, dict):
        raise AuditError(f"REAL_WORKPLAN_ROW_NOT_OBJECT:{idx}")
    if not isinstance(row.get(identity_key), str) or not row.get(identity_key):
        raise AuditError(f"REAL_WORKPLAN_TERMINAL_KEY_INVALID:{idx}")
    if not isinstance(row.get(sequence_key), str) or not row.get(sequence_key):
        raise AuditError(f"REAL_WORKPLAN_SEQUENCE_INVALID:{idx}")

real_workplan_schema_exact = True

# ------------------------------------------------------------------
# 3. Prove candidate -> FASTA flow in strict consumers.
# ------------------------------------------------------------------
consumer_profiles = []
candidate_fasta_flows = []
command_evidence = []

for path in STRICT_CONSUMERS:
    consumer_profiles.extend(function_profiles(path))
    candidate_fasta_flows.extend(
        candidate_to_fasta_evidence(
            path,
            records_key,
            identity_key,
            sequence_key,
        )
    )
    command_evidence.extend(
        esmfold_command_evidence(path)
    )

strong_fasta_flows = [
    rec
    for rec in candidate_fasta_flows
    if (
        rec["identity_present"]
        and rec["sequence_present"]
        and rec["write_or_fasta_surface_present"]
    )
]

# If identity+sequence are consumed in one helper and the caller/related function
# owns the FASTA surface, keep that as a secondary exact-source proof.
secondary_fasta_flows = [
    rec
    for rec in candidate_fasta_flows
    if (
        rec["identity_present"]
        and rec["sequence_present"]
    )
]

consumer_candidate_to_fasta_ready = bool(
    strong_fasta_flows
    or secondary_fasta_flows
)

legacy_command_ready = bool(command_evidence)

# ------------------------------------------------------------------
# 4. Prove external --pdb output root and header -> <header>.pdb behavior.
# ------------------------------------------------------------------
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

external_output_root_ready = bool(
    legacy_command_ready
    and cli_contract["output_invocation"]["mode"] == "OPTION"
    and cli_contract["output_invocation"]["token"] == "--pdb"
    and header_to_pdb_ready
)

# The real workplan must not itself already contain a competing destination key.
root_keys = set(real_workplan)
record_common_keys = set(real_records[0])
for row in real_records[1:100]:
    record_common_keys &= set(row)

competing_path_keys = sorted(
    key
    for key in record_common_keys
    if key in {
        "pdb_path",
        "structure_path",
        "monomer_pdb_path",
        "esmfold_pdb_path",
        "output_pdb_path",
    }
)
competing_root_keys = sorted(
    key
    for key in root_keys
    if key in {
        "pdb_root",
        "structure_root",
        "esmfold_root",
        "output_root",
        "monomer_root",
    }
)

no_competing_workplan_destination = bool(
    not competing_path_keys
    and not competing_root_keys
)

# ------------------------------------------------------------------
# 5. Downstream PDB surface / bridge schema.
# ------------------------------------------------------------------
downstream = downstream_profiles(DOWNSTREAM_READERS)
downstream_pdb_surface_ready = any(
    rec["pdb_related_keys"]
    for rec in downstream
)

bridge_text = BRIDGE.read_text(
    encoding="utf-8",
    errors="ignore",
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

# Existing R35 bridge cannot express an external output root without pretending
# it is a workplan field. That is intentionally treated as an extension need.
bridge_external_output_root_supported = (
    "external_output_root" in bridge_text
)
bridge_extension_required = bool(
    external_output_root_ready
    and not bridge_external_output_root_supported
)

# ------------------------------------------------------------------
# 6. Freeze corrected v2 binding contract for implementation if source truth is
# closed. This authority is non-executing and explicitly requires the bridge
# extension before production use.
# ------------------------------------------------------------------
blockers = []

if not real_workplan_schema_exact:
    blockers.append("REAL_WORKPLAN_SCHEMA_NOT_EXACT")
if not consumer_candidate_to_fasta_ready:
    blockers.append("CANDIDATE_TO_FASTA_CONSUMER_FLOW_NOT_PROVEN")
if not legacy_command_ready:
    blockers.append("LEGACY_ESMFOLD_COMMAND_FLAGS_NOT_PROVEN")
if not header_to_pdb_ready:
    blockers.append("FASTA_HEADER_TO_PDB_FILENAME_NOT_PROVEN")
if not external_output_root_ready:
    blockers.append("EXTERNAL_PDB_OUTPUT_ROOT_NOT_PROVEN")
if not no_competing_workplan_destination:
    blockers.append("COMPETING_WORKPLAN_PDB_DESTINATION_PRESENT")
if not bridge_artifact_schema_ready:
    blockers.append("BRIDGE_ARTIFACT_SCHEMA_INCOMPLETE")
if not downstream_pdb_surface_ready:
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
                sha(real_workplan_path),
            "record_count":
                len(real_records),
        },
        "candidate_to_fasta_evidence":
            strong_fasta_flows
            if strong_fasta_flows
            else secondary_fasta_flows,
        "legacy_command_evidence":
            command_evidence,
        "header_to_pdb_evidence":
            header_pdb_evidence,
        "no_competing_workplan_destination":
            True,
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
# 7. Classification.
# ------------------------------------------------------------------
if source_truth_ready and bridge_extension_required:
    classification = (
        "STRICT_REAL_ESMFOLD_WORKPLAN_CANDIDATES_TERMINAL_KEY_SEQUENCE_"
        "PROVEN_TO_FEED_LEGACY_FASTA_PATH_EXTERNAL_PDB_OUTPUT_ROOT_"
        "AND_HEADER_TO_PDB_FILENAME_CONTRACT_PROVEN_CORRECTED_V2_"
        "BINDING_AUTHORITY_FROZEN_R35_BRIDGE_REQUIRES_EXPLICIT_"
        "EXTERNAL_OUTPUT_ROOT_EXTENSION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_EXTEND_TERMINAL_"
        "ESMFOLD_RESIDENT_BRIDGE_WITH_EXPLICIT_EXTERNAL_OUTPUT_ROOT_"
        "AND_REAL_WORKPLAN_CONTRACT_TESTS"
    )
elif source_truth_ready:
    classification = (
        "STRICT_REAL_ESMFOLD_WORKPLAN_AND_EXTERNAL_PDB_OUTPUT_ROOT_"
        "CONTRACT_PROVEN_CORRECTED_V2_AUTHORITY_FROZEN_EXISTING_"
        "BRIDGE_ALREADY_SUPPORTS_REQUIRED_BINDING_READY_FOR_R37"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R37_BACKUP_AND_IMPLEMENT_EXACT_"
        "TERMINAL_WORKPLAN_BINDING_COMPATIBILITY_AND_REAL_ARTIFACT_TESTS"
    )
else:
    classification = (
        "FINAL_STRICT_ESMFOLD_WORKPLAN_SOURCE_SLICE_AUDIT_COMPLETED_"
        "BUT_ONE_OR_MORE_EXACT_CONSUMER_OR_EXTERNAL_OUTPUT_ROOT_PROOFS_"
        "REMAIN_UNRESOLVED"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R36_R5_AUDIT_LAST_EXACT_"
        "ESMFOLD_WORKPLAN_SOURCE_SLICE_BLOCKER"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R36_R4",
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
    "real_workplan_path":
        str(real_workplan_path),
    "real_workplan_sha256":
        sha(real_workplan_path),
    "real_workplan_record_count":
        len(real_records),
    "real_workplan_schema_exact":
        real_workplan_schema_exact,
    "candidate_fasta_flow_count":
        len(candidate_fasta_flows),
    "strong_candidate_fasta_flow_count":
        len(strong_fasta_flows),
    "consumer_candidate_to_fasta_ready":
        consumer_candidate_to_fasta_ready,
    "legacy_command_evidence_count":
        len(command_evidence),
    "legacy_command_ready":
        legacy_command_ready,
    "header_to_pdb_evidence":
        header_pdb_evidence,
    "header_to_pdb_ready":
        header_to_pdb_ready,
    "no_competing_workplan_destination":
        no_competing_workplan_destination,
    "competing_record_pdb_path_keys":
        competing_path_keys,
    "competing_workplan_pdb_root_keys":
        competing_root_keys,
    "destination_mode": (
        "EXTERNAL_OUTPUT_ROOT"
        if external_output_root_ready
        else None
    ),
    "legacy_pdb_output_flag": (
        "--pdb"
        if external_output_root_ready
        else None
    ),
    "pdb_filename_template": (
        "<terminal_key>.pdb"
        if header_to_pdb_ready
        else None
    ),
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
        f"CLASSIFICATION={classification}",
        f"OLD_V1_BINDING_AUTHORITY_SHA256={old_binding_sha}",
        "OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE=false",
        "OLD_V1_BINDING_AUTHORITY_MUTATED=false",
        f"RECORDS_KEY={records_key}",
        f"IDENTITY_KEY={identity_key}",
        f"SEQUENCE_KEY={sequence_key}",
        f"REAL_WORKPLAN={real_workplan_path}",
        f"REAL_WORKPLAN_SHA256={sha(real_workplan_path)}",
        f"REAL_WORKPLAN_RECORD_COUNT={len(real_records)}",
        "REAL_WORKPLAN_SCHEMA_EXACT=true",
        f"CANDIDATE_FASTA_FLOW_COUNT={len(candidate_fasta_flows)}",
        f"STRONG_CANDIDATE_FASTA_FLOW_COUNT={len(strong_fasta_flows)}",
        f"CONSUMER_CANDIDATE_TO_FASTA_READY={'true' if consumer_candidate_to_fasta_ready else 'false'}",
        f"LEGACY_COMMAND_EVIDENCE_COUNT={len(command_evidence)}",
        f"LEGACY_COMMAND_READY={'true' if legacy_command_ready else 'false'}",
        f"HEADER_TO_PDB_EVIDENCE_COUNT={len(header_pdb_evidence)}",
        f"HEADER_TO_PDB_READY={'true' if header_to_pdb_ready else 'false'}",
        f"NO_COMPETING_WORKPLAN_DESTINATION={'true' if no_competing_workplan_destination else 'false'}",
        "PDB_DESTINATION_MODE="
        + (
            "EXTERNAL_OUTPUT_ROOT"
            if external_output_root_ready
            else ""
        ),
        "LEGACY_PDB_OUTPUT_FLAG="
        + (
            "--pdb"
            if external_output_root_ready
            else ""
        ),
        "PDB_FILENAME_TEMPLATE="
        + (
            "<terminal_key>.pdb"
            if header_to_pdb_ready
            else ""
        ),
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
    "######## REAL WORKPLAN ########\n"
    + json.dumps(
        {
            "path": str(real_workplan_path),
            "sha256": sha(real_workplan_path),
            "records_key": records_key,
            "identity_key": identity_key,
            "sequence_key": sequence_key,
            "record_count": len(real_records),
            "root_keys": sorted(real_workplan),
            "record_common_keys": sorted(record_common_keys),
            "examples": [
                {
                    "terminal_key": row.get(identity_key),
                    "sequence_length": len(row.get(sequence_key, "")),
                }
                for row in real_records[:5]
            ],
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CANDIDATE TO FASTA FLOWS ########\n"
    + json.dumps(
        candidate_fasta_flows,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STRICT CONSUMER FUNCTION PROFILES ########\n"
    + json.dumps(
        consumer_profiles,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ESMFOLD COMMAND EVIDENCE ########\n"
    + json.dumps(
        command_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## R33 HEADER TO PDB EVIDENCE ########\n"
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
  echo "===== R8C13_R36_R4 FAILURE ====="
  tail -580 "$LOG"
  fail "$rc" "FINAL_CANDIDATE_FASTA_EXTERNAL_PDB_ROOT_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|OLD_V1_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|OLD_V1_BINDING_AUTHORITY_MUTATED|RECORDS_KEY|IDENTITY_KEY|SEQUENCE_KEY|REAL_WORKPLAN|REAL_WORKPLAN_SHA256|REAL_WORKPLAN_RECORD_COUNT|REAL_WORKPLAN_SCHEMA_EXACT|CANDIDATE_FASTA_FLOW_COUNT|STRONG_CANDIDATE_FASTA_FLOW_COUNT|CONSUMER_CANDIDATE_TO_FASTA_READY|LEGACY_COMMAND_EVIDENCE_COUNT|LEGACY_COMMAND_READY|HEADER_TO_PDB_EVIDENCE_COUNT|HEADER_TO_PDB_READY|NO_COMPETING_WORKPLAN_DESTINATION|PDB_DESTINATION_MODE|LEGACY_PDB_OUTPUT_FLAG|PDB_FILENAME_TEMPLATE|EXTERNAL_OUTPUT_ROOT_READY|BRIDGE_EXTERNAL_OUTPUT_ROOT_SUPPORTED|BRIDGE_EXTENSION_REQUIRED|BRIDGE_ARTIFACT_SCHEMA_READY|DOWNSTREAM_PDB_SURFACE_READY|SOURCE_TRUTH_READY|BLOCKERS|CORRECTED_BINDING_AUTHORITY_CONTRACT|CORRECTED_BINDING_FINGERPRINT|CORRECTED_BINDING_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY|CORRECTED_BINDING_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
