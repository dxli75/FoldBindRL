#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R5"
TMP_ROOT="/tmp/a_x"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R4_exact_stagewise_canary_plan_build.json"

PROD="$PROJECT/scripts/run/run_production_learning_cycle.py"
PROD_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

REPORT="${TMP_ROOT}/${STAGE}_exact_terminal_subchain_order_and_handoff.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_terminal_subchain_order_and_handoff.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_terminal_subchain_order_and_handoff.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_terminal_subchain_excerpts.txt"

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
[ -f "$R4_REPORT" ] || fail 120 "R8C13_R4_REPORT_MISSING"
[ -f "$PROD" ] || fail 120 "PRODUCTION_CYCLE_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$PLAN" "$PLAN_SHA" "$R4_REPORT" "$PROD" "$PROD_SHA" "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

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
    r4_report_s,
    prod_s,
    prod_sha,
    report_s,
    details_s,
    excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PLAN = Path(plan_s).resolve()
R4_REPORT = Path(r4_report_s).resolve()
PROD = Path(prod_s).resolve()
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
        "terminal_candidate", "terminal_portfolio", "candidate_portfolio",
        "materialize", "portfolio",
    ),
    "ESMFold_monomer_evaluation": (
        "esmfold", "esm-fold", "esm_fold",
    ),
    "DSSP_monomer_hard_gate": (
        "dssp", "mkdssp", "monomer_gate", "monomer hard gate",
    ),
    "Boltz_complex_evaluation": (
        "boltz", "boltz2",
    ),
    "target_patch_and_physics_evaluation": (
        "target_patch", "target patch", "physics", "interface",
        "contact", "anchor",
    ),
    "frozen_terminal_value": (
        "terminal_value", "terminal value", "reward_ready",
        "frozen_terminal", "native_terminal",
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

def require_sha(path: Path, expected: str, label: str) -> None:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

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

# ---------------------------------------------------------------------
# 1. Prerequisite plan / source integrity.
# ---------------------------------------------------------------------
require_sha(PLAN, plan_sha, "CANARY_PLAN")
require_sha(PROD, prod_sha, "PRODUCTION_CYCLE")

plan = load_json(PLAN)
r4 = load_json(R4_REPORT)

if r4.get("status") != "PASS":
    raise BoundaryError("R8C13_R4_NOT_PASS")
if r4.get("plan_artifact_sha256") != plan_sha:
    raise BoundaryError("R8C13_R4_PLAN_SHA_DIFFERS")
if plan.get("contract") != "stagewise-controlled-multi-round-native-backup-canary-plan-v1":
    raise BoundaryError(f"PLAN_CONTRACT_DIFFERS:{plan.get('contract')}")
if plan.get("execution_allowed_yet") is not False:
    raise BoundaryError("PLAN_EXECUTION_ALREADY_ALLOWED")

terminal_stage = plan.get("terminal_stage")
if not isinstance(terminal_stage, dict):
    raise BoundaryError("PLAN_TERMINAL_STAGE_MISSING")
if terminal_stage.get("required_order_semantics") != STAGES:
    raise BoundaryError("PLAN_REQUIRED_TERMINAL_ORDER_DIFFERS")

inventory = terminal_stage.get("entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("PLAN_TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

# ---------------------------------------------------------------------
# 2. Verify terminal entrypoints and classify their exact observable roles.
# ---------------------------------------------------------------------
entrypoints = []
for item in inventory:
    if not isinstance(item, dict):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_NOT_OBJECT")
    rel = item.get("path")
    expected_sha = item.get("sha256")
    if not isinstance(rel, str) or not isinstance(expected_sha, str):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_INVALID")

    path = PROJECT / rel
    require_sha(path, expected_sha, f"TERMINAL_ENTRYPOINT:{rel}")
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    low = text.lower()

    roles = {
        role: [tok for tok in toks if tok in low]
        for role, toks in ROLE_TOKENS.items()
    }

    reads = []
    writes = []
    argparse_options = []

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        call_text = source_segment(text, node)

        if name and name.endswith("add_argument"):
            opts = []
            kwargs = {}
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    opts.append(arg.value)
            for kw in node.keywords:
                if kw.arg:
                    kwargs[kw.arg] = source_segment(text, kw.value)
            if opts:
                argparse_options.append({
                    "line": int(node.lineno),
                    "options": opts,
                    "kwargs": kwargs,
                })

        lname = (name or "").lower()
        if any(t in lname for t in (
            "read_text", "read_bytes", "json.load", "torch.load", "load_json",
        )):
            reads.append({
                "line": int(node.lineno),
                "name": name,
                "text": call_text[:1200],
            })
        if any(t in lname for t in (
            "write_text", "write_bytes", "json.dump", "torch.save",
            "save_json", "replace", "rename",
        )):
            writes.append({
                "line": int(node.lineno),
                "name": name,
                "text": call_text[:1200],
            })

    entrypoints.append({
        "path": rel,
        "sha256": expected_sha,
        "roles": roles,
        "argparse_options": argparse_options,
        "read_calls": reads,
        "write_calls": writes,
    })

role_to_entrypoints = {
    role: [
        {
            "path": rec["path"],
            "sha256": rec["sha256"],
            "evidence": rec["roles"][role],
        }
        for rec in entrypoints
        if rec["roles"][role]
    ]
    for role in STAGES
}
roles_present = {role: bool(role_to_entrypoints[role]) for role in STAGES}
all_roles_present = all(roles_present.values())

# ---------------------------------------------------------------------
# 3. Look for an authoritative in-source order in production cycle.
#    We only call it "exact" when one function contains AST calls for every
#    required role in strict increasing line order.
# ---------------------------------------------------------------------
prod_text = PROD.read_text(encoding="utf-8")
prod_tree = ast.parse(prod_text)
production_order_evidence = []

for node in ast.walk(prod_tree):
    if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        continue

    role_lines = {role: [] for role in STAGES}

    for inner in ast.walk(node):
        if not isinstance(inner, ast.Call):
            continue
        call_text = source_segment(prod_text, inner).lower()
        for role, toks in ROLE_TOKENS.items():
            if any(tok in call_text for tok in toks):
                role_lines[role].append(int(inner.lineno))

    if all(role_lines[role] for role in STAGES):
        first_lines = [min(role_lines[role]) for role in STAGES]
        if first_lines == sorted(first_lines) and len(set(first_lines)) == len(first_lines):
            production_order_evidence.append({
                "symbol": node.name,
                "start_line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "first_call_line_by_role": {
                    role: min(role_lines[role])
                    for role in STAGES
                },
            })

production_exact_order_proven = bool(production_order_evidence)

# ---------------------------------------------------------------------
# 4. Conservative artifact-handoff observability.
# ---------------------------------------------------------------------
handoff = {}
handoff_gaps = []

for idx, role in enumerate(STAGES):
    recs = [
        rec for rec in entrypoints
        if rec["roles"][role]
    ]
    read_surface = any(
        rec["read_calls"] or rec["argparse_options"]
        for rec in recs
    )
    write_surface = any(
        rec["write_calls"] or rec["argparse_options"]
        for rec in recs
    )
    handoff[role] = {
        "entrypoint_count": len(recs),
        "input_surface_observable": read_surface,
        "output_surface_observable": write_surface,
    }

    if not recs:
        handoff_gaps.append(f"{role}:NO_ENTRYPOINT")
    if idx > 0 and not read_surface and not production_exact_order_proven:
        handoff_gaps.append(f"{role}:INPUT_HANDOFF_NOT_PROVEN")
    if idx < len(STAGES) - 1 and not write_surface and not production_exact_order_proven:
        handoff_gaps.append(f"{role}:OUTPUT_HANDOFF_NOT_PROVEN")

handoff_ready = not handoff_gaps

# ---------------------------------------------------------------------
# 5. Decision.
# ---------------------------------------------------------------------
if all_roles_present and production_exact_order_proven and handoff_ready:
    classification = (
        "EXACT_TERMINAL_EVALUATION_SUBCHAIN_ORDER_AND_ARTIFACT_HANDOFF_"
        "PROVEN_READY_TO_FREEZE_PREEXECUTION_TERMINAL_SUBCHAIN_AUTHORITY"
    )
    order_resolved = True
    handoff_resolved = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R6_FREEZE_EXACT_TERMINAL_SUBCHAIN_"
        "PREEXECUTION_AUTHORITY"
    )
