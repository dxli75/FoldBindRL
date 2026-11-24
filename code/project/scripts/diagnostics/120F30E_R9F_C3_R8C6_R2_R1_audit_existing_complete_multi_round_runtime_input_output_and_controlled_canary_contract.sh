#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C6_R2_R1"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_complete_runtime_io_and_canary_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_complete_runtime_io_and_canary_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_complete_runtime_io_and_canary_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_runtime_contract_excerpts.txt"

R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C6_R1_detected_multi_round_orchestrator_exact_runtime_contract.json"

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
[ -f "$R1_REPORT" ] || fail 120 "R8C6_R1_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R1_REPORT" "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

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
R1_REPORT = Path(sys.argv[2]).resolve()
REPORT = Path(sys.argv[3]).resolve()
DETAILS = Path(sys.argv[4]).resolve()
EXCERPTS = Path(sys.argv[5]).resolve()

TARGET_ID = "pdl1_generic_v1"

# Frozen authorities and current candidate.
CLOSURE_AUTH_SHA = "82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
CLOSURE_AUTH = (
    PROJECT
    / "cache/validated_search_only_behavioral_closure_authorities"
    / f"{CLOSURE_AUTH_SHA}.json"
)
CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
SEARCH_SHA = "b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"
WORKPLAN_SHA = "11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
CANDIDATE_AUTH_SHA = "a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"

CANDIDATE = PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"
SEARCH = PROJECT / "cache/production_mcts_search_runs" / f"{SEARCH_SHA}.json"
WORKPLAN = PROJECT / "cache/search_only_candidate_mcts_workplans" / f"{WORKPLAN_SHA}.json"
CANDIDATE_AUTH = PROJECT / "cache/search_only_candidate_authorities" / f"{CANDIDATE_AUTH_SHA}.json"

# Exact R8C6 source identities.  Do not audit a moving target.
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

def contains_scalar(x: Any, target: Any) -> bool:
    if isinstance(x, dict):
        return any(
            contains_scalar(k, target) or contains_scalar(v, target)
            for k, v in x.items()
        )
    if isinstance(x, list):
        return any(contains_scalar(v, target) for v in x)
    return x == target

def recursive_pairs(x: Any):
    if isinstance(x, dict):
        for k, v in x.items():
            yield str(k), v
            yield from recursive_pairs(v)
    elif isinstance(x, list):
        for v in x:
            yield from recursive_pairs(v)

def callable_name(node: ast.AST) -> str | None:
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
    return None

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        value = ast.get_source_segment(text, node)
    except Exception:
        value = None
    return (value or "").strip()

def compact(x: Any, limit: int = 500) -> str:
    if isinstance(x, (dict, list)):
        text = json.dumps(x, sort_keys=True, separators=(",", ":"), default=str)
    else:
        text = repr(x)
    return text if len(text) <= limit else text[:limit] + "..."

# ---------------------------------------------------------------------------
# 1. Frozen prerequisite state.
# ---------------------------------------------------------------------------
require_file(R1_REPORT, "R8C6_R1_REPORT")
r1 = load_json(R1_REPORT)
if r1.get("status") != "PASS":
    raise BoundaryError("R8C6_R1_REPORT_NOT_PASS")
if r1.get("architecture_classification") != "EXISTING_COMPLETE_RUNTIME_LOOP":
    raise BoundaryError(
        f"R8C6_R1_ARCHITECTURE_DIFFERS:{r1.get('architecture_classification')}"
    )
if r1.get("complete_runtime_loop_present") is not True:
    raise BoundaryError("R8C6_R1_COMPLETE_RUNTIME_LOOP_NOT_PROVEN")
if r1.get("post_backup_continuation_explicit") is not True:
    raise BoundaryError("R8C6_R1_POST_BACKUP_CONTINUATION_NOT_PROVEN")
if r1.get("exactly_once_runtime_primitive_ready") is not True:
    raise BoundaryError("R8C6_R1_EXACTLY_ONCE_PRIMITIVE_NOT_READY")

require_file(CLOSURE_AUTH, "BEHAVIORAL_CLOSURE_AUTHORITY", CLOSURE_AUTH_SHA)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)
require_file(SEARCH, "FRESH8_SEARCH_ARTIFACT", SEARCH_SHA)
require_file(WORKPLAN, "CANDIDATE_WORKPLAN", WORKPLAN_SHA)
require_file(CANDIDATE_AUTH, "CANDIDATE_SEARCH_ONLY_AUTHORITY", CANDIDATE_AUTH_SHA)

closure = load_json(CLOSURE_AUTH)
registry = load_json(REGISTRY)
search_doc = load_json(SEARCH)
workplan_doc = load_json(WORKPLAN)
candidate_auth_doc = load_json(CANDIDATE_AUTH)

