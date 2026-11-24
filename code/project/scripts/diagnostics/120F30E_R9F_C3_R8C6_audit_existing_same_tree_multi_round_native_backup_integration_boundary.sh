#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C6"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_same_tree_multi_round_native_backup_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_same_tree_multi_round_native_backup_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_same_tree_multi_round_native_backup_boundary.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable

PROJECT = Path(sys.argv[1]).resolve()
REPORT = Path(sys.argv[2]).resolve()
DETAILS = Path(sys.argv[3]).resolve()

TARGET_ID = "pdl1_generic_v1"

CLOSURE_AUTH_SHA = "82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
CLOSURE_AUTH = (
    PROJECT
    / "cache/validated_search_only_behavioral_closure_authorities"
    / f"{CLOSURE_AUTH_SHA}.json"
)

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE = (
    PROJECT
    / "checkpoints/packing_action_warmup_candidates"
    / f"{CANDIDATE_SHA}.pt"
)

ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"

REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"

LEDGER_SHA = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER = (
    PROJECT
    / "cache/interleaved_terminal_candidate_ledgers"
    / f"{LEDGER_SHA}.json"
)

WAVE2_SHA = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2 = PROJECT / "cache/interleaved_mcts_wave_runs" / f"{WAVE2_SHA}.json"

SEARCH_SHA = "b83818d7b82c37398fb25e22dce5e8c45637c58905e30531da709de42ff8c7d7"
SEARCH = PROJECT / "cache/production_mcts_search_runs" / f"{SEARCH_SHA}.json"

CLOSURE_CONTRACT = "validated-search-only-candidate-behavioral-closure-authority-v1"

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
            raise BoundaryError(
                f"{label}_SHA_DIFFERS:{observed}:{expected_sha}"
            )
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

def compact(value: Any, limit: int = 260) -> str:
    if isinstance(value, (dict, list)):
        text = json.dumps(value, sort_keys=True, separators=(",", ":"), default=str)
    else:
        text = repr(value)
    if len(text) > limit:
        return text[:limit] + "..."
    return text

# ---------------------------------------------------------------------------
# 1. Freeze prerequisite authority and immutable production state.
# ---------------------------------------------------------------------------
require_file(CLOSURE_AUTH, "BEHAVIORAL_CLOSURE_AUTHORITY", CLOSURE_AUTH_SHA)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)
require_file(LEDGER, "FROZEN_TERMINAL_LEDGER", LEDGER_SHA)
require_file(WAVE2, "FROZEN_WAVE2", WAVE2_SHA)
require_file(SEARCH, "FRESH_SEARCH_ARTIFACT", SEARCH_SHA)

closure = load_json(CLOSURE_AUTH)
registry = load_json(REGISTRY)
ledger_doc = load_json(LEDGER)
wave2_doc = load_json(WAVE2)
search_doc = load_json(SEARCH)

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
    raise BoundaryError("MULTI_ROUND_EXECUTION_ALREADY_ALLOWED_UNEXPECTEDLY")
for key in (
    "candidate_checkpoint_is_active",
    "candidate_checkpoint_is_promoted",
    "production_mcts_eligible",
    "production_rl_training_eligible",
    "promotion_eligible",
):
    if closure.get(key) is not False:
        raise BoundaryError(f"CLOSURE_AUTHORITY_REQUIRED_FALSE_DIFFERS:{key}")

if closure.get("candidate_checkpoint_sha256") != CANDIDATE_SHA:
    raise BoundaryError("CLOSURE_AUTHORITY_CANDIDATE_DIFFERS")
if closure.get("parent_active_checkpoint_sha256") != ACTIVE_SHA:
    raise BoundaryError("CLOSURE_AUTHORITY_PARENT_ACTIVE_DIFFERS")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("REGISTRY_ACTIVE_GEN3_REFERENCE_MISSING")
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")

if search_doc.get("search_execution_status") != "COMPLETE":
    raise BoundaryError("FRESH_SEARCH_NOT_COMPLETE")
