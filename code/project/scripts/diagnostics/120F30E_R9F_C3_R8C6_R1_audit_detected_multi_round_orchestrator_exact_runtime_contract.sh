#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C6_R1"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_detected_multi_round_orchestrator_exact_runtime_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_detected_multi_round_orchestrator_exact_runtime_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_detected_multi_round_orchestrator_exact_runtime_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_source_excerpts.txt"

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

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Iterable

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()
EXCERPTS = Path(sys.argv[4]).resolve()

TARGET_ID = "pdl1_generic_v1"

# Frozen prerequisite authorities / artifacts.
CLOSURE_AUTH_SHA = "82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
CLOSURE_AUTH = (
    PROJECT
    / "cache/validated_search_only_behavioral_closure_authorities"
    / f"{CLOSURE_AUTH_SHA}.json"
)

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

CANDIDATE = (
    PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
)
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"
LEDGER = PROJECT / "cache/interleaved_terminal_candidate_ledgers" / f"{LEDGER_SHA}.json"
WAVE2 = PROJECT / "cache/interleaved_mcts_wave_runs" / f"{WAVE2_SHA}.json"

CLOSURE_CONTRACT = "validated-search-only-candidate-behavioral-closure-authority-v1"

# Exact source identities returned by R8C6.  R8C6_R1 is a source-contract audit,
# so fail closed if any of these already changed.
FOCUSED_SOURCE_SHA = {
    "src/foldbindrl/mcts/interleaved_terminal_portfolio.py":
        "8041f650d2032e30eb842af7e81ee31e21410fabe62be7c3fe63a9f06c3e5bc2",
    "scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py":
        "6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
    "scripts/data/commit_interleaved_native_terminal_backups.py":
        "cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8",
    "src/foldbindrl/mcts/interleaved_wave_continuation.py":
        "ebff8b648998545e65cfe9880775d37e8126e3b516a4af79bd65be38bd842b84",
    "src/foldbindrl/mcts/packing_puct_tree_snapshot.py":
        "695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df",
    "scripts/run/run_gpu3_packing_puct_search.py":
        "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60",
    "src/foldbindrl/mcts/terminal_candidate_portfolio.py":
        "263a0093c0e5f1ead8adf9eba43818d6d0defa138b0cd0ebb97914b13f421331",
    "src/foldbindrl/mcts/interleaved_wave_contract.py":
        "dc5db6075818fd48fa4cddd6d8699ca2957ad4f158d85a856ae150a56b5a8109",
    "scripts/run/run_production_learning_cycle.py":
        "d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f",
    "src/foldbindrl/mcts/native_terminal_backup.py":
        "528ac1dde28c2865cbf7382e71c65bcf1f67996d91672ff404010a90cac1ecdd",
    "src/foldbindrl/mcts/expanded_interleaved_wave.py":
        "45193bb32e4345bb21e60b5698cf4defd557c67ef254ff3328183df51d9f71f9",
    "src/foldbindrl/mcts/multi_root_native_terminal.py":
        "d4a0013b7ad257bb517a792cd5fefc29400f5f52e98ac162f02d61de4ed28daf",
}

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_file(path: Path, label: str, expected_sha: str | None = None) -> Path:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    path = path.resolve()
    if expected_sha is not None:
        observed = sha256_file(path)
        if observed != expected_sha:
            raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected_sha}")
    return path

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def recursive_pairs(x: Any):
    if isinstance(x, dict):
        for k, v in x.items():
            yield str(k), v
            yield from recursive_pairs(v)
    elif isinstance(x, list):
        for v in x:
            yield from recursive_pairs(v)

def contains_scalar(x: Any, target: Any) -> bool:
    if isinstance(x, dict):
        return any(
            contains_scalar(k, target) or contains_scalar(v, target)
            for k, v in x.items()
        )
    if isinstance(x, list):
        return any(contains_scalar(v, target) for v in x)
    return x == target

# ---------------------------------------------------------------------------
# 1. Frozen prerequisite boundary.
# ---------------------------------------------------------------------------
require_file(CLOSURE_AUTH, "BEHAVIORAL_CLOSURE_AUTHORITY", CLOSURE_AUTH_SHA)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)
require_file(LEDGER, "FROZEN_TERMINAL_LEDGER", LEDGER_SHA)
require_file(WAVE2, "FROZEN_WAVE2", WAVE2_SHA)

closure = load_json(CLOSURE_AUTH)
registry = load_json(REGISTRY)

if closure.get("contract") != CLOSURE_CONTRACT:
    raise BoundaryError(
        f"CLOSURE_AUTHORITY_CONTRACT_DIFFERS:{closure.get('contract')}"
    )
