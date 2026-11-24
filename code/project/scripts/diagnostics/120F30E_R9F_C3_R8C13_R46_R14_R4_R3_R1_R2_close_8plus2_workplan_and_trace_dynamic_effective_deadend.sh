#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_close_workplan_and_trace_dynamic_effective_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
DETAILS="$OUT/r46_r14_r4_r3_r1_r2_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  local pattern="$1"
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$pattern" -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
}

LATEST_R1R1="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1_validate_exact_action_space_binding_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_REPAIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1_patch_continuation_restore_binding_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

[ -n "${LATEST_R1R1:-}" ] && [ -d "$LATEST_R1R1" ] \
  || fail 2 "R46_R14_R4_R3_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_REPAIR:-}" ] && [ -d "$LATEST_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R1R1_REPORT="$LATEST_R1R1/r46_r14_r4_r3_r1_exact_action_binding.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

for f in "$R1R1_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
         "$PERSIST_REPORT" "$EXECUTOR" "$RESUMABLE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R1R1_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
  "$PERSIST_REPORT" "$EXECUTOR" "$RESUMABLE" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R1R1_REPORT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[3]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[4]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()
RESUMABLE=pathlib.Path(sys.argv[7]).resolve()

FALLBACK="INHERITED_TERMINAL_FALLBACK"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def parent_map(tree):
    parents={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            parents[child]=parent
    return parents

def enclosing_function(node,parents):
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_ifs(node,parents,source):
    rows=[]
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,ast.If):
            rows.append({
                "line":cur.lineno,
                "test":src(source,cur.test),
            })
    return rows

def get_function(tree,name):
    return next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==name
        ),
        None,
    )

def all_dicts(value:Any,path=""):
    if isinstance(value,dict):
        yield path or "<root>",value
        for key,child in value.items():
            if isinstance(child,(dict,list)):
                yield from all_dicts(
                    child,
                    f"{path}.{key}" if path else str(key),
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                yield from all_dicts(child,f"{path}[{idx}]")

def root_rows(document:dict,root_id:str):
    return [
        {"path":path,"document":row}
        for path,row in all_dicts(document)
        if str(row.get("root_id"))==root_id
    ]

def choose_unique_root_row(rows):
    if not rows:
        return None
    # Prefer task-like rows carrying root_id plus task/context identifiers.
    scored=[]
    for item in rows:
        row=item["document"]
        score=0
        for key in (
            "task_id","context_id","root_id","initial_sequence",
            "sequence","simulations_per_root","remaining_budget",
        ):
            if key in row:
                score+=10
        score += min(len(row),100)*0.01
        scored.append((score,item))
    scored.sort(key=lambda x:(-x[0],x[1]["path"]))
    top=scored[0][0]
    best=[item for score,item in scored if score==top]
    return best[0] if len(best)==1 else None

def assignments(fn,source,var_name):
    rows=[]
    for node in ast.walk(fn):
        if isinstance(node,ast.Assign):
            for target in node.targets:
                if isinstance(target,ast.Name) and target.id==var_name:
                    rows.append({
                        "line":node.lineno,
                        "value":src(source,node.value),
                        "statement":src(source,node),
                        "conditions":[],
                    })
        elif isinstance(node,ast.AnnAssign):
            if isinstance(node.target,ast.Name) and node.target.id==var_name:
                rows.append({
                    "line":node.lineno,
                    "value":None if node.value is None else src(source,node.value),
                    "statement":src(source,node),
                    "conditions":[],
                })
    return sorted(rows,key=lambda x:x["line"])

def returns(fn,source):
    rows=[]
    for node in ast.walk(fn):
        if isinstance(node,ast.Return):
            rows.append({
                "line":node.lineno,
                "value":None if node.value is None else src(source,node.value),
                "statement":src(source,node),
            })
    return sorted(rows,key=lambda x:x["line"])

def call_rows(fn,source,parents,needle_re):
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,ast.Call):
            continue
        text=src(source,node)
        if not needle_re.search(text):
            continue
        rows.append({
            "line":node.lineno,
            "source":text,
            "conditions":enclosing_ifs(node,parents,source),
        })
    return sorted(rows,key=lambda x:x["line"])