if closure.get("eligible_for_multi_round_native_backup_engineering") is not True:
    raise BoundaryError("CLOSURE_AUTHORITY_NOT_ENGINEERING_ELIGIBLE")
if closure.get("multi_round_native_backup_execution_allowed_yet") is not False:
    raise BoundaryError("MULTI_ROUND_EXECUTION_ALREADY_ALLOWED_UNEXPECTEDLY")
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

focused_paths = {}
for rel, expected_sha in FOCUSED_SOURCE_SHA.items():
    focused_paths[rel] = require_file(
        PROJECT / rel, f"FOCUSED_SOURCE:{rel}", expected_sha
    )

# ---------------------------------------------------------------------------
# 2. Resolve the ONE true runtime orchestrator proven by R8C6_R1.
# ---------------------------------------------------------------------------
runtime_orchestrators = r1.get("runtime_orchestrators")
if not isinstance(runtime_orchestrators, list) or len(runtime_orchestrators) != 1:
    raise BoundaryError(
        f"R8C6_R1_RUNTIME_ORCHESTRATOR_COUNT_DIFFERS:{len(runtime_orchestrators) if isinstance(runtime_orchestrators, list) else 'NA'}"
    )

orch_ref = runtime_orchestrators[0]
orch_path_rel = orch_ref.get("path")
orch_symbol = orch_ref.get("symbol")
orch_start_line = orch_ref.get("start_line")
if orch_path_rel not in focused_paths:
    raise BoundaryError(f"ORCHESTRATOR_PATH_NOT_FROZEN:{orch_path_rel}")
if not isinstance(orch_symbol, str) or not orch_symbol:
    raise BoundaryError("ORCHESTRATOR_SYMBOL_MISSING")

orch_path = focused_paths[orch_path_rel]
orch_text = orch_path.read_text(encoding="utf-8")
orch_tree = ast.parse(orch_text)
orch_lines = orch_text.splitlines()

orch_node: ast.FunctionDef | ast.AsyncFunctionDef | None = None
for node in ast.walk(orch_tree):
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        if node.name == orch_symbol and int(node.lineno) == int(orch_start_line):
            orch_node = node
            break
if orch_node is None:
    raise BoundaryError(
        f"EXACT_ORCHESTRATOR_SYMBOL_NOT_FOUND:{orch_path_rel}:{orch_symbol}:{orch_start_line}"
    )

orch_end_line = int(getattr(orch_node, "end_lineno", orch_node.lineno))
orch_body = "\n".join(orch_lines[orch_node.lineno - 1:orch_end_line])
orch_body_low = orch_body.lower()

orch_args = [a.arg for a in orch_node.args.args]
orch_kwonly_args = [a.arg for a in orch_node.args.kwonlyargs]

# Defaults.
defaults_map: dict[str, str] = {}
pos_args = orch_node.args.args
pos_defaults = orch_node.args.defaults
if pos_defaults:
    start = len(pos_args) - len(pos_defaults)
    for arg, default in zip(pos_args[start:], pos_defaults):
        defaults_map[arg.arg] = source_segment(orch_text, default)
for arg, default in zip(orch_node.args.kwonlyargs, orch_node.args.kw_defaults):
    if default is not None:
        defaults_map[arg.arg] = source_segment(orch_text, default)

orch_calls: list[dict[str, Any]] = []
orch_guards: list[dict[str, Any]] = []
orch_loops: list[dict[str, Any]] = []
orch_assignments: list[dict[str, Any]] = []
orch_returns: list[str] = []

for inner in ast.walk(orch_node):
    if isinstance(inner, ast.Call):
        orch_calls.append({
            "line": int(inner.lineno),
            "name": callable_name(inner.func),
            "text": source_segment(orch_text, inner)[:1500],
        })
    elif isinstance(inner, ast.If):
        orch_guards.append({
            "line": int(inner.lineno),
            "test": source_segment(orch_text, inner.test)[:1500],
        })
    elif isinstance(inner, ast.While):
        orch_loops.append({
            "line": int(inner.lineno),
            "kind": "while",
            "condition": source_segment(orch_text, inner.test)[:1500],
        })
    elif isinstance(inner, (ast.For, ast.AsyncFor)):
        orch_loops.append({
            "line": int(inner.lineno),
            "kind": "for",
            "condition": source_segment(orch_text, inner)[:1500],
        })
    elif isinstance(inner, ast.Assign):
        names = []
        for target in inner.targets:
            if isinstance(target, ast.Name):
                names.append(target.id)
            elif isinstance(target, (ast.Tuple, ast.List)):
                names.extend(
                    elt.id for elt in target.elts if isinstance(elt, ast.Name)
                )
        orch_assignments.append({
            "line": int(inner.lineno),
            "targets": names,
            "value": source_segment(orch_text, inner.value)[:1500],
        })
    elif isinstance(inner, ast.Return):
        orch_returns.append(source_segment(orch_text, inner.value)[:1500])