for key in (
    "behavioral_closure_confirmed",
    "packing_policy_search_behavior_model_problem_closed",
    "validated_repaired_checkpoint",
    "eligible_for_multi_round_native_backup_engineering",
):
    if closure.get(key) is not True:
        raise BoundaryError(f"CLOSURE_AUTHORITY_REQUIRED_TRUE_DIFFERS:{key}")

if closure.get("multi_round_native_backup_execution_allowed_yet") is not False:
    raise BoundaryError("MULTI_ROUND_EXECUTION_ALREADY_ALLOWED")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("ACTIVE_GEN3_REGISTRY_REFERENCE_MISSING")
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")

focused_paths: dict[str, Path] = {}
for rel, expected_sha in FOCUSED_SOURCE_SHA.items():
    p = require_file(PROJECT / rel, f"FOCUSED_SOURCE:{rel}", expected_sha)
    focused_paths[rel] = p

# ---------------------------------------------------------------------------
# 2. Exact AST/source index for the focused implementation.
# ---------------------------------------------------------------------------
def callable_name(node: ast.AST) -> str | None:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts: list[str] = []
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return None

def assigned_names(node: ast.AST) -> list[str]:
    names: list[str] = []
    if isinstance(node, ast.Name):
        names.append(node.id)
    elif isinstance(node, (ast.Tuple, ast.List)):
        for elt in node.elts:
            names.extend(assigned_names(elt))
    elif isinstance(node, ast.Attribute):
        name = callable_name(node)
        if name:
            names.append(name)
    return names

def expression_text(text: str, node: ast.AST) -> str:
    try:
        segment = ast.get_source_segment(text, node)
    except Exception:
        segment = None
    return (segment or "").strip()

SOURCE_TERMS = {
    "search": (
        "search", "simulation", "select", "expand", "puct", "continuation",
    ),
    "terminal_request": (
        "terminal_request", "terminal candidate", "terminal_candidate",
        "pending_terminal", "candidate_request",
    ),
    "terminal_evaluation": (
        "terminal_evaluation", "evaluate_terminal", "terminal_result",
        "reward_ready", "reward",
    ),
    "native_backup": (
        "native_terminal_backup", "native_backup", "terminal_tree_backup",
        "apply_native", "commit_interleaved_native",
    ),
    "exactly_once": (
        "exactly_once", "exactly-once", "committed", "duplicate",
    ),
    "tree_state": (
        "visit_count", "value_sum", "mean_value", "children",
        "root_visit", "q_value",
    ),
    "snapshot": (
        "snapshot", "tree_state", "serialize", "roundtrip",
    ),
    "resume": (
        "resume", "restore", "continuation", "from_snapshot",
        "load_snapshot",
    ),
    "checkpoint": (
        "checkpoint_sha256", "checkpoint", "model_state_fingerprint",
    ),
    "ledger": (
        "ledger", "committed", "event_id", "event_identity", "fingerprint",
    ),
}

function_index: list[dict[str, Any]] = []
class_index: list[dict[str, Any]] = []
source_text: dict[str, str] = {}
source_lines: dict[str, list[str]] = {}