def if_rows(fn,source,needle_re):
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,ast.If):
            continue
        test=src(source,node.test)
        if not needle_re.search(test):
            continue
        rows.append({
            "line":node.lineno,
            "test":test,
            "body":"\n".join(src(source,x) for x in node.body[:12])[:16000],
            "else":"\n".join(src(source,x) for x in node.orelse[:12])[:16000],
        })
    return sorted(rows,key=lambda x:x["line"])

def assignment_to_attr(fn,source,target_text):
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,ast.Assign):
            continue
        for target in node.targets:
            if src(source,target)==target_text:
                rows.append({
                    "line":node.lineno,
                    "statement":src(source,node),
                })
    return sorted(rows,key=lambda x:x["line"])

r1r1=obj(R1R1_REPORT)
runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
persist=obj(PERSIST_REPORT)

dead_roots=set(r1r1.get("dead_root_ids") or [])
working_roots=set(r1r1.get("working_root_ids") or [])
all_roots=dead_roots|working_roots
if len(dead_roots)!=4 or len(working_roots)!=6 or len(all_roots)!=10:
    raise RuntimeError("dead/working root partition differs")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root state is incomplete")

# ---------------------------------------------------------------
# Close the 8+2 workplan authority exactly.
# ---------------------------------------------------------------
inventory=runtime.get("artifact_inventory") or {}
primary_row=inventory.get("search_workplan")
historical_row=inventory.get("historical_task_workplan")
if not isinstance(primary_row,dict) or not isinstance(
    primary_row.get("path"),str
):
    raise RuntimeError("primary search workplan artifact missing")
if not isinstance(historical_row,dict) or not isinstance(
    historical_row.get("path"),str
):
    raise RuntimeError("historical task workplan artifact missing")

primary_path=pathlib.Path(primary_row["path"]).resolve()
historical_path=pathlib.Path(historical_row["path"]).resolve()
for label,path,row in (
    ("primary",primary_path,primary_row),
    ("historical",historical_path,historical_row),
):
    if not path.exists():
        raise RuntimeError(f"{label} workplan missing: {path}")
    if sha(path)!=str(row["sha256"]):
        raise RuntimeError(f"{label} workplan SHA changed")

primary=obj(primary_path)
historical=obj(historical_path)

historical_roots={
    str(x) for x in repair.get("historical_root_ids",[])
}
primary_roots={
    str(x) for x in repair.get("primary_root_ids",[])
}
if len(historical_roots)!=2 or len(primary_roots)!=8:
    raise RuntimeError(
        f"repair root partition differs: "
        f"historical={len(historical_roots)} primary={len(primary_roots)}"
    )
if historical_roots|primary_roots != all_roots:
    raise RuntimeError("repair root partition differs from current 10 roots")

workplan_bindings={}
binding_errors={}
for root in sorted(all_roots):
    source_doc=historical if root in historical_roots else primary
    source_name="HISTORICAL" if root in historical_roots else "PRIMARY"
    rows=root_rows(source_doc,root)
    selected=choose_unique_root_row(rows)
    if selected is None:
        binding_errors[root]={
            "authority":source_name,
            "candidate_count":len(rows),
            "candidate_paths":[x["path"] for x in rows[:20]],
        }
        continue
    workplan_bindings[root]={
        "authority":source_name,
        "path":selected["path"],
        "document":selected["document"],
    }

workplan_binding_exact=(
    len(workplan_bindings)==10
    and not binding_errors
)

# Reconfirm static action counts from exact packing-feature binding already
# proven in R1R1. These values are not zero on dead roots.
supported={
    root:int(value)
    for root,value in (r1r1.get("supported_action_counts") or {}).items()
    if isinstance(value,int) and not isinstance(value,bool)
}
mask_true={
    root:int(value)
    for root,value in (
        r1r1.get("packing_action_mask_true_counts") or {}
    ).items()
    if isinstance(value,int) and not isinstance(value,bool)
}
static_counts_complete=(
    set(supported)==all_roots and set(mask_true)==all_roots
)
dead_static_positive=(
    static_counts_complete
    and all(supported[root]>0 and mask_true[root]>0 for root in dead_roots)
)
working_static_positive=(
    static_counts_complete
    and all(supported[root]>0 and mask_true[root]>0 for root in working_roots)
)
static_zero_action_cause_rejected=(
    dead_static_positive and working_static_positive
)