# ---------------------------------------------------------------------------
# 3. CLI / entrypoint inventory around the exact orchestrator.
# ---------------------------------------------------------------------------
# Find callsites of the exact symbol across frozen sources.
callsites = []
argparse_options = []
entrypoint_records = []

for rel, path in focused_paths.items():
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    lines = text.splitlines()

    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            name = callable_name(node.func)
            if name and name.split(".")[-1] == orch_symbol:
                callsites.append({
                    "path": rel,
                    "sha256": FOCUSED_SOURCE_SHA[rel],
                    "line": int(node.lineno),
                    "call_name": name,
                    "text": source_segment(text, node)[:2500],
                })

            # argparse option extraction.
            if name and name.endswith("add_argument"):
                option_strings = []
                for arg in node.args:
                    if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                        option_strings.append(arg.value)
                if option_strings:
                    kwargs = {}
                    for kw in node.keywords:
                        if kw.arg:
                            kwargs[kw.arg] = source_segment(text, kw.value)[:500]
                    argparse_options.append({
                        "path": rel,
                        "line": int(node.lineno),
                        "options": option_strings,
                        "kwargs": kwargs,
                    })

    # Exact __main__ entrypoint functions.
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name in (
            "main", "run", "cli"
        ):
            body = "\n".join(lines[node.lineno - 1:int(getattr(node, "end_lineno", node.lineno))])
            if orch_symbol in body or any(
                token in body.lower()
                for token in ("continuation", "interleaved", "native_terminal_backup")
            ):
                entrypoint_records.append({
                    "path": rel,
                    "sha256": FOCUSED_SOURCE_SHA[rel],
                    "symbol": node.name,
                    "start_line": int(node.lineno),
                    "end_line": int(getattr(node, "end_lineno", node.lineno)),
                    "contains_orchestrator_symbol": orch_symbol in body,
                })

# ---------------------------------------------------------------------------
# 4. Classify exact input/output contract.
# ---------------------------------------------------------------------------
INPUT_TERMS = {
    "checkpoint": ("checkpoint", "checkpoint_sha256", "model_state_fingerprint"),
    "workplan": ("workplan",),
    "search_artifact": ("search_run", "search_artifact", "source_search"),
    "snapshot": ("snapshot", "tree_snapshot"),
    "ledger": ("ledger", "candidate_ledger", "committed"),
    "terminal_evaluation": (
        "terminal_evaluation", "terminal_result", "reward_ready",
        "evaluation_artifact",
    ),
    "closure_authority": ("closure_authority", "behavioral_closure"),
    "candidate_authority": ("candidate_authority", "search_only_candidate"),
    "round_budget": ("round", "wave", "iteration", "max_round", "round_limit"),
    "simulation_budget": ("simulation", "simulations_per_root"),
    "terminal_budget": ("terminal_budget", "candidate_budget", "max_terminal"),
    "root_scope": ("root_ids", "roots", "root_id"),
}
OUTPUT_TERMS = {
    "updated_snapshot": ("snapshot", "tree_snapshot"),
    "continuation_wave": ("continuation", "wave"),
    "backup_artifact": ("backup", "native_terminal"),
    "ledger": ("ledger", "committed"),
    "terminal_requests": ("terminal_request", "pending_terminal"),
    "search_artifact": ("search_run", "search_artifact"),
    "tree_stats": ("visit", "value_sum", "mean_value"),
}

arg_names_lower = [a.lower() for a in orch_args + orch_kwonly_args]
input_presence = {}
for key, terms in INPUT_TERMS.items():
    matched_args = [
        a for a in orch_args + orch_kwonly_args
        if any(term in a.lower() for term in terms)
    ]
    body_match = any(term in orch_body_low for term in terms)
    input_presence[key] = {
        "argument_matches": matched_args,
        "body_match": body_match,
        "present": bool(matched_args or body_match),
    }

return_text = " ".join(orch_returns).lower()
output_presence = {}
for key, terms in OUTPUT_TERMS.items():
    body_match = any(term in orch_body_low for term in terms)
    return_match = any(term in return_text for term in terms)
    output_presence[key] = {
        "body_match": body_match,
        "return_match": return_match,
        "present": body_match or return_match,
    }

# ---------------------------------------------------------------------------
# 5. Candidate-checkpoint / authority compatibility.
# ---------------------------------------------------------------------------
def option_group_contains(record: dict[str, Any], *tokens: str) -> bool:
    options = record.get("options", [])
    if not isinstance(options, list):
        return False
    normalized = " ".join(
        str(option).lower()
        for option in options
    )
    return any(token.lower() in normalized for token in tokens)