for rel, path in focused_paths.items():
    text = path.read_text(encoding="utf-8")
    source_text[rel] = text
    source_lines[rel] = text.splitlines()
    tree = ast.parse(text)

    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            start = int(node.lineno)
            end = int(getattr(node, "end_lineno", node.lineno))
            body = "\n".join(source_lines[rel][start - 1:end])
            low = body.lower()
            flags = {
                key: any(term in low for term in terms)
                for key, terms in SOURCE_TERMS.items()
            }
            if any(flags.values()):
                class_index.append({
                    "path": rel,
                    "sha256": FOCUSED_SOURCE_SHA[rel],
                    "name": node.name,
                    "start_line": start,
                    "end_line": end,
                    "flags": flags,
                })

        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue

        start = int(node.lineno)
        end = int(getattr(node, "end_lineno", node.lineno))
        body = "\n".join(source_lines[rel][start - 1:end])
        low = body.lower()

        calls: list[dict[str, Any]] = []
        assignments: list[dict[str, Any]] = []
        returns: list[str] = []
        guards: list[dict[str, Any]] = []
        loops: list[dict[str, Any]] = []

        for inner in ast.walk(node):
            if isinstance(inner, ast.Call):
                name = callable_name(inner.func)
                calls.append({
                    "line": int(getattr(inner, "lineno", -1)),
                    "name": name,
                    "text": expression_text(text, inner)[:1000],
                })
            elif isinstance(inner, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
                targets: list[str] = []
                value: ast.AST | None = None
                if isinstance(inner, ast.Assign):
                    for target in inner.targets:
                        targets.extend(assigned_names(target))
                    value = inner.value
                elif isinstance(inner, ast.AnnAssign):
                    targets.extend(assigned_names(inner.target))
                    value = inner.value
                else:
                    targets.extend(assigned_names(inner.target))
                    value = inner.value
                assignments.append({
                    "line": int(getattr(inner, "lineno", -1)),
                    "targets": targets,
                    "value": expression_text(text, value)[:1000] if value else "",
                })
            elif isinstance(inner, ast.Return):
                returns.append(expression_text(text, inner.value)[:1000] if inner.value else "")
            elif isinstance(inner, ast.If):
                guards.append({
                    "line": int(getattr(inner, "lineno", -1)),
                    "test": expression_text(text, inner.test)[:1000],
                })
            elif isinstance(inner, (ast.For, ast.AsyncFor, ast.While)):
                if isinstance(inner, ast.While):
                    desc = expression_text(text, inner.test)
                    kind = "while"
                else:
                    desc = expression_text(text, inner)
                    kind = "for"
                loops.append({
                    "line": int(getattr(inner, "lineno", -1)),
                    "kind": kind,
                    "text": desc[:1000],
                })

        flags = {
            key: any(term in low for term in terms)
            for key, terms in SOURCE_TERMS.items()
        }

        args = [a.arg for a in node.args.args]
        function_index.append({
            "path": rel,
            "sha256": FOCUSED_SOURCE_SHA[rel],
            "name": node.name,
            "start_line": start,
            "end_line": end,
            "args": args,
            "flags": flags,
            "calls": sorted(calls, key=lambda x: x["line"]),
            "assignments": sorted(assignments, key=lambda x: x["line"]),
            "returns": returns,
            "guards": sorted(guards, key=lambda x: x["line"]),
            "loops": sorted(loops, key=lambda x: x["line"]),
        })

# ---------------------------------------------------------------------------
# 3. Build exact call graph among focused functions.
# ---------------------------------------------------------------------------
by_leaf: dict[str, list[dict[str, Any]]] = defaultdict(list)
for rec in function_index:
    by_leaf[rec["name"]].append(rec)

call_edges: list[dict[str, Any]] = []
for caller in function_index:
    for call in caller["calls"]:
        name = call["name"]
        if not name:
            continue
        leaf = name.split(".")[-1]
        for callee in by_leaf.get(leaf, []):
            call_edges.append({
                "caller_path": caller["path"],
                "caller_symbol": caller["name"],
                "caller_line": call["line"],
                "call_name": name,
                "callee_path": callee["path"],
                "callee_symbol": callee["name"],
                "callee_start_line": callee["start_line"],
            })

# ---------------------------------------------------------------------------
# 4. Exact authorities for each runtime responsibility.
# ---------------------------------------------------------------------------
def has_call_matching(rec: dict[str, Any], pattern: str) -> bool:
    rx = re.compile(pattern, re.I)
    return any(
        call["name"] and rx.search(call["name"])
        for call in rec["calls"]
    )

def body_for(rec: dict[str, Any]) -> str:
    lines = source_lines[rec["path"]]
    return "\n".join(lines[rec["start_line"] - 1:rec["end_line"]])

backup_commit_functions = [
    r for r in function_index
    if r["flags"]["native_backup"]
    and r["flags"]["exactly_once"]
    and (
        has_call_matching(r, r"(apply|commit|backup)")
        or "committed" in body_for(r).lower()
    )
]

exact_committed_guard_functions = []
for r in function_index:
    body = body_for(r)
    low = body.lower()
    if "position in committed" in low:
        exact_committed_guard_functions.append(r)

snapshot_functions = [
    r for r in function_index
    if r["flags"]["snapshot"] and r["flags"]["tree_state"]
]
restore_functions = [
    r for r in function_index
    if r["flags"]["resume"] and (
        r["flags"]["snapshot"] or r["flags"]["tree_state"]
    )
]
continuation_functions = [
    r for r in function_index
    if r["flags"]["resume"] and r["flags"]["search"]
]
checkpoint_bound_functions = [
    r for r in function_index
    if r["flags"]["checkpoint"] and (
        r["flags"]["search"] or r["flags"]["resume"] or r["flags"]["snapshot"]
    )
]

# Native backup should touch value/visit statistics.
native_backup_stats_functions = [
    r for r in function_index
    if r["flags"]["native_backup"] and r["flags"]["tree_state"]
]

# Event identity / ledger authorities.
event_identity_functions = [
    r for r in function_index
    if r["flags"]["ledger"] and (
        r["flags"]["terminal_request"] or r["flags"]["native_backup"]
    )
]

# ---------------------------------------------------------------------------
# 5. Analyze exact orchestration shape, not merely keyword co-occurrence.
# ---------------------------------------------------------------------------
SEARCH_CALL_RE = re.compile(
    r"(search|continuation|run_wave|execute_wave|resumable|simulate)", re.I
)
BACKUP_CALL_RE = re.compile(
    r"(commit.*backup|native.*backup|apply.*backup|backup.*terminal)", re.I
)
TERMINAL_CALL_RE = re.compile(
    r"(terminal|portfolio|candidate|evaluate)", re.I
)

runtime_orchestrators: list[dict[str, Any]] = []
stagewise_candidates: list[dict[str, Any]] = []

for r in function_index:
    calls = [c for c in r["calls"] if c["name"]]
    search_calls = [c for c in calls if SEARCH_CALL_RE.search(c["name"])]
    backup_calls = [c for c in calls if BACKUP_CALL_RE.search(c["name"])]
    terminal_calls = [c for c in calls if TERMINAL_CALL_RE.search(c["name"])]

    ordered_search_backup_search = False
    if search_calls and backup_calls:
        search_lines = sorted(c["line"] for c in search_calls)
        backup_lines = sorted(c["line"] for c in backup_calls)
        for b in backup_lines:
            if any(s < b for s in search_lines) and any(s > b for s in search_lines):
                ordered_search_backup_search = True
                break

    rec = {
        "path": r["path"],
        "sha256": r["sha256"],
        "symbol": r["name"],
        "start_line": r["start_line"],
        "end_line": r["end_line"],
        "loop_count": len(r["loops"]),
        "search_calls": search_calls,
        "terminal_calls": terminal_calls,
        "backup_calls": backup_calls,
        "ordered_search_backup_search": ordered_search_backup_search,
        "checkpoint_semantics": r["flags"]["checkpoint"],
        "resume_semantics": r["flags"]["resume"],
        "snapshot_semantics": r["flags"]["snapshot"],
    }

    # A true one-function runtime loop must have:
    #   loop + search + terminal/backup + continuation/repeated search.
    if (
        len(r["loops"]) >= 1
        and search_calls
        and backup_calls
        and (
            ordered_search_backup_search
            or r["flags"]["resume"]
            or len(search_calls) >= 2
        )
    ):
        runtime_orchestrators.append(rec)
    elif search_calls and (backup_calls or terminal_calls):
        stagewise_candidates.append(rec)

# ---------------------------------------------------------------------------
# 6. Verify whether continuation consumes POST-backup state, not pre-backup.
# ---------------------------------------------------------------------------
# We inspect assignments/calls containing snapshot/backup/continuation and look
# for shared variable names. This is still static evidence, so report exact
# matched symbols and fail closed if the data-flow is not explicit.
def variable_tokens(text: str) -> set[str]:
    return set(re.findall(r"\b[A-Za-z_][A-Za-z0-9_]*\b", text))

post_backup_to_continuation_evidence: list[dict[str, Any]] = []

for r in function_index:
    relevant = []
    for c in r["calls"]:
        name = (c["name"] or "").lower()
        if any(t in name for t in (
            "backup", "snapshot", "resume", "continuation", "restore", "search"
        )):
            relevant.append(c)

    if not relevant:
        continue

    # Map assignment target <- call expression.
    backup_outputs: list[tuple[int, set[str], str]] = []
    continuation_inputs: list[tuple[int, set[str], str]] = []
    snapshot_outputs: list[tuple[int, set[str], str]] = []

    for a in r["assignments"]:
        value_low = a["value"].lower()
        targets = set(a["targets"])
        if "backup" in value_low or "commit" in value_low:
            backup_outputs.append((a["line"], targets, a["value"]))
        if "snapshot" in value_low or "serialize" in value_low:
            snapshot_outputs.append((a["line"], targets, a["value"]))

    for c in r["calls"]:
        name_low = (c["name"] or "").lower()
        if any(t in name_low for t in ("continuation", "resume", "restore", "search")):
            continuation_inputs.append(
                (c["line"], variable_tokens(c["text"]), c["text"])
            )

    # Explicit direct chain:
    # backup output variable -> snapshot -> continuation, or
    # backup output variable -> continuation.
    for b_line, b_vars, b_text in backup_outputs:
        for c_line, c_vars, c_text in continuation_inputs:
            if c_line <= b_line:
                continue
            shared = sorted(b_vars & c_vars)
            if shared:
                post_backup_to_continuation_evidence.append({
                    "path": r["path"],
                    "symbol": r["name"],
                    "backup_line": b_line,
                    "continuation_line": c_line,
                    "shared_variables": shared,
                    "backup_expression": b_text,
                    "continuation_expression": c_text,
                    "mode": "DIRECT_BACKUP_OUTPUT_TO_CONTINUATION",
                })

        for s_line, s_vars, s_text in snapshot_outputs:
            if s_line <= b_line:
                continue
            shared_bs = b_vars & variable_tokens(s_text)
            if not shared_bs:
                continue
            for c_line, c_vars, c_text in continuation_inputs:
                if c_line <= s_line:
                    continue
                shared_sc = s_vars & c_vars
                if shared_sc:
                    post_backup_to_continuation_evidence.append({
                        "path": r["path"],
                        "symbol": r["name"],
                        "backup_line": b_line,
                        "snapshot_line": s_line,
                        "continuation_line": c_line,
                        "shared_backup_snapshot_variables": sorted(shared_bs),
                        "shared_snapshot_continuation_variables": sorted(shared_sc),
                        "backup_expression": b_text,
                        "snapshot_expression": s_text,
                        "continuation_expression": c_text,
                        "mode": "BACKUP_OUTPUT_TO_SNAPSHOT_TO_CONTINUATION",
                    })

# ---------------------------------------------------------------------------
# 7. Snapshot contract: does persisted tree state include N/W/value information?
# ---------------------------------------------------------------------------
SNAPSHOT_REQUIRED_TERMS = ("visit", "value_sum", "children")
snapshot_contract_records = []
for r in snapshot_functions:
    body = body_for(r).lower()
    present = {term: (term in body) for term in SNAPSHOT_REQUIRED_TERMS}
    snapshot_contract_records.append({
        "path": r["path"],
        "sha256": r["sha256"],
        "symbol": r["name"],
        "start_line": r["start_line"],
        "end_line": r["end_line"],
        "required_terms": present,
        "all_required_terms_present": all(present.values()),
    })

snapshot_preserves_qnw = any(
    rec["all_required_terms_present"] for rec in snapshot_contract_records
)

# ---------------------------------------------------------------------------
# 8. Checkpoint binding across continuation.
# ---------------------------------------------------------------------------
checkpoint_chain_records = []
for r in checkpoint_bound_functions:
    body = body_for(r)
    low = body.lower()
    checkpoint_chain_records.append({
        "path": r["path"],
        "sha256": r["sha256"],
        "symbol": r["name"],
        "start_line": r["start_line"],
        "end_line": r["end_line"],
        "has_checkpoint_sha256": "checkpoint_sha256" in low,
        "has_mismatch_guard": (
            "differs" in low or "mismatch" in low or "!=" in body
        ),
        "has_resume_or_continuation": (
            "resume" in low or "continuation" in low or "snapshot" in low
        ),
    })

checkpoint_frozen_across_continuation = any(
    r["has_checkpoint_sha256"]
    and r["has_mismatch_guard"]
    and r["has_resume_or_continuation"]
    for r in checkpoint_chain_records
)

# ---------------------------------------------------------------------------
# 9. Exactly-once semantics: distinguish SOURCE guard from persisted ledger
#    schema. R8C6's `ledger_has_committed_semantics=false` must not be treated
#    as a missing primitive without this audit.
# ---------------------------------------------------------------------------
ledger_doc = load_json(LEDGER)
ledger_pairs = list(recursive_pairs(ledger_doc))
ledger_key_set = sorted(set(k for k, _ in ledger_pairs))

ledger_identity_keys = [
    k for k in ledger_key_set
    if any(t in k.lower() for t in ("event", "identity", "fingerprint", "candidate"))
]
ledger_backup_keys = [
    k for k in ledger_key_set
    if any(t in k.lower() for t in ("backup", "native", "terminal"))
]

source_has_position_in_committed = bool(exact_committed_guard_functions)
source_has_exactly_once_backup = bool(backup_commit_functions)
source_has_event_identity = bool(event_identity_functions)
persisted_ledger_has_identity = bool(ledger_identity_keys)

exactly_once_runtime_primitive_ready = bool(
    source_has_position_in_committed
    and source_has_exactly_once_backup
    and source_has_event_identity
    and persisted_ledger_has_identity
)

# ---------------------------------------------------------------------------
# 10. Determine real implementation shape.
# ---------------------------------------------------------------------------
same_tree_state_ready = bool(
    snapshot_preserves_qnw
    and restore_functions
    and continuation_functions
)

post_backup_continuation_explicit = bool(post_backup_to_continuation_evidence)

complete_runtime_loop_present = bool(runtime_orchestrators)

if complete_runtime_loop_present and post_backup_continuation_explicit:
    classification = (
        "COMPLETE_SAME_TREE_MULTI_ROUND_NATIVE_BACKUP_RUNTIME_LOOP_AND_EXPLICIT_"
        "POST_BACKUP_CONTINUATION_DATAFLOW_CONFIRMED_EXISTING_IMPLEMENTATION_"
        "SHOULD_BE_REUSED_NOT_REBUILT"
    )
    architecture = "EXISTING_COMPLETE_RUNTIME_LOOP"
    source_engineering_allowed = False
    runtime_canary_allowed_yet = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_AUDIT_EXISTING_COMPLETE_MULTI_ROUND_RUNTIME_"
        "INPUT_OUTPUT_AND_CONTROLLED_CANARY_CONTRACT"
    )