# ---------------------------------------------------------------
# Trace exact dynamic encode -> sample None -> expanded -> fallback chain.
# ---------------------------------------------------------------
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
exe_parents=parent_map(exe_tree)
encode_fn=get_function(exe_tree,"encode")
expand_fn=get_function(exe_tree,"expand")
if encode_fn is None or expand_fn is None:
    raise RuntimeError("executor encode()/expand() not resolved")

state_action_assign=assignments(
    encode_fn,exe_source,"state_action"
)
proposal_mask_assign=assignments(
    encode_fn,exe_source,"proposal_action_mask"
)
effective_assign=assignments(
    encode_fn,exe_source,"effective"
)
effective_ifs=if_rows(
    encode_fn,exe_source,re.compile(r"\beffective\b")
)
encode_returns=returns(encode_fn,exe_source)

# Does the effective-empty guard lead to Return None?
effective_empty_returns_none=False
effective_guard_return_rows=[]
for node in ast.walk(encode_fn):
    if not isinstance(node,ast.If):
        continue
    test=src(exe_source,node.test)
    if "effective" not in test:
        continue
    body_returns=[
        child for child in ast.walk(node)
        if isinstance(child,ast.Return)
    ]
    for ret in body_returns:
        value=None if ret.value is None else src(exe_source,ret.value)
        effective_guard_return_rows.append({
            "if_line":node.lineno,
            "test":test,
            "return_line":ret.lineno,
            "return_value":value,
        })
        if ret.value is None or (
            isinstance(ret.value,ast.Constant)
            and ret.value.value is None
        ):
            effective_empty_returns_none=True

# Expand branch details.
expand_ifs=if_rows(
    expand_fn,exe_source,
    re.compile(r"(expanded|child|action|mask|remaining_budget)",re.I),
)
expand_calls=call_rows(
    expand_fn,exe_source,exe_parents,
    re.compile(r"(child|action|node|mask|argmax|topk|sort)",re.I),
)

res_source=RESUMABLE.read_text(encoding="utf-8",errors="ignore")
res_tree=ast.parse(res_source)
res_parents=parent_map(res_tree)
search_fn=get_function(res_tree,"execute_resumable_search_wave")
if search_fn is None:
    raise RuntimeError("execute_resumable_search_wave() not resolved")

sample_assign=assignments(
    search_fn,res_source,"sample"
)
sample_none_ifs=if_rows(
    search_fn,res_source,
    re.compile(r"\bsample\s+is\s+None\b")
)
leaf_expanded_assign=assignment_to_attr(
    search_fn,res_source,"leaf.expanded"
)
fallback_ifs=if_rows(
    search_fn,res_source,
    re.compile(r"leaf\.expanded.*leaf\.children|leaf\.children.*leaf\.expanded")
)
fallback_calls=call_rows(
    search_fn,res_source,res_parents,
    re.compile(FALLBACK)
)
search_calls=call_rows(
    search_fn,res_source,res_parents,
    re.compile(r"(encode|expand|select_leaf|backup|root_policy_transform)",re.I)
)

sample_none_marks_expanded=False
for row in sample_none_ifs:
    if "leaf.expanded = True" in row["body"]:
        sample_none_marks_expanded=True

fallback_branch_before_inference=False
line_sample_none=min(
    (row["line"] for row in sample_none_ifs),
    default=10**9,
)
line_fallback=min(
    (row["line"] for row in fallback_ifs),
    default=10**9,
)
line_expand_call=min(
    (
        row["line"] for row in search_calls
        if ".expand(" in row["source"]
    ),
    default=10**9,
)
# The fallback branch is encountered on subsequent simulations before a new
# encode/expand attempt when leaf is already expanded and childless.
fallback_branch_before_expand=(
    line_fallback < line_expand_call
)

dynamic_deadend_chain_proven=(
    bool(state_action_assign)
    and bool(proposal_mask_assign)
    and any(
        "state_action" in row["value"]
        and "proposal_action_mask" in row["value"]
        for row in effective_assign
    )
    and effective_empty_returns_none
    and sample_none_marks_expanded
    and bool(fallback_ifs)
    and bool(fallback_calls)
    and fallback_branch_before_expand
)

# Workplan fields for concise root-level lineage report.
workplan_summary={}
for root,binding in sorted(workplan_bindings.items()):
    doc=binding["document"]
    workplan_summary[root]={
        "authority":binding["authority"],
        "path":binding["path"],
        "task_id":doc.get("task_id"),
        "context_id":doc.get("context_id"),
        "root_id":doc.get("root_id"),
    }