checkpoint_cli_options = [
    x for x in argparse_options
    if option_group_contains(x, "checkpoint")
]
authority_cli_options = [
    x for x in argparse_options
    if option_group_contains(x, "authorit")
]
workplan_cli_options = [
    x for x in argparse_options
    if option_group_contains(x, "workplan")
]
round_cli_options = [
    x for x in argparse_options
    if option_group_contains(x, "round", "wave", "iteration")
]
terminal_budget_cli_options = [
    x for x in argparse_options
    if option_group_contains(
        x,
        "terminal",
        "candidate-budget",
        "candidate_budget",
    )
]

# Any hard active-registry / production-only dependency in orchestrator/callsites.
candidate_sha_literal_present = CANDIDATE_SHA in orch_body
active_sha_literal_present = ACTIVE_SHA in orch_body
registry_semantics_present = any(
    token in orch_body_low for token in ("current.json", "model_registry", "registry")
)
production_eligibility_guard_present = any(
    token in orch_body_low
    for token in (
        "production_mcts_eligible",
        "production_rl_training_eligible",
        "promotion_eligible",
    )
)
search_only_candidate_semantics_present = any(
    token in orch_body_low
    for token in (
        "search_only_candidate",
        "search-only-candidate",
        "behavioral_closure",
    )
)

explicit_checkpoint_input = bool(
    input_presence["checkpoint"]["argument_matches"] or checkpoint_cli_options
)
explicit_authority_input = bool(
    input_presence["closure_authority"]["argument_matches"]
    or input_presence["candidate_authority"]["argument_matches"]
    or authority_cli_options
)

# ---------------------------------------------------------------------------
# 6. Terminal evaluation lifecycle / executable boundaries.
# ---------------------------------------------------------------------------
EVALUATOR_TOKENS = {
    "esmfold": ("esmfold", "esm-fold"),
    "dssp": ("dssp", "mkdssp"),
    "boltz": ("boltz", "boltz2"),
    "pyrosetta": ("pyrosetta",),
}
evaluator_presence = {}
for key, terms in EVALUATOR_TOKENS.items():
    matches = []
    for rel, path in focused_paths.items():
        text = path.read_text(encoding="utf-8").lower()
        if any(term in text for term in terms):
            matches.append(rel)
    evaluator_presence[key] = matches

# Detect lifecycle semantics (resident/start/stop/cleanup) in focused paths.
lifecycle_tokens = (
    "resident", "worker", "start", "stop", "shutdown", "cleanup",
    "terminate", "close", "port",
)
runtime_lifecycle_records = []
for rel, path in focused_paths.items():
    text = path.read_text(encoding="utf-8")
    low = text.lower()
    if any(k in low for k in ("esmfold", "boltz", "pyrosetta")):
        present = [tok for tok in lifecycle_tokens if tok in low]
        runtime_lifecycle_records.append({
            "path": rel,
            "sha256": FOCUSED_SOURCE_SHA[rel],
            "lifecycle_tokens": present,
        })

# ---------------------------------------------------------------------------
# 7. Can the already-completed R8C5 fresh search be resumed as SAME tree?
# ---------------------------------------------------------------------------
search_pairs = list(recursive_pairs(search_doc))
search_keys = sorted(set(k for k, _ in search_pairs))

SEARCH_TREE_TERMS = (
    "snapshot", "tree_snapshot", "node_table", "children", "value_sum",
    "visit_count", "tree_state", "continuation",
)
search_tree_semantic_keys = [
    k for k in search_keys
    if any(term in k.lower() for term in SEARCH_TREE_TERMS)
]

# Strong compatibility proof needs a persisted tree/snapshot identity plus the
# exact candidate checkpoint/workplan provenance.
search_has_snapshot_semantics = any(
    any(term in k.lower() for term in ("snapshot", "tree_state", "tree_snapshot"))
    for k in search_keys
)
search_has_visit_semantics = any("visit" in k.lower() for k in search_keys)
search_has_value_sum_semantics = any("value_sum" in k.lower() for k in search_keys)
search_has_checkpoint_semantics = contains_scalar(search_doc, CANDIDATE_SHA)
search_has_workplan_semantics = contains_scalar(search_doc, WORKPLAN_SHA)

r8c5_artifact_same_tree_resume_ready = bool(
    search_has_snapshot_semantics
    and search_has_visit_semantics
    and search_has_value_sum_semantics
    and search_has_checkpoint_semantics
)

# If no complete tree snapshot is present, the 12 pending terminal requests
# cannot be assumed to be safely backed up into a reconstructable same tree.
pending_terminal_count = int(search_doc.get("novel_terminal_request_count", -1))
pending_terminal_status = search_doc.get("terminal_structure_evaluation_status")