elif complete_runtime_loop_present and not post_backup_continuation_explicit:
    classification = (
        "MULTI_ROUND_RUNTIME_LOOP_DETECTED_BUT_POST_BACKUP_TO_CONTINUATION_"
        "STATE_DATAFLOW_NOT_EXPLICITLY_PROVEN_REQUIRES_FOCUSED_DATAFLOW_AUDIT"
    )
    architecture = "EXISTING_LOOP_DATAFLOW_UNPROVEN"
    source_engineering_allowed = False
    runtime_canary_allowed_yet = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_AUDIT_EXACT_POST_BACKUP_SNAPSHOT_"
        "CONTINUATION_DATAFLOW"
    )
elif same_tree_state_ready and exactly_once_runtime_primitive_ready:
    classification = (
        "SAME_TREE_CONTINUATION_AND_EXACTLY_ONCE_NATIVE_BACKUP_PRIMITIVES_"
        "CONFIRMED_BUT_NO_SINGLE_COMPLETE_MULTI_ROUND_RUNTIME_LOOP_PROVEN_"
        "EXISTING_FLOW_IS_STAGEWISE_THIN_ORCHESTRATOR_BOUNDARY_REQUIRED"
    )
    architecture = "STAGEWISE_COMPONENT_CHAIN"
    source_engineering_allowed = False
    runtime_canary_allowed_yet = False
    next_stage = (
        "120F30E_R9F_C3_R8C7_AUDIT_MINIMAL_TOP_LEVEL_ORCHESTRATOR_"
        "MODIFICATION_TARGETS_AND_TEST_CONTRACTS"
    )