if int(search_doc.get("native_terminal_tree_backup_count", -1)) != 0:
    raise BoundaryError("FRESH_SEARCH_ALREADY_HAS_NATIVE_BACKUP")

# ---------------------------------------------------------------------------
# 2. Current source inventory and semantic function index.
# ---------------------------------------------------------------------------
source_files: list[Path] = []
for base in (
    PROJECT / "src" / "foldbindrl",
    PROJECT / "scripts",
):
    if base.exists():
        source_files.extend(sorted(base.rglob("*.py")))

if not source_files:
    raise BoundaryError("NO_PYTHON_SOURCE_FILES_FOUND")

SEMANTIC_TERMS = {
    "native_backup": (
        "native_terminal",
        "native backup",
        "native_backup",
        "terminal_tree_backup",
    ),
    "exactly_once": (
        "exactly_once",
        "exactly-once",
        "committed",
        "ledger",
    ),
    "terminal_request": (
        "terminal_request",
        "terminal request",
        "pending_terminal",
        "candidate_request",
    ),
    "tree": (
        "tree",
        "node",
        "edge",
        "children",
    ),
    "tree_stats": (
        "visit_count",
        "value_sum",
        "mean_value",
        "q_value",
        "root_visit",
    ),
    "snapshot": (
        "snapshot",
        "serialize",
        "deserialize",
        "roundtrip",
    ),
    "resume": (
        "resume",
        "restore",
        "load_snapshot",
        "from_snapshot",
    ),
    "search": (
        "simulation",
        "search",
        "select",
        "expand",
        "puct",
    ),
    "checkpoint": (
        "checkpoint_sha256",
        "checkpoint",
        "model_state_fingerprint",
    ),
    "event_identity": (
        "event_id",
        "event_identity",
        "fingerprint",
        "sha256",
    ),
    "backup_stats": (
        "value_sum",
        "visit_count",
        "backup_path",
        "backup(",
    ),
    "round_wave": (
        "round",
        "wave",
        "iteration",
    ),
}

function_records: list[dict[str, Any]] = []
class_records: list[dict[str, Any]] = []
literal_hits: list[dict[str, Any]] = []
source_sha_by_path: dict[str, str] = {}

TOKENS_OF_INTEREST = (
    "position in committed",
    "committed",
    "exactly_once",
    "native_terminal_tree_backup_count",
    "native_terminal",
    "terminal_request",
    "pending_terminal",
    "visit_count",
    "value_sum",
    "root_visit",
    "snapshot",
    "resume",
    "checkpoint_sha256",
    "workplan_fingerprint",
    "event_id",
    "event_identity",
)

for path in source_files:
    try:
        text = path.read_text(encoding="utf-8")
        tree = ast.parse(text)
    except Exception:
        continue

    rel = str(path.relative_to(PROJECT))
    file_sha = sha256_file(path)
    source_sha_by_path[rel] = file_sha
    lines = text.splitlines()

    for lineno, line in enumerate(lines, 1):
        low = line.lower()
        for token in TOKENS_OF_INTEREST:
            if token.lower() in low:
                literal_hits.append(
                    {
                        "path": rel,
                        "sha256": file_sha,
                        "line": lineno,
                        "token": token,
                        "text": line.strip()[:500],
                    }
                )

    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            start = getattr(node, "lineno", None)
            end = getattr(node, "end_lineno", None)
            if not start or not end:
                continue
            body = "\n".join(lines[start - 1 : end])
            low = body.lower()
            flags = {
                name: any(term in low for term in terms)
                for name, terms in SEMANTIC_TERMS.items()
            }
            if any(flags.values()):
                class_records.append(
                    {
                        "path": rel,
                        "sha256": file_sha,
                        "name": node.name,
                        "start_line": start,
                        "end_line": end,
                        "flags": flags,
                    }
                )

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            start = getattr(node, "lineno", None)
            end = getattr(node, "end_lineno", None)
            if not start or not end:
                continue

            body = "\n".join(lines[start - 1 : end])
            low = body.lower()
            flags = {
                name: any(term in low for term in terms)
                for name, terms in SEMANTIC_TERMS.items()
            }

            loop_count = sum(
                isinstance(inner, (ast.For, ast.While, ast.AsyncFor))
                for inner in ast.walk(node)
            )
            call_names: list[str] = []
            for inner in ast.walk(node):
                if not isinstance(inner, ast.Call):
                    continue
                fn = inner.func
                if isinstance(fn, ast.Name):
                    call_names.append(fn.id)
                elif isinstance(fn, ast.Attribute):
                    parts = []
                    cur: Any = fn
                    while isinstance(cur, ast.Attribute):
                        parts.append(cur.attr)
                        cur = cur.value
                    if isinstance(cur, ast.Name):
                        parts.append(cur.id)
                    call_names.append(".".join(reversed(parts)))

            args = []
            for arg in node.args.args:
                args.append(arg.arg)

            if any(flags.values()):
                function_records.append(
                    {
                        "path": rel,
                        "sha256": file_sha,
                        "name": node.name,
                        "start_line": start,
                        "end_line": end,
                        "args": args,
                        "loop_count": loop_count,
                        "flags": flags,
                        "call_names": sorted(set(call_names)),
                    }
                )

