#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R3
# Read-only forensic audit of the R10_R2 expansion probe.
#
# Purpose:
#   R10_R2 established:
#     packing-mask support = 4 actions/root (median)
#     provider evaluate calls = 17 across 10 roots
#     feasible returns = 15
#     children created = 15
#
# This stage determines exactly where the missing proposals disappear:
#   - before provider.evaluate()
#   - inside provider feasibility
#   - after provider returns feasible
#
# It also prints/records the exact PackingPUCTTree.expand() control-flow guards
# with line numbers so the next source change is targeted rather than guessed.
#
# No GPU, no model inference, no provider execution, no cache writes,
# no tree/ledger mutation, no terminal evaluation, no backup/replay/training.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R3_audit_expand_control_flow.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"

    local r10r2_report="$log_root/120F28_R10_R2_root_expand_boundary.json"
    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local ondemand="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local persistent_provider="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"

    local log="$log_root/120F28_R10_R3_expand_control_flow.log"
    local report="$log_root/120F28_R10_R3_expand_control_flow.json"
    local summary="$log_root/120F28_R10_R3_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" \
        "$r10r2_report" "$packing_executor" "$ondemand" "$persistent_provider"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >>"$log"
            preflight_rc=1
        fi
    done

    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>>"$log" | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >>"$log"
            preflight_rc=1
        fi
    done <<EOF
$wave2|$wave2_sha
$f27_commit|$f27_commit_sha
$ledger|$ledger_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R3_STATUS=FAIL"
            echo "REASON=CONTROL_FLOW_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$r10r2_report" "$packing_executor" "$ondemand" \
        "$persistent_provider" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import hashlib
import inspect
import json
import sys
import textwrap
from pathlib import Path

import foldbindrl.mcts.packing_puct_executor as ppe

(
    r10r2_report_s, packing_executor_s, ondemand_s,
    persistent_provider_s, checkpoint_sha, report_s,
) = sys.argv[1:]