elif all_roles_present and handoff_ready:
    classification = (
        "ALL_TERMINAL_SUBCHAIN_COMPONENTS_AND_HANDOFF_SURFACES_PRESENT_BUT_"
        "AUTHORITATIVE_EXECUTION_ORDER_NOT_YET_PROVEN_REQUIRES_FOCUSED_"
        "ORDER_SOURCE_AUDIT"
    )
    order_resolved = False
    handoff_resolved = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R6_AUDIT_AUTHORITATIVE_TERMINAL_"
        "SUBCHAIN_ORDER_SOURCE"
    )
else:
    classification = (
        "TERMINAL_EVALUATION_SUBCHAIN_COMPONENT_OR_ARTIFACT_HANDOFF_GAPS_"
        "REMAIN_REQUIRES_FOCUSED_GAP_AUDIT_BEFORE_EXECUTION"
    )
    order_resolved = False
    handoff_resolved = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R6_AUDIT_MISSING_TERMINAL_SUBCHAIN_"
        "COMPONENT_OR_HANDOFF"
    )

# ---------------------------------------------------------------------
# 6. Excerpts / reports.
# ---------------------------------------------------------------------
parts = []
parts.append(
    "######## ROLE_TO_ENTRYPOINTS ########\n"
    + json.dumps(role_to_entrypoints, indent=2, sort_keys=True)
    + "\n\n"
)
parts.append(
    "######## PRODUCTION_ORDER_EVIDENCE ########\n"
    + json.dumps(production_order_evidence, indent=2, sort_keys=True)
    + "\n\n"
)
parts.append(
    "######## HANDOFF ########\n"
    + json.dumps(handoff, indent=2, sort_keys=True)
    + "\n"
)
EXCERPTS.write_text("".join(parts), encoding="utf-8")