if not workplan_binding_exact:
    classification=(
        "WORKPLAN_8_PLUS_2_AUTHORITY_STILL_NOT_EXACT"
    )
    next_action=(
        "R46_R14_R4_R3_R1_R3_TRACE_WORKPLAN_ROOT_BINDING_ONLY"
    )
elif not static_zero_action_cause_rejected:
    classification=(
        "STATIC_ACTION_SPACE_ZERO_CAUSE_NOT_FULLY_REJECTED"
    )
    next_action=(
        "R46_R14_R4_R3_R1_R3_AUDIT_STATIC_ACTION_COUNTS"
    )
elif dynamic_deadend_chain_proven:
    classification=(
        "STATIC_ACTIONS_POSITIVE_DYNAMIC_EFFECTIVE_EMPTY_TO_"
        "PERMANENT_CHILDLESS_EXPANDED_FALLBACK_CHAIN_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_R2_REPLAY_EXACT_DEAD_ROOT_DYNAMIC_STATE_ACTION_"
        "PROPOSAL_MASK_AND_EFFECTIVE_INTERSECTION_READ_ONLY"
    )
else:
    classification=(
        "STATIC_ACTIONS_POSITIVE_BUT_DYNAMIC_DEADEND_CALL_CHAIN_"
        "NOT_FULLY_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_R1_R3_TRACE_SAMPLE_PRODUCER_AND_ENCODE_RETURN"
    )

checks={
    "repair_primary_root_count_8":
        len(primary_roots)==8,
    "repair_historical_root_count_2":
        len(historical_roots)==2,
    "workplan_8_plus_2_binding_exact":
        workplan_binding_exact,
    "static_action_counts_complete_10_roots":
        static_counts_complete,
    "all_dead_roots_static_actions_positive":
        dead_static_positive,
    "all_working_roots_static_actions_positive":
        working_static_positive,
    "static_zero_action_cause_rejected":
        static_zero_action_cause_rejected,
    "encode_state_action_assignment_found":
        bool(state_action_assign),
    "encode_proposal_action_mask_assignment_found":
        bool(proposal_mask_assign),
    "encode_effective_intersection_found":
        any(
            "state_action" in row["value"]
            and "proposal_action_mask" in row["value"]
            for row in effective_assign
        ),
    "effective_empty_returns_none":
        effective_empty_returns_none,
    "sample_none_marks_leaf_expanded_true":
        sample_none_marks_expanded,
    "childless_expanded_fallback_branch_found":
        bool(fallback_ifs),
    "fallback_backup_call_found":
        bool(fallback_calls),
    "fallback_branch_precedes_expand_call":
        fallback_branch_before_expand,
    "dynamic_deadend_chain_proven":
        dynamic_deadend_chain_proven,
}

