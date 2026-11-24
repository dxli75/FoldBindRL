#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R6"
TMP_ROOT="/tmp/a_x"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"
R5_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R5_exact_terminal_subchain_order_and_handoff.json"

REPORT="${TMP_ROOT}/${STAGE}_authoritative_terminal_order_source.json"
DETAILS="${TMP_ROOT}/${STAGE}_authoritative_terminal_order_source.txt"
LOG="${TMP_ROOT}/${STAGE}_authoritative_terminal_order_source.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_authoritative_terminal_order_excerpts.txt"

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
[ -f "$PLAN" ] || fail 120 "PLAN_MISSING"
[ -f "$R5_REPORT" ] || fail 120 "R8C13_R5_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$PLAN" "$PLAN_SHA" "$R5_REPORT" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    plan_s,
    plan_sha,
    r5_report_s,
    report_s,
    details_s,
    excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PLAN = Path(plan_s).resolve()
R5_REPORT = Path(r5_report_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]

ROLE_TOKENS = {
    "terminal_candidate_materialization": (
        "terminal_candidate",
        "terminal_portfolio",
        "candidate_portfolio",
        "materialize",
        "portfolio",
    ),
    "ESMFold_monomer_evaluation": (
        "esmfold",
        "esm-fold",
        "esm_fold",
    ),
    "DSSP_monomer_hard_gate": (
        "dssp",
        "mkdssp",
        "monomer_gate",
    ),
    "Boltz_complex_evaluation": (
        "boltz",
        "boltz2",
    ),
    "target_patch_and_physics_evaluation": (
        "target_patch",
        "target patch",
        "physics",
        "interface",
        "contact",
        "anchor",
    ),
    "frozen_terminal_value": (
        "terminal_value",
        "terminal value",
        "reward_ready",
        "frozen_terminal",
        "native_terminal",
    ),
}

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load_json(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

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
        seg = ast.get_source_segment(text, node)
    except Exception:
        seg = None
    return (seg or "").strip()

if sha256_file(PLAN) != plan_sha:
    raise BoundaryError(
        f"PLAN_SHA_DIFFERS:{sha256_file(PLAN)}:{plan_sha}"
    )

plan = load_json(PLAN)
r5 = load_json(R5_REPORT)

if r5.get("status") != "PASS":
    raise BoundaryError("R8C13_R5_NOT_PASS")
if r5.get("all_roles_present") is not True:
    raise BoundaryError("R8C13_R5_ALL_ROLES_NOT_PRESENT")
if r5.get("handoff_ready") is not True:
    raise BoundaryError("R8C13_R5_HANDOFF_NOT_READY")
if r5.get("terminal_artifact_handoff_resolved") is not True:
    raise BoundaryError("R8C13_R5_ARTIFACT_HANDOFF_NOT_RESOLVED")
if r5.get("terminal_subchain_order_resolved") is not False:
    raise BoundaryError("R8C13_R5_ORDER_ALREADY_RESOLVED_UNEXPECTEDLY")

terminal_stage = plan.get("terminal_stage")
if not isinstance(terminal_stage, dict):
    raise BoundaryError("PLAN_TERMINAL_STAGE_MISSING")
if terminal_stage.get("required_order_semantics") != STAGES:
    raise BoundaryError("PLAN_REQUIRED_ORDER_DIFFERS")

inventory = terminal_stage.get("entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("PLAN_TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

entrypoints = []
for raw in inventory:
    if not isinstance(raw, dict):
        raise BoundaryError("ENTRYPOINT_RECORD_NOT_OBJECT")
    rel = raw.get("path")
    expected_sha = raw.get("sha256")
    if not isinstance(rel, str) or not isinstance(expected_sha, str):
        raise BoundaryError("ENTRYPOINT_RECORD_INVALID")

    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"ENTRYPOINT_MISSING:{rel}")
    observed = sha256_file(path)
    if observed != expected_sha:
        raise BoundaryError(
            f"ENTRYPOINT_SHA_DIFFERS:{rel}:{observed}:{expected_sha}"
        )

    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    low = text.lower()

    roles = {
        role: [tok for tok in ROLE_TOKENS[role] if tok in low]
        for role in STAGES
    }

    functions = []
    constants = []
    argparse_options = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            call_lines = {role: [] for role in STAGES}

            for inner in ast.walk(node):
                if not isinstance(inner, ast.Call):
                    continue
                call_text = (
                    f"{callable_name(inner.func) or ''} "
                    f"{source_segment(text, inner)}"
                ).lower()
                for role in STAGES:
                    if any(
                        tok in call_text
                        for tok in ROLE_TOKENS[role]
                    ):
                        call_lines[role].append(int(inner.lineno))

            functions.append({
                "symbol": node.name,
                "start_line": int(node.lineno),
                "end_line": int(
                    getattr(node, "end_lineno", node.lineno)
                ),
                "role_call_lines": {
                    role: sorted(lines)
                    for role, lines in call_lines.items()
                    if lines
                },
            })

        if isinstance(node, ast.Assign):
            value_text = source_segment(text, node.value)
            value_low = value_text.lower()
            seq = []
            for role in STAGES:
                hits = [
                    value_low.find(tok)
                    for tok in ROLE_TOKENS[role]
                    if tok in value_low
                ]
                if hits:
                    seq.append((min(hits), role))
            seq.sort()
            dedup = []
            for _, role in seq:
                if role not in dedup:
                    dedup.append(role)
            if len(dedup) >= 2:
                constants.append({
                    "line": int(node.lineno),
                    "targets": [
                        t.id
                        for t in node.targets
                        if isinstance(t, ast.Name)
                    ],
                    "stage_sequence": dedup,
                    "value": value_text[:2400],
                })

        if isinstance(node, ast.Call):
            name = callable_name(node.func)
            if name and name.endswith("add_argument"):
                opts = []
                for arg in node.args:
                    if (
                        isinstance(arg, ast.Constant)
                        and isinstance(arg.value, str)
                    ):
                        opts.append(arg.value)
                if opts:
                    argparse_options.append({
                        "line": int(node.lineno),
                        "options": opts,
                    })

    entrypoints.append({
        "path": rel,
        "sha256": expected_sha,
        "roles": roles,
        "functions": functions,
        "constants": constants,
        "argparse_options": argparse_options,
    })

# ------------------------------------------------------------------
# Explicit order authority candidates.
# ------------------------------------------------------------------
explicit = []

for rec in entrypoints:
    for fn in rec["functions"]:
        role_lines = fn["role_call_lines"]
        if all(role in role_lines and role_lines[role] for role in STAGES):
            firsts = [min(role_lines[role]) for role in STAGES]
            if firsts == sorted(firsts) and len(set(firsts)) == len(firsts):
                explicit.append({
                    "authority_type": "SINGLE_FUNCTION_AST_CALL_ORDER",
                    "path": rec["path"],
                    "sha256": rec["sha256"],
                    "symbol": fn["symbol"],
                    "start_line": fn["start_line"],
                    "end_line": fn["end_line"],
                    "stage_order": STAGES,
                    "first_call_line_by_stage": {
                        role: min(role_lines[role])
                        for role in STAGES
                    },
                })

    for const in rec["constants"]:
        if const["stage_sequence"] == STAGES:
            explicit.append({
                "authority_type": "EXPLICIT_STAGE_CONSTANT_ORDER",
                "path": rec["path"],
                "sha256": rec["sha256"],
                "line": const["line"],
                "targets": const["targets"],
                "stage_order": STAGES,
                "value": const["value"],
            })

# Deduplicate candidates.
seen = set()
dedup_explicit = []
for item in explicit:
    key = (
        item["authority_type"],
        item["path"],
        item.get("symbol"),
        item.get("line"),
    )
    if key in seen:
        continue
    seen.add(key)
    dedup_explicit.append(item)
explicit = dedup_explicit

# ------------------------------------------------------------------
# Conservative adjacent dependency support from CLI option semantics.
# ------------------------------------------------------------------
def option_tokens(option: str) -> set[str]:
    o = option.lower().replace("-", "_")
    return {
        tok for tok in (
            "candidate",
            "portfolio",
            "structure",
            "monomer",
            "dssp",
            "boltz",
            "complex",
            "interface",
            "physics",
            "terminal",
            "value",
            "reward",
            "result",
            "artifact",
            "manifest",
        )
        if tok in o
    }

stage_inputs = {role: set() for role in STAGES}
stage_outputs = {role: set() for role in STAGES}

for rec in entrypoints:
    supported = [
        role for role in STAGES
        if rec["roles"][role]
    ]
    for role in supported:
        for opt in rec["argparse_options"]:
            joined = " ".join(opt["options"]).lower()
            sem = set().union(
                *(option_tokens(o) for o in opt["options"])
            )
            if any(
                key in joined
                for key in (
                    "output", "--out", "result",
                    "artifact", "manifest", "cache",
                )
            ):
                stage_outputs[role].update(sem)
            else:
                stage_inputs[role].update(sem)

adjacent_support = {}
for a, b in zip(STAGES[:-1], STAGES[1:]):
    shared = stage_outputs[a] & stage_inputs[b]
    adjacent_support[f"{a}->{b}"] = sorted(shared)

all_adjacent_supported = all(
    bool(v) for v in adjacent_support.values()
)

authoritative_order_proven = bool(explicit)
if authoritative_order_proven:
    authority_mode = "EXPLICIT_SOURCE_ORDER"
    classification = (
        "AUTHORITATIVE_TERMINAL_SUBCHAIN_ORDER_SOURCE_PROVEN_BY_"
        "EXPLICIT_SOURCE_SEMANTICS_READY_TO_FREEZE_PREEXECUTION_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R7_FREEZE_EXACT_TERMINAL_SUBCHAIN_"
        "PREEXECUTION_AUTHORITY"
    )
elif all_adjacent_supported:
    authority_mode = "ARTIFACT_DEPENDENCY_ORDER_ONLY"
    classification = (
        "TERMINAL_SUBCHAIN_ADJACENT_ARTIFACT_DEPENDENCY_ORDER_COMPLETE_"
        "BUT_NO_EXPLICIT_SOURCE_AUTHORITY_FOUND_REQUIRES_MINIMAL_ORDER_"
        "AUTHORITY_ENGINEERING_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R7_AUDIT_MINIMAL_TERMINAL_ORDER_"
        "AUTHORITY_ENGINEERING_BOUNDARY"
    )
else:
    authority_mode = "UNRESOLVED"
    classification = (
        "AUTHORITATIVE_TERMINAL_SUBCHAIN_ORDER_SOURCE_NOT_PROVEN_AND_"
        "ADJACENT_ARTIFACT_DEPENDENCY_GAPS_REMAIN_REQUIRES_FOCUSED_"
        "DATAFLOW_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R7_AUDIT_TERMINAL_SUBCHAIN_"
        "ADJACENT_DATAFLOW_GAPS"
    )

EXCERPTS.write_text(
    "######## EXPLICIT ORDER CANDIDATES ########\n"
    + json.dumps(explicit, indent=2, sort_keys=True)
    + "\n\n######## ADJACENT DEPENDENCY SUPPORT ########\n"
    + json.dumps(adjacent_support, indent=2, sort_keys=True)
    + "\n\n######## ENTRYPOINTS ########\n"
    + json.dumps(entrypoints, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R6",
    "status": "PASS",
    "classification": classification,
    "plan_artifact_sha256": plan_sha,
    "terminal_entrypoint_count": len(entrypoints),
    "authority_mode": authority_mode,
    "authoritative_order_proven": authoritative_order_proven,
    "explicit_order_candidate_count": len(explicit),
    "explicit_order_candidates": explicit,
    "adjacent_dependency_support": adjacent_support,
    "all_adjacent_dependency_edges_supported": all_adjacent_supported,
    "execution_allowed_yet": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"PLAN_ARTIFACT_SHA256={plan_sha}",
        f"TERMINAL_ENTRYPOINT_COUNT={len(entrypoints)}",
        f"AUTHORITY_MODE={authority_mode}",
        f"AUTHORITATIVE_ORDER_PROVEN={'true' if authoritative_order_proven else 'false'}",
        f"EXPLICIT_ORDER_CANDIDATE_COUNT={len(explicit)}",
        f"ALL_ADJACENT_DEPENDENCY_EDGES_SUPPORTED={'true' if all_adjacent_supported else 'false'}",
        "ADJACENT_DEPENDENCY_SUPPORT="
        + json.dumps(adjacent_support, sort_keys=True, separators=(",", ":")),
        "EXECUTION_ALLOWED_YET=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R6 FAILURE ====="
  tail -200 "$LOG"
  fail "$rc" "AUTHORITATIVE_TERMINAL_ORDER_SOURCE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PLAN_ARTIFACT_SHA256|TERMINAL_ENTRYPOINT_COUNT|AUTHORITY_MODE|AUTHORITATIVE_ORDER_PROVEN|EXPLICIT_ORDER_CANDIDATE_COUNT|ALL_ADJACENT_DEPENDENCY_EDGES_SUPPORTED|ADJACENT_DEPENDENCY_SUPPORT|EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