report = {
    "stage": "120F30E_R9F_C3_R8C13_R5",
    "status": "PASS",
    "classification": classification,
    "plan_artifact_sha256": plan_sha,
    "terminal_entrypoint_count": len(entrypoints),
    "roles_present": roles_present,
    "role_to_entrypoints": role_to_entrypoints,
    "all_roles_present": all_roles_present,
    "production_cycle_sha256": prod_sha,
    "production_order_evidence": production_order_evidence,
    "production_exact_order_proven": production_exact_order_proven,
    "artifact_handoff": handoff,
    "handoff_gaps": handoff_gaps,
    "handoff_ready": handoff_ready,
    "terminal_subchain_order_resolved": order_resolved,
    "terminal_artifact_handoff_resolved": handoff_resolved,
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

lines = [
    f"CLASSIFICATION={classification}",
    f"PLAN_ARTIFACT_SHA256={plan_sha}",
    f"TERMINAL_ENTRYPOINT_COUNT={len(entrypoints)}",
    f"ALL_ROLES_PRESENT={'true' if all_roles_present else 'false'}",
    "ROLES_PRESENT=" + json.dumps(roles_present, sort_keys=True, separators=(",", ":")),
    f"PRODUCTION_CYCLE_SHA256={prod_sha}",
    f"PRODUCTION_EXACT_ORDER_PROVEN={'true' if production_exact_order_proven else 'false'}",
    f"PRODUCTION_ORDER_EVIDENCE_COUNT={len(production_order_evidence)}",
    f"HANDOFF_READY={'true' if handoff_ready else 'false'}",
    "HANDOFF_GAPS=" + json.dumps(handoff_gaps, separators=(",", ":")),
    f"TERMINAL_SUBCHAIN_ORDER_RESOLVED={'true' if order_resolved else 'false'}",
    f"TERMINAL_ARTIFACT_HANDOFF_RESOLVED={'true' if handoff_resolved else 'false'}",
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
]
DETAILS.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R5 FAILURE ====="
  tail -180 "$LOG"
  fail "$rc" "EXACT_TERMINAL_SUBCHAIN_ORDER_AND_HANDOFF_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PLAN_ARTIFACT_SHA256|TERMINAL_ENTRYPOINT_COUNT|ALL_ROLES_PRESENT|ROLES_PRESENT|PRODUCTION_CYCLE_SHA256|PRODUCTION_EXACT_ORDER_PROVEN|PRODUCTION_ORDER_EVIDENCE_COUNT|HANDOFF_READY|HANDOFF_GAPS|TERMINAL_SUBCHAIN_ORDER_RESOLVED|TERMINAL_ARTIFACT_HANDOFF_RESOLVED|EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