else:
    classification = (
        "MULTI_ROUND_NATIVE_BACKUP_RUNTIME_CONTRACT_REMAINS_INCOMPLETE_"
        "FOCUSED_PRIMITIVE_OR_SNAPSHOT_DATAFLOW_REPAIR_BOUNDARY_REQUIRED"
    )
    architecture = "INCOMPLETE_OR_UNPROVEN_COMPONENT_CHAIN"
    source_engineering_allowed = False
    runtime_canary_allowed_yet = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_AUDIT_MISSING_NATIVE_BACKUP_OR_"
        "SAME_TREE_CONTINUATION_PRIMITIVE"
    )

# ---------------------------------------------------------------------------
# 11. Focused source excerpts for exact human review.
# ---------------------------------------------------------------------------
def excerpt(rec: dict[str, Any], pad: int = 3) -> str:
    lines = source_lines[rec["path"]]
    lo = max(1, rec["start_line"] - pad)
    hi = min(len(lines), rec["end_line"] + pad)
    content = "\n".join(
        f"{i:05d}: {lines[i - 1]}"
        for i in range(lo, hi + 1)
    )
    return (
        f"\n===== {rec['path']} :: {rec['name']} "
        f"[{rec['start_line']}-{rec['end_line']}] "
        f"sha256={rec['sha256']} =====\n{content}\n"
    )