# ---------------------------------------------------------------------------
# 8. Bounded controlled-canary knobs.
# ---------------------------------------------------------------------------
# We audit presence only; we do not invent or execute a new budget.
canary_knobs = {
    "explicit_checkpoint": explicit_checkpoint_input,
    "explicit_authority": explicit_authority_input,
    "explicit_workplan": bool(
        input_presence["workplan"]["argument_matches"] or workplan_cli_options
    ),
    "round_or_wave_limit": bool(
        input_presence["round_budget"]["argument_matches"] or round_cli_options
    ),
    "simulation_budget": input_presence["simulation_budget"]["present"],
    "terminal_budget": bool(
        input_presence["terminal_budget"]["argument_matches"]
        or terminal_budget_cli_options
    ),
    "root_scope": input_presence["root_scope"]["present"],
    "snapshot_input": input_presence["snapshot"]["present"],
    "ledger_input": input_presence["ledger"]["present"],
    "terminal_evaluation_input": input_presence["terminal_evaluation"]["present"],
}

bounded_canary_control_surface_ready = all(
    canary_knobs[k]
    for k in (
        "explicit_checkpoint",
        "round_or_wave_limit",
        "simulation_budget",
        "terminal_budget",
        "root_scope",
    )
)

# Candidate compatibility:
# - explicit checkpoint is required;
# - active-registry hard binding or production-only guard blocks current
#   nonpromoted candidate unless an existing opt-in authority path is present.
candidate_checkpoint_runtime_compatible = bool(
    explicit_checkpoint_input
    and not active_sha_literal_present
)
candidate_authority_runtime_compatible = bool(
    explicit_authority_input or search_only_candidate_semantics_present
)
candidate_nonpromoted_gate_conflict = bool(
    production_eligibility_guard_present
    and not candidate_authority_runtime_compatible
)

# ---------------------------------------------------------------------------
# 9. Exactly-once / state-lineage canary assertions available in current code.
# ---------------------------------------------------------------------------
ASSERTION_TERMS = {
    "checkpoint_unchanged": (
        "checkpoint_sha256", "checkpoint", "differs", "mismatch",
    ),
    "event_identity": (
        "event_id", "identity", "fingerprint",
    ),
    "duplicate_guard": (
        "position in committed", "duplicate", "committed",
    ),
    "visit_delta": (
        "visit_count", "root_visit", "visit_delta",
    ),
    "value_sum_delta": (
        "value_sum", "mean_value",
    ),
    "snapshot_roundtrip": (
        "roundtrip", "snapshot", "restore",
    ),
}
combined_focused_text = "\n".join(
    p.read_text(encoding="utf-8")
    for p in focused_paths.values()
).lower()
assertion_surface = {
    key: all(term in combined_focused_text for term in terms[:1])
    or any(term in combined_focused_text for term in terms)
    for key, terms in ASSERTION_TERMS.items()
}

# ---------------------------------------------------------------------------
# 10. Decision.
# ---------------------------------------------------------------------------
# We need to know whether existing complete runtime can be used AS-IS with the
# validated nonpromoted candidate, and whether the controlled canary can bind a
# bounded scope.  This audit does not execute it.
if (
    candidate_checkpoint_runtime_compatible
    and candidate_authority_runtime_compatible
    and bounded_canary_control_surface_ready
    and not candidate_nonpromoted_gate_conflict
):
    if r8c5_artifact_same_tree_resume_ready:
        classification = (
            "EXISTING_COMPLETE_MULTI_ROUND_RUNTIME_INPUT_OUTPUT_CONTRACT_"
            "SUPPORTS_VALIDATED_NONPROMOTED_CANDIDATE_AND_BOUNDED_CONTROLLED_"
            "CANARY_R8C5_TREE_ARTIFACT_IS_SAME_TREE_RESUME_COMPATIBLE"
        )
        canary_start_mode = "RESUME_R8C5_EXISTING_TREE"
    else:
        classification = (
            "EXISTING_COMPLETE_MULTI_ROUND_RUNTIME_INPUT_OUTPUT_CONTRACT_"
            "SUPPORTS_VALIDATED_NONPROMOTED_CANDIDATE_AND_BOUNDED_CONTROLLED_"
            "CANARY_BUT_R8C5_SEARCH_ARTIFACT_IS_NOT_PROVEN_AS_RESUMABLE_TREE_"
            "CANARY_MUST_START_FRESH_UNDER_COMPLETE_RUNTIME"
        )
        canary_start_mode = "FRESH_TREE_UNDER_COMPLETE_RUNTIME"
    source_change_required = False
    controlled_canary_contract_ready = True
    next_stage = (
        "120F30E_R9F_C3_R8C6_R3_BUILD_READ_ONLY_CONTROLLED_MULTI_ROUND_"
        "CANARY_AUTHORITY_AND_EXACT_EXECUTION_PLAN"
    )