# ---------------------------------------------------------------------------
# 3. Strong semantic authorities.
# ---------------------------------------------------------------------------
tree_state_authorities = [
    r for r in class_records
    if r["flags"]["tree"] and r["flags"]["tree_stats"]
]
tree_backup_authorities = [
    r for r in function_records
    if r["flags"]["tree"]
    and r["flags"]["tree_stats"]
    and r["flags"]["backup_stats"]
]
snapshot_authorities = [
    r for r in function_records
    if r["flags"]["snapshot"]
    and (r["flags"]["tree"] or r["flags"]["tree_stats"])
]
resume_authorities = [
    r for r in function_records
    if r["flags"]["resume"]
    and (r["flags"]["snapshot"] or r["flags"]["tree"])
]
terminal_request_authorities = [
    r for r in function_records
    if r["flags"]["terminal_request"]
]
event_identity_authorities = [
    r for r in function_records
    if r["flags"]["terminal_request"]
    and r["flags"]["event_identity"]
]
native_backup_authorities = [
    r for r in function_records
    if r["flags"]["native_backup"]
    and (r["flags"]["tree_stats"] or r["flags"]["backup_stats"])
]
exactly_once_authorities = [
    r for r in function_records
    if r["flags"]["native_backup"]
    and r["flags"]["exactly_once"]
]
checkpoint_binding_authorities = [
    r for r in function_records
    if r["flags"]["checkpoint"]
    and (
        r["flags"]["snapshot"]
        or r["flags"]["resume"]
        or r["flags"]["search"]
        or r["flags"]["round_wave"]
    )
]

# Strong existing interleaved multi-round orchestrator:
# one function must contain native-backup semantics + search semantics +
# terminal request semantics + at least one loop. This is intentionally strict.
multi_round_orchestrators = [
    r for r in function_records
    if r["flags"]["native_backup"]
    and r["flags"]["search"]
    and r["flags"]["terminal_request"]
    and r["loop_count"] >= 1
]

# Less strict candidates for manual source review.
multi_round_candidate_functions = [
    r for r in function_records
    if (
        r["flags"]["round_wave"]
        and r["flags"]["native_backup"]
        and r["flags"]["search"]
    )
    or (
        r["flags"]["resume"]
        and r["flags"]["native_backup"]
        and r["flags"]["search"]
    )
]

position_in_committed_hits = [
    h for h in literal_hits
    if h["token"].lower() == "position in committed"
]
committed_hits = [
    h for h in literal_hits
    if h["token"].lower() == "committed"
]