excerpt_groups = [
    ("EXACT_POSITION_IN_COMMITTED_GUARDS", exact_committed_guard_functions),
    ("BACKUP_COMMIT_FUNCTIONS", backup_commit_functions),
    ("NATIVE_BACKUP_STATS_FUNCTIONS", native_backup_stats_functions),
    ("SNAPSHOT_FUNCTIONS", snapshot_functions),
    ("RESTORE_FUNCTIONS", restore_functions),
    ("CONTINUATION_FUNCTIONS", continuation_functions),
    ("EVENT_IDENTITY_FUNCTIONS", event_identity_functions),
]

excerpt_text = []
seen_excerpt = set()
for title, rows in excerpt_groups:
    excerpt_text.append(f"\n\n######## {title} ########\n")
    for rec in rows[:12]:
        key = (rec["path"], rec["name"], rec["start_line"])
        if key in seen_excerpt:
            continue
        seen_excerpt.add(key)
        excerpt_text.append(excerpt(rec))

for title, rows in (
    ("TRUE_RUNTIME_ORCHESTRATOR_CANDIDATES", runtime_orchestrators),
    ("STAGEWISE_ORCHESTRATOR_CANDIDATES", stagewise_candidates),
):
    excerpt_text.append(f"\n\n######## {title} ########\n")
    for runtime in rows[:12]:
        matches = [
            r for r in function_index
            if r["path"] == runtime["path"]
            and r["name"] == runtime["symbol"]
            and r["start_line"] == runtime["start_line"]
        ]
        for rec in matches:
            key = (rec["path"], rec["name"], rec["start_line"])
            if key in seen_excerpt:
                continue
            seen_excerpt.add(key)
            excerpt_text.append(excerpt(rec))

EXCERPTS.write_text("".join(excerpt_text), encoding="utf-8")