elif candidate_checkpoint_runtime_compatible and bounded_canary_control_surface_ready:
    classification = (
        "COMPLETE_MULTI_ROUND_RUNTIME_EXISTS_AND_IS_BOUNDED_BUT_CURRENT_"
        "NONPROMOTED_CANDIDATE_AUTHORITY_IS_NOT_EXPLICITLY_ACCEPTED_"
        "REQUIRES_MINIMAL_SEARCH_ONLY_AUTHORITY_ADAPTER_AUDIT"
    )
    canary_start_mode = "BLOCKED_BY_CANDIDATE_AUTHORITY_GATE"
    source_change_required = False
    controlled_canary_contract_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R3_AUDIT_MINIMAL_NONPROMOTED_CANDIDATE_"
        "AUTHORITY_ADAPTER_BOUNDARY_FOR_EXISTING_MULTI_ROUND_RUNTIME"
    )
elif not bounded_canary_control_surface_ready:
    classification = (
        "COMPLETE_MULTI_ROUND_RUNTIME_EXISTS_BUT_CONTROLLED_CANARY_SCOPE_"
        "CANNOT_YET_BE_BOUNDED_FROM_EXISTING_INPUT_SURFACE_REQUIRES_EXACT_"
        "WRAPPER_CONTRACT_AUDIT"
    )
    canary_start_mode = "BLOCKED_BY_CANARY_CONTROL_SURFACE"
    source_change_required = False
    controlled_canary_contract_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R3_AUDIT_EXISTING_WRAPPER_CONTROL_SURFACE_"
        "FOR_SAFE_BOUNDED_MULTI_ROUND_CANARY"
    )
else:
    classification = (
        "EXISTING_COMPLETE_MULTI_ROUND_RUNTIME_CANNOT_YET_ACCEPT_VALIDATED_"
        "NONPROMOTED_CANDIDATE_WITHOUT_ADDITIONAL_BOUNDARY_WORK"
    )
    canary_start_mode = "BLOCKED"
    source_change_required = False
    controlled_canary_contract_ready = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R3_AUDIT_CANDIDATE_CHECKPOINT_AND_"
        "AUTHORITY_BINDING_GAP"
    )

# ---------------------------------------------------------------------------
# 11. Focused excerpts: exact orchestrator, callsites, CLI definitions.
# ---------------------------------------------------------------------------
excerpt_parts = []

def line_excerpt(path: Path, start: int, end: int, pad: int = 6) -> str:
    lines = path.read_text(encoding="utf-8").splitlines()
    lo = max(1, start - pad)
    hi = min(len(lines), end + pad)
    return "\n".join(
        f"{i:05d}: {lines[i-1]}" for i in range(lo, hi + 1)
    )

excerpt_parts.append(
    f"===== EXACT RUNTIME ORCHESTRATOR =====\n"
    f"path={orch_path_rel}\n"
    f"sha256={FOCUSED_SOURCE_SHA[orch_path_rel]}\n"
    f"symbol={orch_symbol}\n"
    f"lines={orch_node.lineno}-{orch_end_line}\n\n"
    + line_excerpt(orch_path, int(orch_node.lineno), orch_end_line, 5)
    + "\n\n"
)

for callsite in callsites:
    path = focused_paths[callsite["path"]]
    excerpt_parts.append(
        "===== ORCHESTRATOR CALLSITE =====\n"
        f"path={callsite['path']}\n"
        f"sha256={callsite['sha256']}\n"
        f"line={callsite['line']}\n"
        f"call={callsite['text']}\n\n"
        + line_excerpt(path, callsite["line"], callsite["line"], 12)
        + "\n\n"
    )

# CLI option excerpts only for files that contain relevant checkpoint/round/
# terminal/workplan/authority controls.
relevant_cli_paths = sorted(set(
    x["path"]
    for x in (
        checkpoint_cli_options
        + authority_cli_options
        + workplan_cli_options
        + round_cli_options
        + terminal_budget_cli_options
    )
))
for rel in relevant_cli_paths:
    hits = [
        x for x in argparse_options
        if x["path"] == rel
        and any(
            token in " ".join(x["options"]).lower()
            for token in (
                "checkpoint", "authorit", "workplan", "round",
                "wave", "terminal", "candidate"
            )
        )
    ]
    excerpt_parts.append(
        f"===== CLI CONTROL SURFACE: {rel} =====\n"
        f"sha256={FOCUSED_SOURCE_SHA[rel]}\n"
        + json.dumps(hits, indent=2, sort_keys=True)
        + "\n\n"
    )

EXCERPTS.write_text("".join(excerpt_parts), encoding="utf-8")