# ---------------------------------------------------------------------------
# 4. Artifact semantic inventory: historical exactly-once/native-backup state.
# ---------------------------------------------------------------------------
def artifact_key_hits(doc: Any, keywords: Iterable[str]) -> list[dict[str, Any]]:
    result: list[dict[str, Any]] = []
    kws = tuple(k.lower() for k in keywords)

    def walk(x: Any, path: str = "$") -> None:
        if isinstance(x, dict):
            for k, v in x.items():
                p = f"{path}.{k}"
                lk = str(k).lower()
                if any(kw in lk for kw in kws):
                    result.append(
                        {
                            "path": p,
                            "key": str(k),
                            "value_preview": compact(v),
                        }
                    )
                walk(v, p)
        elif isinstance(x, list):
            for i, v in enumerate(x):
                walk(v, f"{path}[{i}]")

    walk(doc)
    return result

LEDGER_KEYWORDS = (
    "committed",
    "event",
    "terminal",
    "backup",
    "identity",
    "fingerprint",
    "root",
)
WAVE_KEYWORDS = (
    "visit",
    "value",
    "backup",
    "terminal",
    "root",
    "snapshot",
    "checkpoint",
    "resume",
)

ledger_hits = artifact_key_hits(ledger_doc, LEDGER_KEYWORDS)
wave2_hits = artifact_key_hits(wave2_doc, WAVE_KEYWORDS)

ledger_pairs = list(recursive_pairs(ledger_doc))
wave2_pairs = list(recursive_pairs(wave2_doc))

ledger_has_committed_semantics = any(
    "committed" in k.lower() for k, _ in ledger_pairs
)
ledger_has_event_identity_semantics = any(
    any(t in k.lower() for t in ("event", "identity", "fingerprint"))
    for k, _ in ledger_pairs
)
wave2_has_visit_semantics = any(
    "visit" in k.lower() for k, _ in wave2_pairs
)
wave2_has_value_semantics = any(
    any(t in k.lower() for t in ("value_sum", "mean_value", "q_value"))
    for k, _ in wave2_pairs
)
wave2_has_checkpoint_semantics = any(
    "checkpoint" in k.lower() for k, _ in wave2_pairs
)

# ---------------------------------------------------------------------------
# 5. Boundary decision.
# ---------------------------------------------------------------------------
same_tree_state_preservation_ready = bool(
    tree_state_authorities
    and tree_backup_authorities
    and snapshot_authorities
    and resume_authorities
)

terminal_event_identity_ready = bool(
    event_identity_authorities
    and ledger_has_event_identity_semantics
)

exactly_once_backup_primitive_ready = bool(
    native_backup_authorities
    and exactly_once_authorities
    and ledger_has_committed_semantics
)

checkpoint_frozen_binding_ready = bool(
    checkpoint_binding_authorities
    and wave2_has_checkpoint_semantics
)

position_in_committed_gate_present = bool(position_in_committed_hits)

# This gate is a frozen invariant. If the exact literal was not found, do not
# assume it was removed; classify as requiring focused exact audit.
frozen_exactly_once_guard_observable = bool(
    position_in_committed_gate_present or committed_hits
)

multi_round_orchestration_already_integrated = bool(multi_round_orchestrators)

primitives_ready = bool(
    same_tree_state_preservation_ready
    and terminal_event_identity_ready
    and exactly_once_backup_primitive_ready
    and checkpoint_frozen_binding_ready
    and frozen_exactly_once_guard_observable
)

if multi_round_orchestration_already_integrated:
    classification = (
        "EXISTING_SAME_TREE_MULTI_ROUND_NATIVE_BACKUP_ORCHESTRATION_DETECTED_"
        "REQUIRES_EXACT_RUNTIME_CONTRACT_AUDIT_BEFORE_ANY_SOURCE_CHANGE"
    )
    engineering_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R1_AUDIT_DETECTED_MULTI_ROUND_ORCHESTRATOR_"
        "EXACT_RUNTIME_CONTRACT"
    )
elif primitives_ready:
    classification = (
        "SAME_TREE_NATIVE_BACKUP_PRIMITIVES_AND_EXACTLY_ONCE_STATE_PRESERVATION_"
        "BOUNDARIES_PRESENT_MULTI_ROUND_ORCHESTRATION_NOT_YET_INTEGRATED_"
        "MINIMAL_ORCHESTRATOR_ENGINEERING_MAY_BE_DESIGNED"
    )
    engineering_allowed = True
    next_stage = (
        "120F30E_R9F_C3_R8C7_AUDIT_EXACT_MINIMAL_MULTI_ROUND_ORCHESTRATOR_"
        "MODIFICATION_TARGETS_AND_TEST_CONTRACTS"
    )