# ---------------------------------------------------------------------------
# 12. Compact focused source inventory.
# ---------------------------------------------------------------------------
def compact_function(rec: dict[str, Any]) -> dict[str, Any]:
    return {
        "path": rec["path"],
        "sha256": rec["sha256"],
        "symbol": rec["name"],
        "start_line": rec["start_line"],
        "end_line": rec["end_line"],
        "args": rec["args"],
        "loops": rec["loops"],
        "calls": rec["calls"],
        "guards": rec["guards"],
        "returns": rec["returns"],
    }

report = {
    "stage": "120F30E_R9F_C3_R8C6_R1",
    "status": "PASS",
    "classification": classification,
    "architecture_classification": architecture,
    "behavioral_closure_authority_sha256": CLOSURE_AUTH_SHA,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "multi_round_native_backup_execution_allowed_yet": False,
    "focused_source_sha256": FOCUSED_SOURCE_SHA,
    "function_index_count": len(function_index),
    "class_index_count": len(class_index),
    "call_edge_count": len(call_edges),
    "call_edges": call_edges,
    "exact_position_in_committed_guard_count": len(exact_committed_guard_functions),
    "backup_commit_function_count": len(backup_commit_functions),
    "native_backup_stats_function_count": len(native_backup_stats_functions),
    "snapshot_function_count": len(snapshot_functions),
    "restore_function_count": len(restore_functions),
    "continuation_function_count": len(continuation_functions),
    "event_identity_function_count": len(event_identity_functions),
    "checkpoint_bound_function_count": len(checkpoint_bound_functions),
    "runtime_orchestrator_count": len(runtime_orchestrators),
    "stagewise_candidate_count": len(stagewise_candidates),
    "runtime_orchestrators": runtime_orchestrators,
    "stagewise_candidates": stagewise_candidates,
    "post_backup_to_continuation_evidence_count": len(post_backup_to_continuation_evidence),
    "post_backup_to_continuation_evidence": post_backup_to_continuation_evidence,
    "snapshot_contract_records": snapshot_contract_records,
    "snapshot_preserves_qnw": snapshot_preserves_qnw,
    "same_tree_state_ready": same_tree_state_ready,
    "checkpoint_chain_records": checkpoint_chain_records,
    "checkpoint_frozen_across_continuation": checkpoint_frozen_across_continuation,
    "source_has_position_in_committed": source_has_position_in_committed,
    "source_has_exactly_once_backup": source_has_exactly_once_backup,
    "source_has_event_identity": source_has_event_identity,
    "persisted_ledger_has_identity": persisted_ledger_has_identity,
    "ledger_identity_keys": ledger_identity_keys,
    "ledger_backup_keys": ledger_backup_keys,
    "exactly_once_runtime_primitive_ready": exactly_once_runtime_primitive_ready,
    "complete_runtime_loop_present": complete_runtime_loop_present,
    "post_backup_continuation_explicit": post_backup_continuation_explicit,
    "source_engineering_allowed_yet": source_engineering_allowed,
    "runtime_canary_allowed_yet": runtime_canary_allowed_yet,
    "focused_function_authorities": {
        "exact_committed_guards": [
            compact_function(r) for r in exact_committed_guard_functions
        ],
        "backup_commit": [
            compact_function(r) for r in backup_commit_functions
        ],
        "native_backup_stats": [
            compact_function(r) for r in native_backup_stats_functions
        ],
        "snapshot": [compact_function(r) for r in snapshot_functions],
        "restore": [compact_function(r) for r in restore_functions],
        "continuation": [compact_function(r) for r in continuation_functions],
        "event_identity": [
            compact_function(r) for r in event_identity_functions
        ],
    },
    "frozen_invariants": {
        "persistent_candidate_ledger_clearing_allowed": False,
        "old_root_reward_transfer_to_fresh_root_allowed": False,
        "terminal_threshold_change_allowed": False,
        "same_checkpoint_within_tree_required": True,
        "exactly_once_terminal_event_required": True,
        "position_in_committed_guard_relaxation_allowed": False,
        "packing_fingerprint_mismatch_gate_relaxation_allowed": False,
        "maximum_branching": 4,
        "maximum_on_demand_proposals": 8,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
        "training_inside_same_tree_allowed": False,
    },
    "next": next_stage,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
}
REPORT.write_text(
    json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

details = [
    f"CLASSIFICATION={classification}",
    f"ARCHITECTURE_CLASSIFICATION={architecture}",
    f"BEHAVIORAL_CLOSURE_AUTHORITY_SHA256={CLOSURE_AUTH_SHA}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    "CANDIDATE_IS_ACTIVE=false",
    "CANDIDATE_IS_PROMOTED=false",
    "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
    f"FUNCTION_INDEX_COUNT={len(function_index)}",
    f"CALL_EDGE_COUNT={len(call_edges)}",
    f"EXACT_POSITION_IN_COMMITTED_GUARD_COUNT={len(exact_committed_guard_functions)}",
    f"BACKUP_COMMIT_FUNCTION_COUNT={len(backup_commit_functions)}",
    f"NATIVE_BACKUP_STATS_FUNCTION_COUNT={len(native_backup_stats_functions)}",
    f"SNAPSHOT_FUNCTION_COUNT={len(snapshot_functions)}",
    f"RESTORE_FUNCTION_COUNT={len(restore_functions)}",
    f"CONTINUATION_FUNCTION_COUNT={len(continuation_functions)}",
    f"EVENT_IDENTITY_FUNCTION_COUNT={len(event_identity_functions)}",
    f"CHECKPOINT_BOUND_FUNCTION_COUNT={len(checkpoint_bound_functions)}",
    f"RUNTIME_ORCHESTRATOR_COUNT={len(runtime_orchestrators)}",
    f"STAGEWISE_CANDIDATE_COUNT={len(stagewise_candidates)}",
    f"POST_BACKUP_TO_CONTINUATION_EVIDENCE_COUNT={len(post_backup_to_continuation_evidence)}",
    f"SNAPSHOT_PRESERVES_QNW={'true' if snapshot_preserves_qnw else 'false'}",
    f"SAME_TREE_STATE_READY={'true' if same_tree_state_ready else 'false'}",
    f"CHECKPOINT_FROZEN_ACROSS_CONTINUATION={'true' if checkpoint_frozen_across_continuation else 'false'}",
    f"SOURCE_HAS_POSITION_IN_COMMITTED={'true' if source_has_position_in_committed else 'false'}",
    f"SOURCE_HAS_EXACTLY_ONCE_BACKUP={'true' if source_has_exactly_once_backup else 'false'}",
    f"SOURCE_HAS_EVENT_IDENTITY={'true' if source_has_event_identity else 'false'}",
    f"PERSISTED_LEDGER_HAS_IDENTITY={'true' if persisted_ledger_has_identity else 'false'}",
    f"EXACTLY_ONCE_RUNTIME_PRIMITIVE_READY={'true' if exactly_once_runtime_primitive_ready else 'false'}",
    f"COMPLETE_RUNTIME_LOOP_PRESENT={'true' if complete_runtime_loop_present else 'false'}",
    f"POST_BACKUP_CONTINUATION_EXPLICIT={'true' if post_backup_continuation_explicit else 'false'}",
    f"SOURCE_ENGINEERING_ALLOWED_YET={'true' if source_engineering_allowed else 'false'}",
    f"RUNTIME_CANARY_ALLOWED_YET={'true' if runtime_canary_allowed_yet else 'false'}",
    "RUNTIME_ORCHESTRATORS="
    + json.dumps(runtime_orchestrators, sort_keys=True, separators=(",", ":"), default=str),
    "POST_BACKUP_CONTINUATION_EVIDENCE="
    + json.dumps(post_backup_to_continuation_evidence, sort_keys=True, separators=(",", ":"), default=str),
    "LEDGER_IDENTITY_KEYS="
    + json.dumps(ledger_identity_keys, separators=(",", ":")),
    f"NEXT={next_stage}",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "CACHE_MODIFIED=false",
    "GPU_USED=false",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C6_R1 PYTHON FAILURE ====="
  tail -120 "$LOG"
  fail "$rc" "C3_R8C6_R1_EXACT_RUNTIME_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ARCHITECTURE_CLASSIFICATION|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|FUNCTION_INDEX_COUNT|CALL_EDGE_COUNT|EXACT_POSITION_IN_COMMITTED_GUARD_COUNT|BACKUP_COMMIT_FUNCTION_COUNT|NATIVE_BACKUP_STATS_FUNCTION_COUNT|SNAPSHOT_FUNCTION_COUNT|RESTORE_FUNCTION_COUNT|CONTINUATION_FUNCTION_COUNT|EVENT_IDENTITY_FUNCTION_COUNT|CHECKPOINT_BOUND_FUNCTION_COUNT|RUNTIME_ORCHESTRATOR_COUNT|STAGEWISE_CANDIDATE_COUNT|POST_BACKUP_TO_CONTINUATION_EVIDENCE_COUNT|SNAPSHOT_PRESERVES_QNW|SAME_TREE_STATE_READY|CHECKPOINT_FROZEN_ACROSS_CONTINUATION|SOURCE_HAS_POSITION_IN_COMMITTED|SOURCE_HAS_EXACTLY_ONCE_BACKUP|SOURCE_HAS_EVENT_IDENTITY|PERSISTED_LEDGER_HAS_IDENTITY|EXACTLY_ONCE_RUNTIME_PRIMITIVE_READY|COMPLETE_RUNTIME_LOOP_PRESENT|POST_BACKUP_CONTINUATION_EXPLICIT|SOURCE_ENGINEERING_ALLOWED_YET|RUNTIME_CANARY_ALLOWED_YET|LEDGER_IDENTITY_KEYS|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