report={
    "contract":"r46-r14-r4-r3-r1-r2-workplan-and-dynamic-deadend-audit-v1",
    "audit_mode":"READ_ONLY_8_PLUS_2_WORKPLAN_AND_DYNAMIC_ENCODE_DEADEND_TRACE",
    "classification":classification,
    "next_action":next_action,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "primary_workplan_path":str(primary_path),
    "primary_workplan_sha256":sha(primary_path),
    "historical_workplan_path":str(historical_path),
    "historical_workplan_sha256":sha(historical_path),
    "primary_root_ids":sorted(primary_roots),
    "historical_root_ids":sorted(historical_roots),
    "workplan_bindings":workplan_summary,
    "workplan_binding_errors":binding_errors,
    "supported_action_counts":supported,
    "packing_action_mask_true_counts":mask_true,
    "checks":checks,
    "executor_path":str(EXECUTOR),
    "executor_sha256":sha(EXECUTOR),
    "encode_line":encode_fn.lineno,
    "state_action_assignments":state_action_assign,
    "proposal_action_mask_assignments":proposal_mask_assign,
    "effective_assignments":effective_assign,
    "effective_if_rows":effective_ifs,
    "effective_guard_return_rows":effective_guard_return_rows,
    "encode_returns":encode_returns,
    "expand_line":expand_fn.lineno,
    "expand_if_rows":expand_ifs,
    "expand_calls":expand_calls[:200],
    "resumable_path":str(RESUMABLE),
    "resumable_sha256":sha(RESUMABLE),
    "sample_assignments":sample_assign,
    "sample_none_if_rows":sample_none_ifs,
    "leaf_expanded_assignments":leaf_expanded_assign,
    "fallback_if_rows":fallback_ifs,
    "fallback_calls":fallback_calls,
    "search_calls":search_calls,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print(
    "WORKPLAN_BINDING_COUNT="
    +str(len(d["workplan_bindings"]))
)
print(
    "PRIMARY_WORKPLAN_ROOT_COUNT="
    +str(len(d["primary_root_ids"]))
)
print(
    "HISTORICAL_WORKPLAN_ROOT_COUNT="
    +str(len(d["historical_root_ids"]))
)
print(
    "DEAD_SUPPORTED_ACTIONS="
    +json.dumps(
        [
            d["supported_action_counts"][root]
            for root in d["dead_root_ids"]
        ]
    )
)
print(
    "WORKING_SUPPORTED_ACTIONS="
    +json.dumps(
        [
            d["supported_action_counts"][root]
            for root in d["working_root_ids"]
        ]
    )
)
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["state_action_assignments"]:
    print(
        "STATE_ACTION_ASSIGN "
        f"line={row['line']} "
        f"value={row['value'].replace(chr(10),' ')[:1800]}"
    )
for row in d["proposal_action_mask_assignments"]:
    print(
        "PROPOSAL_MASK_ASSIGN "
        f"line={row['line']} "
        f"value={row['value'].replace(chr(10),' ')[:1800]}"
    )
for row in d["effective_assignments"]:
    print(
        "EFFECTIVE_ASSIGN "
        f"line={row['line']} "
        f"value={row['value'].replace(chr(10),' ')[:1800]}"
    )
for row in d["effective_guard_return_rows"]:
    print(
        "EFFECTIVE_GUARD_RETURN "
        f"if_line={row['if_line']} "
        f"test={row['test'].replace(chr(10),' ')[:1800]} "
        f"return_line={row['return_line']} "
        f"return_value={row['return_value']}"
    )
for row in d["sample_none_if_rows"]:
    print(
        "SAMPLE_NONE_BRANCH "
        f"line={row['line']} "
        f"test={row['test']} "
        f"body={row['body'].replace(chr(10),' ')[:2200]}"
    )
for row in d["fallback_if_rows"]:
    print(
        "FALLBACK_BRANCH "
        f"line={row['line']} "
        f"test={row['test']} "
        f"body={row['body'].replace(chr(10),' ')[:2200]}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R1_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_8_PLUS_2_WORKPLAN_AND_DYNAMIC_ENCODE_DEADEND_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|WORKPLAN_BINDING_COUNT|PRIMARY_WORKPLAN_ROOT_COUNT|HISTORICAL_WORKPLAN_ROOT_COUNT|DEAD_SUPPORTED_ACTIONS|WORKING_SUPPORTED_ACTIONS|CHECK |STATE_ACTION_ASSIGN |PROPOSAL_MASK_ASSIGN |EFFECTIVE_ASSIGN |EFFECTIVE_GUARD_RETURN |SAMPLE_NONE_BRANCH |FALLBACK_BRANCH )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    STATIC_ACTIONS_POSITIVE_DYNAMIC_EFFECTIVE_EMPTY_TO_PERMANENT_CHILDLESS_EXPANDED_FALLBACK_CHAIN_PROVEN)
      echo "R46_R14_STATIC_ACTION_SPACE_ROOT_CAUSE_REJECTED=true"
      echo "R46_R14_DYNAMIC_DEADEND_CHAIN_PROVEN=true"
      echo "NEXT=R46_R14_R4_R3_R2_REPLAY_EXACT_DEAD_ROOT_DYNAMIC_STATE_ACTION_PROPOSAL_MASK_AND_EFFECTIVE_INTERSECTION_READ_ONLY"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_STATUS=PASS"
      ;;
    WORKPLAN_8_PLUS_2_AUTHORITY_STILL_NOT_EXACT)
      echo "R46_R14_WORKPLAN_AUTHORITY_READY=false"
      echo "NEXT=R46_R14_R4_R3_R1_R3_TRACE_WORKPLAN_ROOT_BINDING_ONLY"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_STATUS=FAIL_BINDING"
      ;;
    *)
      echo "R46_R14_DYNAMIC_DEADEND_CHAIN_PROVEN=PARTIAL"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