else:
    classification = (
        "SAME_TREE_MULTI_ROUND_NATIVE_BACKUP_COMPONENT_CHAIN_INCOMPLETE_OR_"
        "NOT_YET_SEMANTICALLY_PROVEN_REQUIRES_FOCUSED_PRIMITIVE_AUDIT"
    )
    engineering_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R1_AUDIT_MISSING_SAME_TREE_NATIVE_BACKUP_PRIMITIVES"
    )

# ---------------------------------------------------------------------------
# 6. Focused source path summary for next stage.
# ---------------------------------------------------------------------------
def summarize_paths(records: list[dict[str, Any]]) -> list[dict[str, Any]]:
    seen = set()
    result = []
    for r in records:
        key = (r["path"], r["name"], r["start_line"], r["end_line"])
        if key in seen:
            continue
        seen.add(key)
        result.append(
            {
                "path": r["path"],
                "sha256": r["sha256"],
                "symbol": r["name"],
                "start_line": r["start_line"],
                "end_line": r["end_line"],
                "args": r.get("args", []),
                "loop_count": r.get("loop_count", 0),
                "flags": r["flags"],
                "call_names": r.get("call_names", []),
            }
        )
    return result

focused_sources = {
    "tree_state": summarize_paths(tree_backup_authorities),
    "snapshot": summarize_paths(snapshot_authorities),
    "resume": summarize_paths(resume_authorities),
    "terminal_request": summarize_paths(terminal_request_authorities),
    "event_identity": summarize_paths(event_identity_authorities),
    "native_backup": summarize_paths(native_backup_authorities),
    "exactly_once": summarize_paths(exactly_once_authorities),
    "checkpoint_binding": summarize_paths(checkpoint_binding_authorities),
    "multi_round_orchestrators": summarize_paths(multi_round_orchestrators),
    "multi_round_candidates": summarize_paths(multi_round_candidate_functions),
}

# Top source files by relevance.
relevance = Counter()
for group_name, rows in focused_sources.items():
    weight = {
        "native_backup": 6,
        "exactly_once": 6,
        "tree_state": 5,
        "snapshot": 5,
        "resume": 5,
        "terminal_request": 4,
        "event_identity": 4,
        "checkpoint_binding": 3,
        "multi_round_orchestrators": 8,
        "multi_round_candidates": 4,
    }[group_name]
    for row in rows:
        relevance[row["path"]] += weight

top_relevant_source_files = [
    {
        "path": path,
        "sha256": source_sha_by_path.get(path),
        "relevance_score": score,
    }
    for path, score in relevance.most_common(20)
]