r10r2_p = Path(r10r2_report_s)
packing_executor_p = Path(packing_executor_s)
ondemand_p = Path(ondemand_s)
persistent_provider_p = Path(persistent_provider_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except Exception:
        return "<source unavailable>"


r10 = load(r10r2_p)
if r10.get("status") != "PASS":
    raise SystemExit("F28_R10_R3_R10_R2_NOT_PASS")
if r10.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R3_CHECKPOINT_DIFFERS")

# Find exact tree class and expand source.
tree_classes = [
    obj for obj in vars(ppe).values()
    if inspect.isclass(obj)
    and hasattr(obj, "expand")
    and hasattr(obj, "select_leaf")
]
if not tree_classes:
    raise SystemExit("F28_R10_R3_TREE_CLASS_NOT_FOUND")
tree_type = tree_classes[0]
expand_source = safe_source(tree_type.expand)
if expand_source == "<source unavailable>":
    raise SystemExit("F28_R10_R3_EXPAND_SOURCE_UNAVAILABLE")

dedented = textwrap.dedent(expand_source)
expand_tree = ast.parse(dedented)
source_lines = dedented.splitlines()

# Locate provider evaluate line(s), child write line(s), break/continue, and all if guards.
provider_lines = []
child_write_lines = []
break_lines = []
continue_lines = []
if_guards = []

for node in ast.walk(expand_tree):
    if isinstance(node, ast.Call):
        try:
            text = ast.unparse(node)
        except Exception:
            text = ""
        if ".evaluate(" in text or "evaluate(" in text:
            provider_lines.append({
                "lineno": node.lineno,
                "source": text,
            })
    elif isinstance(node, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
        try:
            text = ast.unparse(node)
        except Exception:
            text = ""
        if "children" in text:
            child_write_lines.append({
                "lineno": node.lineno,
                "source": text,
            })
    elif isinstance(node, ast.Break):
        break_lines.append(node.lineno)
    elif isinstance(node, ast.Continue):
        continue_lines.append(node.lineno)
    elif isinstance(node, ast.If):
        try:
            cond = ast.unparse(node.test)
        except Exception:
            cond = "<unparseable>"
        if_guards.append({
            "lineno": node.lineno,
            "condition": cond,
            "contains_break": any(
                isinstance(x, ast.Break) for x in ast.walk(node)
            ),
            "contains_continue": any(
                isinstance(x, ast.Continue) for x in ast.walk(node)
            ),
        })

provider_first_line = min(
    (x["lineno"] for x in provider_lines),
    default=None,
)
child_first_line = min(
    (x["lineno"] for x in child_write_lines),
    default=None,
)

pre_provider_continue_lines = (
    [x for x in continue_lines if x < provider_first_line]
    if provider_first_line is not None else []
)
post_provider_continue_lines = (
    [x for x in continue_lines if x > provider_first_line]
    if provider_first_line is not None else continue_lines[:]
)

pre_provider_guards = (
    [x for x in if_guards if x["lineno"] < provider_first_line]
    if provider_first_line is not None else []
)
post_provider_guards = (
    [x for x in if_guards if x["lineno"] >= provider_first_line]
    if provider_first_line is not None else if_guards[:]
)

# Exact numbered source for human review.
numbered_expand_source = "\n".join(
    f"{i:04d}: {line}"
    for i, line in enumerate(source_lines, 1)
)

# Aggregate R10_R2 evidence per root.
per_root_rows = []
total_mask_actions = 0
total_provider_calls = 0
total_feasible_calls = 0
total_infeasible_calls = 0
total_exception_calls = 0
total_children = 0
total_unattempted_actions = 0
all_children_equal_feasible = True

def classify_call(call):
    if call.get("outcome") == "EXCEPTION":
        return "EXCEPTION"
    result = call.get("result", {})
    if "feasible" in result:
        return "FEASIBLE" if bool(result["feasible"]) else "INFEASIBLE"
    if "accepted" in result:
        return "FEASIBLE" if bool(result["accepted"]) else "INFEASIBLE"
    if "valid" in result:
        return "FEASIBLE" if bool(result["valid"]) else "INFEASIBLE"
    if "success" in result:
        return "FEASIBLE" if bool(result["success"]) else "INFEASIBLE"
    return "UNKNOWN"

for row in r10.get("per_root", []):
    if row.get("outcome") != "RETURN":
        per_root_rows.append({
            "root_id": row.get("root_id"),
            "probe_outcome": row.get("outcome"),
            "exception": row.get("exception"),
        })
        continue

    mask_count = int(row.get("packing_action_count") or 0)
    calls = row.get("provider_calls", [])
    provider_count = len(calls)
    feasible = sum(classify_call(c) == "FEASIBLE" for c in calls)
    infeasible = sum(classify_call(c) == "INFEASIBLE" for c in calls)
    exceptions = sum(classify_call(c) == "EXCEPTION" for c in calls)
    unknown = sum(classify_call(c) == "UNKNOWN" for c in calls)
    children = int(row.get("children_after") or 0)
    unattempted = max(mask_count - provider_count, 0)

    total_mask_actions += mask_count
    total_provider_calls += provider_count
    total_feasible_calls += feasible
    total_infeasible_calls += infeasible
    total_exception_calls += exceptions
    total_children += children
    total_unattempted_actions += unattempted
    all_children_equal_feasible &= (children == feasible)

    per_root_rows.append({
        "root_id": row.get("root_id"),
        "task_authority": row.get("task_authority"),
        "packing_action_count": mask_count,
        "legal_action_count": row.get("legal_action_count"),
        "provider_call_count": provider_count,
        "provider_feasible_count": feasible,
        "provider_infeasible_count": infeasible,
        "provider_exception_count": exceptions,
        "provider_unknown_count": unknown,
        "children_created": children,
        "unattempted_masked_action_count": unattempted,
        "children_equal_feasible_provider_returns": children == feasible,
        "provider_calls": calls,
    })

attempt_fraction = (
    total_provider_calls / total_mask_actions
    if total_mask_actions else None
)
provider_feasible_fraction = (
    total_feasible_calls / total_provider_calls
    if total_provider_calls else None
)

# Source-level hints.
break_guard_conditions = [
    x["condition"] for x in if_guards if x["contains_break"]
]
continue_guard_conditions = [
    x["condition"] for x in if_guards if x["contains_continue"]
]

branch_break_present = any(
    "maximum_branching" in cond or "children" in cond
    for cond in break_guard_conditions
)
proposal_limit_present = (
    "maximum_on_demand_proposals" in dedented
    or "proposal" in dedented.lower()
)
probability_positive_guard_present = any(
    "probab" in cond.lower()
    and any(token in cond for token in ("<= 0", "> 0", "== 0"))
    for cond in (x["condition"] for x in if_guards)
)

# Determine where loss occurs.
pre_provider_loss = total_unattempted_actions > 0
provider_loss = total_infeasible_calls > 0 or total_exception_calls > 0
post_provider_loss = not all_children_equal_feasible

if pre_provider_loss and not post_provider_loss:
    if provider_loss:
        classification = "PRIMARY_PRE_PROVIDER_PROPOSAL_LOSS_PLUS_MINOR_PACKING_REJECTION"
        next_action = "AUDIT_PROBABILITY_RANKING_AND_PRE_PROVIDER_SKIP_GUARDS"
    else:
        classification = "PRE_PROVIDER_PROPOSAL_LOSS_CONFIRMED"
        next_action = "AUDIT_PROBABILITY_RANKING_AND_PRE_PROVIDER_SKIP_GUARDS"
elif not pre_provider_loss and provider_loss and not post_provider_loss:
    classification = "PACKING_PROVIDER_REJECTION_IS_PRIMARY_BRANCHING_BOTTLENECK"
    next_action = "AUDIT_ON_DEMAND_PACKING_REJECTION_REASONS"
elif post_provider_loss:
    classification = "FEASIBLE_PROVIDER_RESULTS_LOST_AFTER_PROVIDER_RETURN"
    next_action = "REPAIR_POST_PROVIDER_CHILD_CREATION_CONTROL_FLOW"
else:
    classification = "NO_EXPANSION_LOSS_DETECTED_IN_R10_R2_ACCOUNTING"
    next_action = "AUDIT_PRODUCTION_POLICY_PROBABILITY_SUPPORT"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "r10_r2_classification": r10.get("classification"),
    "total_masked_packing_actions": total_mask_actions,
    "total_provider_calls": total_provider_calls,
    "total_unattempted_masked_actions": total_unattempted_actions,
    "provider_attempt_fraction": attempt_fraction,
    "total_provider_feasible_returns": total_feasible_calls,
    "total_provider_infeasible_returns": total_infeasible_calls,
    "total_provider_exception_returns": total_exception_calls,
    "provider_feasible_fraction": provider_feasible_fraction,
    "total_children_created": total_children,
    "all_children_equal_feasible_provider_returns":
        all_children_equal_feasible,
    "pre_provider_loss_present": pre_provider_loss,
    "provider_rejection_present": provider_loss,
    "post_provider_loss_present": post_provider_loss,
    "provider_evaluate_lines": provider_lines,
    "child_write_lines": child_write_lines,
    "break_lines": break_lines,
    "continue_lines": continue_lines,
    "pre_provider_continue_lines": pre_provider_continue_lines,
    "post_provider_continue_lines": post_provider_continue_lines,
    "pre_provider_guards": pre_provider_guards,
    "post_provider_guards": post_provider_guards,
    "break_guard_conditions": break_guard_conditions,
    "continue_guard_conditions": continue_guard_conditions,
    "branch_break_present": branch_break_present,
    "proposal_limit_present": proposal_limit_present,
    "probability_positive_guard_present":
        probability_positive_guard_present,
    "classification": classification,
    "next_action": next_action,
    "per_root": per_root_rows,
    "numbered_expand_source": numbered_expand_source,
    "source_sha256": {
        "packing_puct_executor":
            hashlib.sha256(packing_executor_p.read_bytes()).hexdigest(),
        "on_demand_rotamer_packing":
            hashlib.sha256(ondemand_p.read_bytes()).hexdigest(),
        "persistent_on_demand_packing_cache":
            hashlib.sha256(persistent_provider_p.read_bytes()).hexdigest(),
    },
    "gpu_used": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R3_AUDIT=PASS")
print("TOTAL_MASKED_PACKING_ACTIONS=", total_mask_actions)
print("TOTAL_PROVIDER_CALLS=", total_provider_calls)
print("TOTAL_UNATTEMPTED_MASKED_ACTIONS=", total_unattempted_actions)
print("PROVIDER_ATTEMPT_FRACTION=", attempt_fraction)
print("TOTAL_PROVIDER_FEASIBLE_RETURNS=", total_feasible_calls)
print("TOTAL_PROVIDER_INFEASIBLE_RETURNS=", total_infeasible_calls)
print("TOTAL_PROVIDER_EXCEPTION_RETURNS=", total_exception_calls)
print("PROVIDER_FEASIBLE_FRACTION=", provider_feasible_fraction)
print("TOTAL_CHILDREN_CREATED=", total_children)
print(
    "ALL_CHILDREN_EQUAL_FEASIBLE_PROVIDER_RETURNS=",
    all_children_equal_feasible,
)
print("PRE_PROVIDER_LOSS_PRESENT=", pre_provider_loss)
print("PROVIDER_REJECTION_PRESENT=", provider_loss)
print("POST_PROVIDER_LOSS_PRESENT=", post_provider_loss)
print("PRE_PROVIDER_CONTINUE_LINES=", ",".join(map(str, pre_provider_continue_lines)))
print("POST_PROVIDER_CONTINUE_LINES=", ",".join(map(str, post_provider_continue_lines)))
print("BREAK_GUARD_CONDITIONS=", json.dumps(break_guard_conditions))
print("CONTINUE_GUARD_CONDITIONS=", json.dumps(continue_guard_conditions))
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R3_STATUS=FAIL"
            echo "REASON=EXPAND_CONTROL_FLOW_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action masked calls unattempted attempt feasible infeasible exceptions feasible_frac children
    local equal_feasible pre_loss provider_loss post_loss pre_cont post_cont breaks continues

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    masked="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_masked_packing_actions"])' "$report")"
    calls="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_calls"])' "$report")"
    unattempted="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_unattempted_masked_actions"])' "$report")"
    attempt="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["provider_attempt_fraction"])' "$report")"
    feasible="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_feasible_returns"])' "$report")"
    infeasible="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_infeasible_returns"])' "$report")"
    exceptions="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_exception_returns"])' "$report")"
    feasible_frac="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["provider_feasible_fraction"])' "$report")"
    children="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_children_created"])' "$report")"
    equal_feasible="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["all_children_equal_feasible_provider_returns"]).lower())' "$report")"
    pre_loss="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["pre_provider_loss_present"]).lower())' "$report")"
    provider_loss="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["provider_rejection_present"]).lower())' "$report")"
    post_loss="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["post_provider_loss_present"]).lower())' "$report")"
    pre_cont="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(",".join(map(str,d["pre_provider_continue_lines"])))' "$report")"
    post_cont="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(",".join(map(str,d["post_provider_continue_lines"])))' "$report")"
    breaks="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["break_guard_conditions"],separators=(",",":")))' "$report")"
    continues="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["continue_guard_conditions"],separators=(",",":")))' "$report")"

    {
        echo "STAGE_120F28_R10_R3_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "TOTAL_MASKED_PACKING_ACTIONS=$masked"
        echo "TOTAL_PROVIDER_CALLS=$calls"
        echo "TOTAL_UNATTEMPTED_MASKED_ACTIONS=$unattempted"
        echo "PROVIDER_ATTEMPT_FRACTION=$attempt"
        echo "TOTAL_PROVIDER_FEASIBLE_RETURNS=$feasible"
        echo "TOTAL_PROVIDER_INFEASIBLE_RETURNS=$infeasible"
        echo "TOTAL_PROVIDER_EXCEPTION_RETURNS=$exceptions"
        echo "PROVIDER_FEASIBLE_FRACTION=$feasible_frac"
        echo "TOTAL_CHILDREN_CREATED=$children"
        echo "ALL_CHILDREN_EQUAL_FEASIBLE_PROVIDER_RETURNS=$equal_feasible"
        echo "PRE_PROVIDER_LOSS_PRESENT=$pre_loss"
        echo "PROVIDER_REJECTION_PRESENT=$provider_loss"
        echo "POST_PROVIDER_LOSS_PRESENT=$post_loss"
        echo "PRE_PROVIDER_CONTINUE_LINES=$pre_cont"
        echo "POST_PROVIDER_CONTINUE_LINES=$post_cont"
        echo "BREAK_GUARD_CONDITIONS=$breaks"
        echo "CONTINUE_GUARD_CONDITIONS=$continues"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
