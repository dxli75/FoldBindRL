#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R7"
TMP_ROOT="/tmp/a_x"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

R6_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R6_authoritative_terminal_order_source.json"

REPORT="${TMP_ROOT}/${STAGE}_terminal_subchain_adjacent_dataflow_gaps.json"
DETAILS="${TMP_ROOT}/${STAGE}_terminal_subchain_adjacent_dataflow_gaps.txt"
LOG="${TMP_ROOT}/${STAGE}_terminal_subchain_adjacent_dataflow_gaps.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_terminal_subchain_adjacent_dataflow_excerpts.txt"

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
[ -f "$PLAN" ] || fail 120 "PLAN_MISSING:$PLAN"
[ -f "$R6_REPORT" ] || fail 120 "R8C13_R6_REPORT_MISSING:$R6_REPORT"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$PLAN" "$PLAN_SHA" "$R6_REPORT" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    plan_s,
    plan_sha,
    r6_report_s,
    report_s,
    details_s,
    excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PLAN = Path(plan_s).resolve()
R6_REPORT = Path(r6_report_s).resolve()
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

ADJACENT = list(zip(STAGES[:-1], STAGES[1:]))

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
        "monomer_filter",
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

# Semantic hints for artifact/variable handoff. These are intentionally broad,
# but are only used after exact AST/local-variable or exact key-name evidence.
SEMANTIC_HINTS = {
    "terminal_candidate_materialization": (
        "candidate", "sequence", "portfolio", "terminal_request",
        "terminal_candidate", "root_id", "action", "mutation",
    ),
    "ESMFold_monomer_evaluation": (
        "sequence", "monomer", "structure", "pdb", "cif", "esmfold",
        "plddt", "pae", "fold",
    ),
    "DSSP_monomer_hard_gate": (
        "monomer", "structure", "pdb", "dssp", "secondary_structure",
        "helix", "sheet", "gate", "pass", "status",
    ),
    "Boltz_complex_evaluation": (
        "monomer", "binder", "receptor", "complex", "boltz", "structure",
        "iptm", "ptm", "pae", "prediction",
    ),
    "target_patch_and_physics_evaluation": (
        "complex", "interface", "target_patch", "physics", "contact",
        "clash", "anchor", "energy", "buried", "hbond",
    ),
    "frozen_terminal_value": (
        "terminal", "value", "reward", "score", "reward_ready",
        "frozen", "backup_value",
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

def normalize_name(value: str) -> str:
    value = value.lower().strip()
    value = value.replace("-", "_")
    value = re.sub(r"[^a-z0-9_]+", "_", value)
    value = re.sub(r"_+", "_", value).strip("_")
    return value

def tokens_from_name(value: str) -> set[str]:
    n = normalize_name(value)
    parts = set(p for p in n.split("_") if p)
    if n:
        parts.add(n)
    return parts

def role_of_text(text: str) -> set[str]:
    low = text.lower()
    return {
        role
        for role, toks in ROLE_TOKENS.items()
        if any(tok in low for tok in toks)
    }

def assigned_targets(node: ast.AST) -> list[str]:
    out: list[str] = []
    if isinstance(node, ast.Name):
        out.append(node.id)
    elif isinstance(node, ast.Attribute):
        name = callable_name(node)
        if name:
            out.append(name)
    elif isinstance(node, (ast.Tuple, ast.List)):
        for elt in node.elts:
            out.extend(assigned_targets(elt))
    return out

def names_referenced(node: ast.AST) -> set[str]:
    out = set()
    for inner in ast.walk(node):
        if isinstance(inner, ast.Name):
            out.add(inner.id)
        elif isinstance(inner, ast.Attribute):
            n = callable_name(inner)
            if n:
                out.add(n)
    return out

def dict_literal_keys(node: ast.AST | None) -> set[str]:
    out = set()
    if node is None:
        return out
    for inner in ast.walk(node):
        if isinstance(inner, ast.Dict):
            for key in inner.keys:
                if isinstance(key, ast.Constant) and isinstance(key.value, str):
                    out.add(normalize_name(key.value))
    return out

def subscript_string_keys(node: ast.AST) -> set[str]:
    out = set()
    for inner in ast.walk(node):
        if not isinstance(inner, ast.Subscript):
            continue
        sl = inner.slice
        if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
            out.add(normalize_name(sl.value))
    return out

def string_literals(node: ast.AST) -> set[str]:
    out = set()
    for inner in ast.walk(node):
        if isinstance(inner, ast.Constant) and isinstance(inner.value, str):
            s = inner.value.strip()
            if s:
                out.add(s)
    return out

# ---------------------------------------------------------------------
# 1. Freeze prior plan/R6 conclusion.
# ---------------------------------------------------------------------
if sha256_file(PLAN) != plan_sha:
    raise BoundaryError(
        f"PLAN_SHA_DIFFERS:{sha256_file(PLAN)}:{plan_sha}"
    )

plan = load_json(PLAN)
r6 = load_json(R6_REPORT)

if r6.get("status") != "PASS":
    raise BoundaryError("R8C13_R6_NOT_PASS")
if r6.get("authority_mode") != "UNRESOLVED":
    raise BoundaryError(
        f"R8C13_R6_AUTHORITY_MODE_DIFFERS:{r6.get('authority_mode')}"
    )
if r6.get("authoritative_order_proven") is not False:
    raise BoundaryError("R8C13_R6_ORDER_ALREADY_PROVEN_UNEXPECTEDLY")
if r6.get("all_adjacent_dependency_edges_supported") is not False:
    raise BoundaryError("R8C13_R6_ADJACENT_CHAIN_ALREADY_COMPLETE_UNEXPECTEDLY")

terminal_stage = plan.get("terminal_stage")
if not isinstance(terminal_stage, dict):
    raise BoundaryError("PLAN_TERMINAL_STAGE_MISSING")
inventory = terminal_stage.get("entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("PLAN_TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

# ---------------------------------------------------------------------
# 2. Parse exact inventory entrypoints with parent-aware AST dataflow.
# ---------------------------------------------------------------------
entrypoints: list[dict[str, Any]] = []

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

    parents: dict[int, ast.AST] = {}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            parents[id(child)] = parent

    function_records = []

    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue

        call_records = []
        assignment_records = []
        return_records = []
        parameter_names = [a.arg for a in node.args.args] + [
            a.arg for a in node.args.kwonlyargs
        ]
        read_keys = set()
        literal_keys = set()
        literals = set()

        for inner in ast.walk(node):
            read_keys.update(subscript_string_keys(inner))
            literal_keys.update(dict_literal_keys(inner))
            literals.update(string_literals(inner))

            if isinstance(inner, ast.Call):
                call_text = source_segment(text, inner)
                roles = role_of_text(
                    f"{callable_name(inner.func) or ''} {call_text}"
                )

                target_names = []
                parent = parents.get(id(inner))
                if isinstance(parent, ast.Assign) and parent.value is inner:
                    for target in parent.targets:
                        target_names.extend(assigned_targets(target))
                elif isinstance(parent, ast.AnnAssign) and parent.value is inner:
                    target_names.extend(assigned_targets(parent.target))
                elif isinstance(parent, ast.NamedExpr) and parent.value is inner:
                    target_names.extend(assigned_targets(parent.target))

                call_records.append({
                    "line": int(inner.lineno),
                    "name": callable_name(inner.func),
                    "roles": sorted(roles),
                    "assigned_targets": target_names,
                    "referenced_names": sorted(names_referenced(inner)),
                    "literal_keys": sorted(dict_literal_keys(inner)),
                    "subscript_keys": sorted(subscript_string_keys(inner)),
                    "text": call_text[:1800],
                })

            elif isinstance(inner, (ast.Assign, ast.AnnAssign)):
                if isinstance(inner, ast.Assign):
                    targets = []
                    for t in inner.targets:
                        targets.extend(assigned_targets(t))
                    value = inner.value
                else:
                    targets = assigned_targets(inner.target)
                    value = inner.value
                assignment_records.append({
                    "line": int(inner.lineno),
                    "targets": targets,
                    "value_text": source_segment(text, value)[:1800] if value else "",
                    "value_roles": sorted(
                        role_of_text(source_segment(text, value) if value else "")
                    ),
                    "value_referenced_names": sorted(
                        names_referenced(value) if value else set()
                    ),
                    "value_literal_keys": sorted(dict_literal_keys(value)),
                    "value_subscript_keys": sorted(subscript_string_keys(value)) if value else [],
                })

            elif isinstance(inner, ast.Return):
                value = inner.value
                return_records.append({
                    "line": int(inner.lineno),
                    "text": source_segment(text, value)[:1800] if value else "",
                    "roles": sorted(
                        role_of_text(source_segment(text, value) if value else "")
                    ),
                    "referenced_names": sorted(
                        names_referenced(value) if value else set()
                    ),
                    "literal_keys": sorted(dict_literal_keys(value)),
                    "subscript_keys": sorted(subscript_string_keys(value)) if value else [],
                })

        body_text = source_segment(text, node)
        body_roles = sorted(role_of_text(body_text))

        function_records.append({
            "symbol": node.name,
            "start_line": int(node.lineno),
            "end_line": int(getattr(node, "end_lineno", node.lineno)),
            "parameters": parameter_names,
            "body_roles": body_roles,
            "calls": sorted(call_records, key=lambda x: x["line"]),
            "assignments": sorted(assignment_records, key=lambda x: x["line"]),
            "returns": sorted(return_records, key=lambda x: x["line"]),
            "read_keys": sorted(read_keys),
            "literal_keys": sorted(literal_keys),
            "string_literals": sorted(literals),
        })

    entrypoints.append({
        "path": rel,
        "sha256": expected_sha,
        "functions": function_records,
    })

# ---------------------------------------------------------------------
# 3. Local exact variable-flow evidence for every adjacent pair.
# ---------------------------------------------------------------------
local_flow_evidence: dict[str, list[dict[str, Any]]] = {
    f"{a}->{b}": [] for a, b in ADJACENT
}

for rec in entrypoints:
    for fn in rec["functions"]:
        calls = fn["calls"]

        for a, b in ADJACENT:
            key = f"{a}->{b}"
            upstream_calls = [c for c in calls if a in c["roles"]]
            downstream_calls = [c for c in calls if b in c["roles"]]

            for up in upstream_calls:
                up_vars = set(up["assigned_targets"])
                if not up_vars:
                    continue
                for down in downstream_calls:
                    if down["line"] <= up["line"]:
                        continue
                    refs = set(down["referenced_names"])
                    shared = sorted(up_vars & refs)
                    if shared:
                        local_flow_evidence[key].append({
                            "evidence_type": "DIRECT_LOCAL_VARIABLE_FLOW",
                            "path": rec["path"],
                            "sha256": rec["sha256"],
                            "symbol": fn["symbol"],
                            "upstream_line": up["line"],
                            "downstream_line": down["line"],
                            "shared_variables": shared,
                            "upstream_call": up["text"],
                            "downstream_call": down["text"],
                        })

# ---------------------------------------------------------------------
# 4. Return-schema -> parameter/key-consumer evidence across entrypoints.
# ---------------------------------------------------------------------
schema_handoff_evidence: dict[str, list[dict[str, Any]]] = {
    f"{a}->{b}": [] for a, b in ADJACENT
}

def semantic_keys_for_stage(stage: str) -> set[str]:
    out = set()
    for hint in SEMANTIC_HINTS[stage]:
        out.update(tokens_from_name(hint))
    return out

for a, b in ADJACENT:
    pair_key = f"{a}->{b}"
    upstream_schema_tokens = semantic_keys_for_stage(a)
    downstream_schema_tokens = semantic_keys_for_stage(b)

    upstream_records = []
    downstream_records = []

    for rec in entrypoints:
        for fn in rec["functions"]:
            if a in fn["body_roles"]:
                produced_names = set()
                produced_keys = set(fn["literal_keys"])
                for call in fn["calls"]:
                    if a in call["roles"]:
                        produced_names.update(
                            normalize_name(x) for x in call["assigned_targets"]
                        )
                        produced_keys.update(call["literal_keys"])
                for ret in fn["returns"]:
                    produced_names.update(
                        normalize_name(x) for x in ret["referenced_names"]
                    )
                    produced_keys.update(ret["literal_keys"])
                    produced_keys.update(ret["subscript_keys"])

                upstream_records.append({
                    "path": rec["path"],
                    "sha256": rec["sha256"],
                    "symbol": fn["symbol"],
                    "produced_names": sorted(x for x in produced_names if x),
                    "produced_keys": sorted(x for x in produced_keys if x),
                })

            if b in fn["body_roles"]:
                consumed_names = set(
                    normalize_name(x) for x in fn["parameters"]
                )
                consumed_keys = set(fn["read_keys"])
                for call in fn["calls"]:
                    if b in call["roles"]:
                        consumed_names.update(
                            normalize_name(x) for x in call["referenced_names"]
                        )
                        consumed_keys.update(call["subscript_keys"])
                        consumed_keys.update(call["literal_keys"])

                downstream_records.append({
                    "path": rec["path"],
                    "sha256": rec["sha256"],
                    "symbol": fn["symbol"],
                    "consumed_names": sorted(x for x in consumed_names if x),
                    "consumed_keys": sorted(x for x in consumed_keys if x),
                })

    for up in upstream_records:
        up_tokens = set(up["produced_names"]) | set(up["produced_keys"])
        for down in downstream_records:
            down_tokens = (
                set(down["consumed_names"])
                | set(down["consumed_keys"])
            )

            exact_shared = sorted(up_tokens & down_tokens)
            if exact_shared:
                schema_handoff_evidence[pair_key].append({
                    "evidence_type": "EXACT_SCHEMA_OR_NAME_HANDOFF",
                    "upstream_path": up["path"],
                    "upstream_sha256": up["sha256"],
                    "upstream_symbol": up["symbol"],
                    "downstream_path": down["path"],
                    "downstream_sha256": down["sha256"],
                    "downstream_symbol": down["symbol"],
                    "shared_tokens": exact_shared,
                })
                continue

            # Strong semantic overlap: both sides must contain a stage-relevant
            # semantic token in normalized names/keys. This is supporting
            # evidence, not sufficient alone for "PROVEN".
            up_sem = {
                token
                for token in up_tokens
                if any(h in token for h in upstream_schema_tokens)
                or any(h in token for h in downstream_schema_tokens)
            }
            down_sem = {
                token
                for token in down_tokens
                if any(h in token for h in upstream_schema_tokens)
                or any(h in token for h in downstream_schema_tokens)
            }

            shared_roots = []
            for u in up_sem:
                for d in down_sem:
                    u_parts = set(u.split("_"))
                    d_parts = set(d.split("_"))
                    roots = sorted(
                        p for p in (u_parts & d_parts)
                        if len(p) >= 4
                    )
                    if roots:
                        shared_roots.append({
                            "upstream_token": u,
                            "downstream_token": d,
                            "shared_roots": roots,
                        })

            if shared_roots:
                schema_handoff_evidence[pair_key].append({
                    "evidence_type": "SEMANTIC_NAME_HANDOFF_SUPPORT",
                    "upstream_path": up["path"],
                    "upstream_symbol": up["symbol"],
                    "downstream_path": down["path"],
                    "downstream_symbol": down["symbol"],
                    "shared_roots": shared_roots[:20],
                })

# ---------------------------------------------------------------------
# 5. Same-function ordered call evidence even without direct variable reuse.
# ---------------------------------------------------------------------
ordered_call_evidence: dict[str, list[dict[str, Any]]] = {
    f"{a}->{b}": [] for a, b in ADJACENT
}

for rec in entrypoints:
    for fn in rec["functions"]:
        calls = fn["calls"]
        for a, b in ADJACENT:
            key = f"{a}->{b}"
            ups = [c for c in calls if a in c["roles"]]
            downs = [c for c in calls if b in c["roles"]]
            for up in ups:
                for down in downs:
                    if down["line"] > up["line"]:
                        ordered_call_evidence[key].append({
                            "evidence_type": "SAME_FUNCTION_ORDERED_CALLS",
                            "path": rec["path"],
                            "sha256": rec["sha256"],
                            "symbol": fn["symbol"],
                            "upstream_line": up["line"],
                            "downstream_line": down["line"],
                            "upstream_call": up["text"],
                            "downstream_call": down["text"],
                        })

# ---------------------------------------------------------------------
# 6. Classify each gap conservatively.
# ---------------------------------------------------------------------
pair_results = {}
for a, b in ADJACENT:
    key = f"{a}->{b}"
    direct = local_flow_evidence[key]
    schema = [
        e for e in schema_handoff_evidence[key]
        if e["evidence_type"] == "EXACT_SCHEMA_OR_NAME_HANDOFF"
    ]
    semantic_support = [
        e for e in schema_handoff_evidence[key]
        if e["evidence_type"] == "SEMANTIC_NAME_HANDOFF_SUPPORT"
    ]
    ordered = ordered_call_evidence[key]

    if direct:
        status = "PROVEN_DIRECT_LOCAL_VARIABLE_FLOW"
        proven = True
    elif schema and ordered:
        status = "PROVEN_ORDERED_CALL_PLUS_EXACT_SCHEMA_HANDOFF"
        proven = True
    elif schema:
        status = "PARTIAL_EXACT_SCHEMA_HANDOFF_ORDER_UNPROVEN"
        proven = False
    elif ordered:
        status = "PARTIAL_ORDERED_CALLS_DATA_OBJECT_HANDOFF_UNPROVEN"
        proven = False
    elif semantic_support:
        status = "SUPPORTING_SEMANTIC_HANDOFF_ONLY"
        proven = False
    else:
        status = "UNRESOLVED"
        proven = False

    pair_results[key] = {
        "status": status,
        "proven": proven,
        "direct_local_flow_count": len(direct),
        "exact_schema_handoff_count": len(schema),
        "ordered_call_count": len(ordered),
        "semantic_support_count": len(semantic_support),
    }

all_pairs_proven = all(
    result["proven"]
    for result in pair_results.values()
)
unresolved_pairs = [
    key for key, result in pair_results.items()
    if not result["proven"]
]

# ---------------------------------------------------------------------
# 7. Decision.
# ---------------------------------------------------------------------
if all_pairs_proven:
    classification = (
        "ALL_TERMINAL_SUBCHAIN_ADJACENT_DATAFLOWS_PROVEN_BY_EXACT_AST_"
        "VARIABLE_OR_SCHEMA_HANDOFF_READY_TO_FREEZE_ORDER_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R8_FREEZE_EXACT_TERMINAL_SUBCHAIN_"
        "PREEXECUTION_AUTHORITY"
    )
elif len(unresolved_pairs) <= 2:
    classification = (
        "MOST_TERMINAL_SUBCHAIN_ADJACENT_DATAFLOWS_PROVEN_REMAINING_GAPS_"
        "ARE_FOCUSED_READY_FOR_TARGETED_SOURCE_CONTRACT_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R8_AUDIT_REMAINING_TERMINAL_DATAFLOW_GAPS"
    )
else:
    classification = (
        "TERMINAL_SUBCHAIN_ADJACENT_DATAFLOW_REMAINS_STAGEWISE_AND_"
        "INSUFFICIENTLY_EXPLICIT_REQUIRES_MINIMAL_TERMINAL_ORDER_AND_"
        "HANDOFF_AUTHORITY_ENGINEERING_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R8_AUDIT_MINIMAL_TERMINAL_ORDER_AND_"
        "HANDOFF_AUTHORITY_ENGINEERING_BOUNDARY"
    )

# ---------------------------------------------------------------------
# 8. Reports.
# ---------------------------------------------------------------------
EXCERPTS.write_text(
    "######## PAIR RESULTS ########\n"
    + json.dumps(pair_results, indent=2, sort_keys=True)
    + "\n\n######## DIRECT LOCAL FLOW ########\n"
    + json.dumps(local_flow_evidence, indent=2, sort_keys=True)
    + "\n\n######## SCHEMA HANDOFF ########\n"
    + json.dumps(schema_handoff_evidence, indent=2, sort_keys=True)
    + "\n\n######## ORDERED CALL EVIDENCE ########\n"
    + json.dumps(ordered_call_evidence, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R7",
    "status": "PASS",
    "classification": classification,
    "plan_artifact_sha256": plan_sha,
    "pair_results": pair_results,
    "all_adjacent_dataflows_proven": all_pairs_proven,
    "unresolved_pairs": unresolved_pairs,
    "local_flow_evidence": local_flow_evidence,
    "schema_handoff_evidence": schema_handoff_evidence,
    "ordered_call_evidence": ordered_call_evidence,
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
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"PLAN_ARTIFACT_SHA256={plan_sha}",
        f"ALL_ADJACENT_DATAFLOWS_PROVEN={'true' if all_pairs_proven else 'false'}",
        "PAIR_RESULTS="
        + json.dumps(pair_results, sort_keys=True, separators=(",", ":")),
        "UNRESOLVED_PAIRS="
        + json.dumps(unresolved_pairs, separators=(",", ":")),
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
  echo "===== R8C13_R7 FAILURE ====="
  tail -220 "$LOG"
  fail "$rc" "TERMINAL_SUBCHAIN_ADJACENT_DATAFLOW_GAP_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PLAN_ARTIFACT_SHA256|ALL_ADJACENT_DATAFLOWS_PROVEN|PAIR_RESULTS|UNRESOLVED_PAIRS|EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