# ---------------------------------------------------------------------------
# 12. Report.
# ---------------------------------------------------------------------------
report = {
    "stage": "120F30E_R9F_C3_R8C6_R2_R1",
    "status": "PASS",
    "classification": classification,
    "architecture_classification": "EXISTING_COMPLETE_RUNTIME_LOOP",
    "behavioral_closure_authority_sha256": CLOSURE_AUTH_SHA,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "multi_round_native_backup_execution_allowed_yet": False,
    "exact_runtime_orchestrator": {
        "path": orch_path_rel,
        "sha256": FOCUSED_SOURCE_SHA[orch_path_rel],
        "symbol": orch_symbol,
        "start_line": int(orch_node.lineno),
        "end_line": orch_end_line,
        "args": orch_args,
        "kwonly_args": orch_kwonly_args,
        "defaults": defaults_map,
        "loops": orch_loops,
        "calls": orch_calls,
        "guards": orch_guards,
        "assignments": orch_assignments,
        "returns": orch_returns,
    },
    "orchestrator_callsites": callsites,
    "entrypoint_records": entrypoint_records,
    "argparse_options": argparse_options,
    "input_contract": input_presence,
    "output_contract": output_presence,
    "checkpoint_cli_options": checkpoint_cli_options,
    "authority_cli_options": authority_cli_options,
    "workplan_cli_options": workplan_cli_options,
    "round_cli_options": round_cli_options,
    "terminal_budget_cli_options": terminal_budget_cli_options,
    "candidate_runtime_binding": {
        "explicit_checkpoint_input": explicit_checkpoint_input,
        "explicit_authority_input": explicit_authority_input,
        "active_sha_literal_present": active_sha_literal_present,
        "registry_semantics_present": registry_semantics_present,
        "production_eligibility_guard_present": production_eligibility_guard_present,
        "search_only_candidate_semantics_present": search_only_candidate_semantics_present,
        "candidate_checkpoint_runtime_compatible": candidate_checkpoint_runtime_compatible,
        "candidate_authority_runtime_compatible": candidate_authority_runtime_compatible,
        "candidate_nonpromoted_gate_conflict": candidate_nonpromoted_gate_conflict,
    },
    "terminal_evaluator_presence": evaluator_presence,
    "runtime_lifecycle_records": runtime_lifecycle_records,
    "r8c5_search_resume_compatibility": {
        "search_artifact_sha256": SEARCH_SHA,
        "pending_terminal_request_count": pending_terminal_count,
        "pending_terminal_structure_status": pending_terminal_status,
        "search_tree_semantic_keys": search_tree_semantic_keys,
        "has_snapshot_semantics": search_has_snapshot_semantics,
        "has_visit_semantics": search_has_visit_semantics,
        "has_value_sum_semantics": search_has_value_sum_semantics,
        "has_candidate_checkpoint_semantics": search_has_checkpoint_semantics,
        "has_workplan_semantics": search_has_workplan_semantics,
        "same_tree_resume_ready": r8c5_artifact_same_tree_resume_ready,
    },
    "canary_knobs": canary_knobs,
    "bounded_canary_control_surface_ready": bounded_canary_control_surface_ready,
    "assertion_surface": assertion_surface,
    "controlled_canary_contract_ready": controlled_canary_contract_ready,
    "canary_start_mode": canary_start_mode,
    "source_change_required": source_change_required,
    "controlled_canary_execution_allowed_yet": False,
    "frozen_canary_invariants": {
        "checkpoint_must_equal_candidate_sha": CANDIDATE_SHA,
        "checkpoint_change_within_tree_allowed": False,
        "maximum_branching": 4,
        "maximum_on_demand_proposals": 8,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
        "terminal_threshold_change_allowed": False,
        "persistent_candidate_ledger_clear_allowed": False,
        "old_root_reward_transfer_allowed": False,
        "duplicate_terminal_event_backup_allowed": False,
        "position_in_committed_guard_relaxation_allowed": False,
        "training_inside_same_tree_allowed": False,
        "promotion_inside_canary_allowed": False,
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
    "ARCHITECTURE_CLASSIFICATION=EXISTING_COMPLETE_RUNTIME_LOOP",
    f"BEHAVIORAL_CLOSURE_AUTHORITY_SHA256={CLOSURE_AUTH_SHA}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    "CANDIDATE_IS_ACTIVE=false",
    "CANDIDATE_IS_PROMOTED=false",
    "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
    f"RUNTIME_ORCHESTRATOR_PATH={orch_path_rel}",
    f"RUNTIME_ORCHESTRATOR_SHA256={FOCUSED_SOURCE_SHA[orch_path_rel]}",
    f"RUNTIME_ORCHESTRATOR_SYMBOL={orch_symbol}",
    f"RUNTIME_ORCHESTRATOR_LINES={orch_node.lineno}-{orch_end_line}",
    "RUNTIME_ORCHESTRATOR_ARGS="
    + json.dumps(orch_args + orch_kwonly_args, separators=(",", ":")),
    f"RUNTIME_ORCHESTRATOR_LOOP_COUNT={len(orch_loops)}",
    f"RUNTIME_ORCHESTRATOR_CALLSITE_COUNT={len(callsites)}",
    f"EXPLICIT_CHECKPOINT_INPUT={'true' if explicit_checkpoint_input else 'false'}",
    f"EXPLICIT_AUTHORITY_INPUT={'true' if explicit_authority_input else 'false'}",
    f"REGISTRY_SEMANTICS_PRESENT={'true' if registry_semantics_present else 'false'}",
    f"PRODUCTION_ELIGIBILITY_GUARD_PRESENT={'true' if production_eligibility_guard_present else 'false'}",
    f"SEARCH_ONLY_CANDIDATE_SEMANTICS_PRESENT={'true' if search_only_candidate_semantics_present else 'false'}",
    f"CANDIDATE_CHECKPOINT_RUNTIME_COMPATIBLE={'true' if candidate_checkpoint_runtime_compatible else 'false'}",
    f"CANDIDATE_AUTHORITY_RUNTIME_COMPATIBLE={'true' if candidate_authority_runtime_compatible else 'false'}",
    f"CANDIDATE_NONPROMOTED_GATE_CONFLICT={'true' if candidate_nonpromoted_gate_conflict else 'false'}",
    f"R8C5_PENDING_TERMINAL_REQUEST_COUNT={pending_terminal_count}",
    f"R8C5_SEARCH_HAS_SNAPSHOT_SEMANTICS={'true' if search_has_snapshot_semantics else 'false'}",
    f"R8C5_SEARCH_HAS_VISIT_SEMANTICS={'true' if search_has_visit_semantics else 'false'}",
    f"R8C5_SEARCH_HAS_VALUE_SUM_SEMANTICS={'true' if search_has_value_sum_semantics else 'false'}",
    f"R8C5_SEARCH_HAS_CANDIDATE_CHECKPOINT_SEMANTICS={'true' if search_has_checkpoint_semantics else 'false'}",
    f"R8C5_SEARCH_SAME_TREE_RESUME_READY={'true' if r8c5_artifact_same_tree_resume_ready else 'false'}",
    "CANARY_KNOBS=" + json.dumps(canary_knobs, sort_keys=True, separators=(",", ":")),
    f"BOUNDED_CANARY_CONTROL_SURFACE_READY={'true' if bounded_canary_control_surface_ready else 'false'}",
    f"CONTROLLED_CANARY_CONTRACT_READY={'true' if controlled_canary_contract_ready else 'false'}",
    f"CANARY_START_MODE={canary_start_mode}",
    f"SOURCE_CHANGE_REQUIRED={'true' if source_change_required else 'false'}",
    "CONTROLLED_CANARY_EXECUTION_ALLOWED_YET=false",
    "EVALUATOR_PRESENCE=" + json.dumps(
        evaluator_presence, sort_keys=True, separators=(",", ":")
    ),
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
  echo "===== R8C6_R2 PYTHON FAILURE ====="
  tail -140 "$LOG"
  fail "$rc" "C3_R8C6_R2_COMPLETE_RUNTIME_IO_CANARY_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ARCHITECTURE_CLASSIFICATION|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|RUNTIME_ORCHESTRATOR_PATH|RUNTIME_ORCHESTRATOR_SHA256|RUNTIME_ORCHESTRATOR_SYMBOL|RUNTIME_ORCHESTRATOR_LINES|RUNTIME_ORCHESTRATOR_ARGS|RUNTIME_ORCHESTRATOR_LOOP_COUNT|RUNTIME_ORCHESTRATOR_CALLSITE_COUNT|EXPLICIT_CHECKPOINT_INPUT|EXPLICIT_AUTHORITY_INPUT|REGISTRY_SEMANTICS_PRESENT|PRODUCTION_ELIGIBILITY_GUARD_PRESENT|SEARCH_ONLY_CANDIDATE_SEMANTICS_PRESENT|CANDIDATE_CHECKPOINT_RUNTIME_COMPATIBLE|CANDIDATE_AUTHORITY_RUNTIME_COMPATIBLE|CANDIDATE_NONPROMOTED_GATE_CONFLICT|R8C5_PENDING_TERMINAL_REQUEST_COUNT|R8C5_SEARCH_HAS_SNAPSHOT_SEMANTICS|R8C5_SEARCH_HAS_VISIT_SEMANTICS|R8C5_SEARCH_HAS_VALUE_SUM_SEMANTICS|R8C5_SEARCH_HAS_CANDIDATE_CHECKPOINT_SEMANTICS|R8C5_SEARCH_SAME_TREE_RESUME_READY|CANARY_KNOBS|BOUNDED_CANARY_CONTROL_SURFACE_READY|CONTROLLED_CANARY_CONTRACT_READY|CANARY_START_MODE|SOURCE_CHANGE_REQUIRED|CONTROLLED_CANARY_EXECUTION_ALLOWED_YET|EVALUATOR_PRESENCE|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