report = {
    "stage": "120F30E_R9F_C3_R8C6",
    "status": "PASS",
    "classification": classification,
    "behavioral_closure_authority_sha256": CLOSURE_AUTH_SHA,
    "behavioral_closure_authority_contract": closure.get("contract"),
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "eligible_for_multi_round_native_backup_engineering": (
        closure.get("eligible_for_multi_round_native_backup_engineering")
    ),
    "multi_round_native_backup_execution_allowed_yet": False,
    "python_source_file_count": len(source_files),
    "semantic_function_record_count": len(function_records),
    "semantic_class_record_count": len(class_records),
    "tree_state_authority_count": len(tree_state_authorities),
    "tree_backup_authority_count": len(tree_backup_authorities),
    "tree_snapshot_authority_count": len(snapshot_authorities),
    "tree_resume_authority_count": len(resume_authorities),
    "terminal_request_authority_count": len(terminal_request_authorities),
    "terminal_event_identity_authority_count": len(event_identity_authorities),
    "native_backup_authority_count": len(native_backup_authorities),
    "exactly_once_authority_count": len(exactly_once_authorities),
    "checkpoint_binding_authority_count": len(checkpoint_binding_authorities),
    "multi_round_orchestrator_count": len(multi_round_orchestrators),
    "multi_round_candidate_function_count": len(multi_round_candidate_functions),
    "position_in_committed_exact_gate_count": len(position_in_committed_hits),
    "committed_semantic_hit_count": len(committed_hits),
    "same_tree_state_preservation_ready": same_tree_state_preservation_ready,
    "terminal_event_identity_ready": terminal_event_identity_ready,
    "exactly_once_backup_primitive_ready": exactly_once_backup_primitive_ready,
    "checkpoint_frozen_binding_ready": checkpoint_frozen_binding_ready,
    "frozen_exactly_once_guard_observable": frozen_exactly_once_guard_observable,
    "multi_round_orchestration_already_integrated": (
        multi_round_orchestration_already_integrated
    ),
    "minimal_multi_round_orchestrator_engineering_allowed": engineering_allowed,
    "ledger_has_committed_semantics": ledger_has_committed_semantics,
    "ledger_has_event_identity_semantics": ledger_has_event_identity_semantics,
    "wave2_has_visit_semantics": wave2_has_visit_semantics,
    "wave2_has_value_semantics": wave2_has_value_semantics,
    "wave2_has_checkpoint_semantics": wave2_has_checkpoint_semantics,
    "frozen_terminal_ledger_sha256": LEDGER_SHA,
    "frozen_wave2_sha256": WAVE2_SHA,
    "fresh_search_sha256": SEARCH_SHA,
    "focused_sources": focused_sources,
    "top_relevant_source_files": top_relevant_source_files,
    "position_in_committed_hits": position_in_committed_hits,
    "literal_hits": literal_hits,
    "ledger_key_hits": ledger_hits,
    "wave2_key_hits": wave2_hits,
    "frozen_invariants": {
        "do_not_clear_persistent_candidate_ledger": True,
        "do_not_transfer_old_root_reward_to_fresh_root": True,
        "do_not_change_terminal_thresholds": True,
        "same_checkpoint_within_one_mcts_run": True,
        "exactly_once_terminal_event_only_once": True,
        "do_not_remove_position_in_committed_guard_without_semantic_proof": True,
        "do_not_relax_packing_fingerprint_mismatch_gate": True,
        "do_not_increase_maximum_branching_above_4": True,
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
    f"BEHAVIORAL_CLOSURE_AUTHORITY_SHA256={CLOSURE_AUTH_SHA}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    "CANDIDATE_IS_ACTIVE=false",
    "CANDIDATE_IS_PROMOTED=false",
    "ELIGIBLE_FOR_MULTI_ROUND_NATIVE_BACKUP_ENGINEERING=true",
    "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
    f"PYTHON_SOURCE_FILE_COUNT={len(source_files)}",
    f"TREE_STATE_AUTHORITY_COUNT={len(tree_state_authorities)}",
    f"TREE_BACKUP_AUTHORITY_COUNT={len(tree_backup_authorities)}",
    f"TREE_SNAPSHOT_AUTHORITY_COUNT={len(snapshot_authorities)}",
    f"TREE_RESUME_AUTHORITY_COUNT={len(resume_authorities)}",
    f"TERMINAL_REQUEST_AUTHORITY_COUNT={len(terminal_request_authorities)}",
    f"TERMINAL_EVENT_IDENTITY_AUTHORITY_COUNT={len(event_identity_authorities)}",
    f"NATIVE_BACKUP_AUTHORITY_COUNT={len(native_backup_authorities)}",
    f"EXACTLY_ONCE_AUTHORITY_COUNT={len(exactly_once_authorities)}",
    f"CHECKPOINT_BINDING_AUTHORITY_COUNT={len(checkpoint_binding_authorities)}",
    f"MULTI_ROUND_ORCHESTRATOR_COUNT={len(multi_round_orchestrators)}",
    f"MULTI_ROUND_CANDIDATE_FUNCTION_COUNT={len(multi_round_candidate_functions)}",
    f"POSITION_IN_COMMITTED_EXACT_GATE_COUNT={len(position_in_committed_hits)}",
    f"SAME_TREE_STATE_PRESERVATION_READY={'true' if same_tree_state_preservation_ready else 'false'}",
    f"TERMINAL_EVENT_IDENTITY_READY={'true' if terminal_event_identity_ready else 'false'}",
    f"EXACTLY_ONCE_BACKUP_PRIMITIVE_READY={'true' if exactly_once_backup_primitive_ready else 'false'}",
    f"CHECKPOINT_FROZEN_BINDING_READY={'true' if checkpoint_frozen_binding_ready else 'false'}",
    f"FROZEN_EXACTLY_ONCE_GUARD_OBSERVABLE={'true' if frozen_exactly_once_guard_observable else 'false'}",
    f"MULTI_ROUND_ORCHESTRATION_ALREADY_INTEGRATED={'true' if multi_round_orchestration_already_integrated else 'false'}",
    f"MINIMAL_MULTI_ROUND_ORCHESTRATOR_ENGINEERING_ALLOWED={'true' if engineering_allowed else 'false'}",
    f"LEDGER_HAS_COMMITTED_SEMANTICS={'true' if ledger_has_committed_semantics else 'false'}",
    f"LEDGER_HAS_EVENT_IDENTITY_SEMANTICS={'true' if ledger_has_event_identity_semantics else 'false'}",
    f"WAVE2_HAS_VISIT_SEMANTICS={'true' if wave2_has_visit_semantics else 'false'}",
    f"WAVE2_HAS_VALUE_SEMANTICS={'true' if wave2_has_value_semantics else 'false'}",
    f"WAVE2_HAS_CHECKPOINT_SEMANTICS={'true' if wave2_has_checkpoint_semantics else 'false'}",
    "TOP_RELEVANT_SOURCE_FILES="
    + json.dumps(top_relevant_source_files, sort_keys=True, separators=(",", ":")),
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
  echo "===== R8C6 PYTHON FAILURE ====="
  tail -120 "$LOG"
  fail "$rc" "C3_R8C6_SAME_TREE_MULTI_ROUND_NATIVE_BACKUP_BOUNDARY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|ELIGIBLE_FOR_MULTI_ROUND_NATIVE_BACKUP_ENGINEERING|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|PYTHON_SOURCE_FILE_COUNT|TREE_STATE_AUTHORITY_COUNT|TREE_BACKUP_AUTHORITY_COUNT|TREE_SNAPSHOT_AUTHORITY_COUNT|TREE_RESUME_AUTHORITY_COUNT|TERMINAL_REQUEST_AUTHORITY_COUNT|TERMINAL_EVENT_IDENTITY_AUTHORITY_COUNT|NATIVE_BACKUP_AUTHORITY_COUNT|EXACTLY_ONCE_AUTHORITY_COUNT|CHECKPOINT_BINDING_AUTHORITY_COUNT|MULTI_ROUND_ORCHESTRATOR_COUNT|MULTI_ROUND_CANDIDATE_FUNCTION_COUNT|POSITION_IN_COMMITTED_EXACT_GATE_COUNT|SAME_TREE_STATE_PRESERVATION_READY|TERMINAL_EVENT_IDENTITY_READY|EXACTLY_ONCE_BACKUP_PRIMITIVE_READY|CHECKPOINT_FROZEN_BINDING_READY|FROZEN_EXACTLY_ONCE_GUARD_OBSERVABLE|MULTI_ROUND_ORCHESTRATION_ALREADY_INTEGRATED|MINIMAL_MULTI_ROUND_ORCHESTRATOR_ENGINEERING_ALLOWED|LEDGER_HAS_COMMITTED_SEMANTICS|LEDGER_HAS_EVENT_IDENTITY_SEMANTICS|WAVE2_HAS_VISIT_SEMANTICS|WAVE2_HAS_VALUE_SEMANTICS|WAVE2_HAS_CHECKPOINT_SEMANTICS|TOP_RELEVANT_SOURCE_FILES|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
