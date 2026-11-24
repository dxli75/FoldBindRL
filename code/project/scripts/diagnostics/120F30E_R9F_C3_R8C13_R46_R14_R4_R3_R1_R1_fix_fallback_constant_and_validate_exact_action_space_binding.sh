#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_validate_exact_action_space_binding_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r1_exact_action_binding.json"
DETAILS="$OUT/r46_r14_r4_r3_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_R43="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_trace_zero_event_expansion_gate_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RUNTIME="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R43:-}" ] && [ -d "$LATEST_R43" ] \
  || fail 2 "R46_R14_R4_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R43_REPORT="$LATEST_R43/r46_r14_r4_r3_expansion_gate.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

for f in "$R43_REPORT" "$RUNTIME_REPORT" "$PERSIST_REPORT" \
         "$EXECUTOR" "$RESUMABLE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R43_REPORT" "$RUNTIME_REPORT" "$PERSIST_REPORT" \
  "$EXECUTOR" "$RESUMABLE" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R43_REPORT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[3]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[4]).resolve()
EXECUTOR=pathlib.Path(sys.argv[5]).resolve()
RESUMABLE=pathlib.Path(sys.argv[6]).resolve()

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

def recursive_key_values(value:Any,key_name:str,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if key==key_name:
                rows.append({"path":p,"value":child})
            if isinstance(child,(dict,list)):
                rows.extend(
                    recursive_key_values(child,key_name,p)
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            p=f"{path}[{idx}]"
            if isinstance(child,(dict,list)):
                rows.extend(
                    recursive_key_values(child,key_name,p)
                )
    return rows

def best_root_row(rows,required_keys):
    scored=[]
    for item in rows:
        row=item["document"]
        score=sum(10 for key in required_keys if key in row)
        score += min(len(row),100)*0.01
        scored.append((score,item))
    if not scored:
        return None,[]
    scored.sort(key=lambda x:(-x[0],x[1]["path"]))
    best_score=scored[0][0]
    best=[item for score,item in scored if score==best_score]
    if len(best)!=1:
        return None,[
            {
                "path":item["path"],
                "score":score,
                "keys":sorted(item["document"])[:120],
            }
            for score,item in scored[:20]
        ]
    return best[0],[
        {
            "path":item["path"],
            "score":score,
            "keys":sorted(item["document"])[:120],
        }
        for score,item in scored[:20]
    ]

def shape(value:Any):
    if isinstance(value,list):
        if not value:
            return [0]
        child_shapes=[shape(x) for x in value[:20]]
        first=child_shapes[0]
        if all(x==first for x in child_shapes):
            return [len(value)]+(
                first if isinstance(first,list) else []
            )
        return [len(value),"?"]
    return []

def bool_stats(value:Any):
    total=0
    true=0
    false=0
    def rec(x):
        nonlocal total,true,false
        if isinstance(x,bool):
            total+=1
            if x:
                true+=1
            else:
                false+=1
        elif isinstance(x,list):
            for y in x:
                rec(y)
        elif isinstance(x,dict):
            for y in x.values():
                rec(y)
    rec(value)
    return {
        "total":total,
        "true":true,
        "false":false,
    }

def list_len(value):
    return len(value) if isinstance(value,list) else None

def numeric(value):
    return (
        float(value)
        if isinstance(value,(int,float))
        and not isinstance(value,bool)
        else None
    )

def first_direct_or_recursive(row:dict,key:str):
    if key in row:
        return {
            "source":"DIRECT",
            "path":key,
            "value":row[key],
        }
    hits=recursive_key_values(row,key)
    if len(hits)==1:
        return {
            "source":"UNIQUE_RECURSIVE",
            "path":hits[0]["path"],
            "value":hits[0]["value"],
        }
    return {
        "source":"ABSENT" if not hits else "AMBIGUOUS",
        "path":None,
        "value":None,
        "hit_count":len(hits),
    }

def compact_field(row,key):
    info=first_direct_or_recursive(row,key)
    value=info.get("value")
    result={
        "source":info.get("source"),
        "path":info.get("path"),
    }
    if isinstance(value,list):
        result["list_len"]=len(value)
        result["shape"]=shape(value)
        stats=bool_stats(value)
        if stats["total"]>0:
            result["bool_stats"]=stats
        if len(value)<=40:
            result["value"]=value
    elif isinstance(value,(str,int,float,bool)) or value is None:
        result["value"]=value
    elif isinstance(value,dict):
        result["dict_keys"]=sorted(value)[:100]
    return result

def node_records(document):
    nodes=document.get("nodes")
    if isinstance(nodes,list):
        return [x for x in nodes if isinstance(x,dict)]
    if isinstance(nodes,dict):
        return [x for x in nodes.values() if isinstance(x,dict)]
    return []

def root_node(document):
    records=node_records(document)
    roots=[
        row for row in records
        if row.get("parent_node_id") in (None,"","None","null")
    ]
    if len(roots)==1:
        return roots[0]
    zero=[
        row for row in records
        if isinstance(row.get("mutation_history"),list)
        and len(row["mutation_history"])==0
    ]
    return zero[0] if len(zero)==1 else None

def get_function(tree,name):
    return next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==name
        ),
        None,
    )

def assignment_rows(fn,source,var_name):
    rows=[]
    for node in ast.walk(fn):
        if isinstance(node,ast.Assign):
            for target in node.targets:
                if isinstance(target,ast.Name) and target.id==var_name:
                    rows.append({
                        "line":node.lineno,
                        "value":src(source,node.value),
                        "source":src(source,node),
                    })
        elif isinstance(node,ast.AnnAssign):
            if isinstance(node.target,ast.Name) and node.target.id==var_name:
                rows.append({
                    "line":node.lineno,
                    "value":None if node.value is None else src(source,node.value),
                    "source":src(source,node),
                })
    return sorted(rows,key=lambda x:x["line"])

def source_excerpt(lines,line_no,before=8,after=10):
    return "\n".join(
        f"{n}:{lines[n-1]}"
        for n in range(
            max(1,line_no-before),
            min(len(lines),line_no+after)+1,
        )
    )

r43=obj(R43_REPORT)
runtime=obj(RUNTIME_REPORT)
persist=obj(PERSIST_REPORT)

expected_class=(
    "ROOT_SPECIFIC_ACTION_SPACE_DISCRIMINATOR_FOUND_"
    "EXPANSION_GATE_ROOT_CAUSE_NARROWED"
)
if r43.get("classification")!=expected_class:
    raise RuntimeError(
        "R43 classification differs: "+str(r43.get("classification"))
    )

dead_roots=set(r43.get("dead_root_ids") or [])
working_roots=set(r43.get("working_root_ids") or [])
all_roots=dead_roots|working_roots
if len(dead_roots)!=4 or len(working_roots)!=6 or len(all_roots)!=10:
    raise RuntimeError("10-root dead/working partition differs")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent state is not complete")

inventory=runtime.get("artifact_inventory") or {}
required_artifacts={
    "packing_feature_artifact":(
        "packing_supported_action_count",
        "packing_action_mask",
        "packing_action_features",
    ),
    "packing_root_artifact":(
        "seed_mutation_positions_zero_based",
        "compatible_packing_count",
        "terminal_packing_gate",
    ),
    "search_workplan":(
        "task_id",
        "context_id",
        "root_id",
    ),
}
artifact_docs={}
artifact_paths={}
for label in required_artifacts:
    inv=inventory.get(label)
    if not isinstance(inv,dict) or not isinstance(inv.get("path"),str):
        raise RuntimeError(f"runtime artifact missing: {label}")
    path=pathlib.Path(inv["path"]).resolve()
    if not path.exists():
        raise RuntimeError(f"artifact path missing: {label}:{path}")
    if sha(path)!=str(inv["sha256"]):
        raise RuntimeError(f"artifact SHA changed: {label}")
    artifact_paths[label]=path
    artifact_docs[label]=obj(path)

# Resolve exactly one best row per current root in each artifact, independent
# of array/list index.
bindings={}
binding_candidates={}
for label,keys in required_artifacts.items():
    bindings[label]={}
    binding_candidates[label]={}
    document=artifact_docs[label]
    for root in sorted(all_roots):
        rows=root_rows(document,root)
        selected,candidates=best_root_row(rows,keys)
        binding_candidates[label][root]=candidates
        if selected is not None:
            bindings[label][root]={
                "path":selected["path"],
                "document":selected["document"],
            }

binding_counts={
    label:len(rows)
    for label,rows in bindings.items()
}
binding_exact_all=all(count==10 for count in binding_counts.values())

# Extract normalized fields for exact root binding.
feature_fields=(
    "packing_supported_action_count",
    "packing_action_mask",
    "packing_action_features",
    "viable_packing_fingerprints",
    "terminal_compatible_packing_fingerprints",
    "context_id",
    "task_id",
)
packing_root_fields=(
    "seed_mutation_positions_zero_based",
    "compatible_packing_count",
    "compatible_packing_fingerprints",
    "terminal_sequence_must_match_packing",
    "context_id",
    "task_id",
)
workplan_fields=(
    "task_id",
    "context_id",
    "root_id",
    "sequence",
    "initial_sequence",
    "root_sequence",
    "mutation_budget",
    "remaining_budget",
    "legal_action_count",
    "legal_actions",
    "legal_action_mask",
    "action_mask",
    "mutable_positions",
    "mutation_positions",
    "seed_mutation_positions_zero_based",
)

root_authority={}
for root in sorted(all_roots):
    row={
        "group":"DEAD" if root in dead_roots else "WORKING",
    }
    for label,fields in (
        ("packing_feature_artifact",feature_fields),
        ("packing_root_artifact",packing_root_fields),
        ("search_workplan",workplan_fields),
    ):
        bound=bindings[label].get(root)
        if bound is None:
            row[label]={
                "binding_resolved":False,
                "binding_candidates":
                    binding_candidates[label][root],
            }
            continue
        document=bound["document"]
        row[label]={
            "binding_resolved":True,
            "binding_path":bound["path"],
            "fields":{
                field:compact_field(document,field)
                for field in fields
            },
        }
    root_authority[root]=row

# Add exact persisted root node state.
latest=persist.get("latest_snapshot_by_root") or {}
for root in sorted(all_roots):
    path=pathlib.Path(latest[root]["path"]).resolve()
    doc=obj(path)
    node=root_node(doc)
    if node is None:
        raise RuntimeError(f"root node not resolved: {root}")
    root_authority[root]["snapshot_root_state"]={
        "snapshot_path":str(path),
        "snapshot_sha256":sha(path),
        "node_count":len(node_records(doc)),
        "expanded":node.get("expanded"),
        "child_action_count":
            len(node.get("child_action_keys") or [])
            if isinstance(node.get("child_action_keys"),list)
            else None,
        "remaining_budget":node.get("remaining_budget"),
        "visits":node.get("visits"),
        "viable_packing_count":
            len(node.get("viable_packing_fingerprints") or [])
            if isinstance(node.get("viable_packing_fingerprints"),list)
            else None,
        "terminal_packing_count":
            len(
                node.get(
                    "terminal_compatible_packing_fingerprints"
                ) or []
            )
            if isinstance(
                node.get("terminal_compatible_packing_fingerprints"),
                list,
            )
            else None,
        "mutation_history_count":
            len(node.get("mutation_history") or [])
            if isinstance(node.get("mutation_history"),list)
            else None,
    }

def exact_field_value(root,label,field):
    entry=root_authority[root].get(label) or {}
    if not entry.get("binding_resolved"):
        return None,"UNRESOLVED_BINDING"
    info=(entry.get("fields") or {}).get(field) or {}
    if "value" in info:
        return info["value"],info.get("source")
    if field=="packing_action_mask":
        return info.get("bool_stats"),info.get("source")
    return None,info.get("source")

# Validate the specific action-space signals across all 10 roots.
supported_counts={}
action_mask_true_counts={}
seed_position_counts={}
compatible_counts={}
for root in sorted(all_roots):
    value,_=exact_field_value(
        root,"packing_feature_artifact",
        "packing_supported_action_count",
    )
    supported_counts[root]=(
        int(value)
        if isinstance(value,int) and not isinstance(value,bool)
        else None
    )

    info=root_authority[root]["packing_feature_artifact"].get(
        "fields",{}
    ).get("packing_action_mask",{})
    stats=info.get("bool_stats") or {}
    action_mask_true_counts[root]=(
        int(stats["true"])
        if isinstance(stats.get("true"),int)
        else None
    )

    info=root_authority[root]["packing_root_artifact"].get(
        "fields",{}
    ).get("seed_mutation_positions_zero_based",{})
    seed_position_counts[root]=info.get("list_len")
    if seed_position_counts[root] is None and isinstance(
        info.get("value"),(int,float)
    ):
        seed_position_counts[root]=1

    value,_=exact_field_value(
        root,"packing_root_artifact",
        "compatible_packing_count",
    )
    compatible_counts[root]=(
        int(value)
        if isinstance(value,int) and not isinstance(value,bool)
        else None
    )

def group_values(mapping,roots):
    return [mapping[root] for root in sorted(roots)]

dead_supported=group_values(supported_counts,dead_roots)
working_supported=group_values(supported_counts,working_roots)
dead_mask_true=group_values(action_mask_true_counts,dead_roots)
working_mask_true=group_values(action_mask_true_counts,working_roots)

supported_complete=all(v is not None for v in supported_counts.values())
mask_complete=all(v is not None for v in action_mask_true_counts.values())
seed_complete=all(v is not None for v in seed_position_counts.values())

dead_supported_all_zero=(
    supported_complete
    and all(v==0 for v in dead_supported)
)
working_supported_all_positive=(
    supported_complete
    and all(v>0 for v in working_supported)
)
dead_mask_all_zero=(
    mask_complete
    and all(v==0 for v in dead_mask_true)
)
working_mask_all_positive=(
    mask_complete
    and all(v>0 for v in working_mask_true)
)

static_action_space_discriminator_validated=(
    (
        dead_supported_all_zero
        and working_supported_all_positive
    )
    or (
        dead_mask_all_zero
        and working_mask_all_positive
    )
)

static_action_discriminator_false_positive=(
    binding_exact_all
    and supported_complete
    and mask_complete
    and not static_action_space_discriminator_validated
)

# ------------------------------------------------------------------
# Exact production encode()/expand()/fallback source trace.
# ------------------------------------------------------------------
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
exe_parents=parent_map(exe_tree)
exe_lines=exe_source.splitlines()

encode_fn=get_function(exe_tree,"encode")
expand_fn=get_function(exe_tree,"expand")
if encode_fn is None or expand_fn is None:
    raise RuntimeError("encode()/expand() not resolved")

encode_source=src(exe_source,encode_fn)
expand_source=src(exe_source,expand_fn)

effective_assignments=assignment_rows(
    encode_fn,exe_source,"effective"
)
packing_mask_assignments=assignment_rows(
    encode_fn,exe_source,"packing_action_mask"
)
effective_guard_rows=[]
for node in ast.walk(encode_fn):
    if not isinstance(node,ast.If):
        continue
    test=src(exe_source,node.test)
    if "effective" not in test:
        continue
    effective_guard_rows.append({
        "line":node.lineno,
        "test":test,
        "body":"\n".join(
            src(exe_source,x) for x in node.body[:8]
        )[:12000],
        "else":"\n".join(
            src(exe_source,x) for x in node.orelse[:8]
        )[:12000],
        "excerpt":source_excerpt(
            exe_lines,node.lineno,10,14
        ),
    })

expand_early_branches=[]
for node in ast.walk(expand_fn):
    if not isinstance(node,ast.If):
        continue
    test=src(exe_source,node.test)
    low=test.lower()
    if re.search(
        r"(expanded|action|mask|remaining_budget|child|effective)",
        low,
    ):
        expand_early_branches.append({
            "line":node.lineno,
            "test":test,
            "body":"\n".join(
                src(exe_source,x) for x in node.body[:10]
            )[:12000],
            "else":"\n".join(
                src(exe_source,x) for x in node.orelse[:10]
            )[:12000],
            "excerpt":source_excerpt(
                exe_lines,node.lineno,8,12
            ),
        })

# Exact resumable fallback and encode/expand call context.
res_source=RESUMABLE.read_text(encoding="utf-8",errors="ignore")
res_tree=ast.parse(res_source)
res_parents=parent_map(res_tree)
res_lines=res_source.splitlines()
search_fn=get_function(
    res_tree,"execute_resumable_search_wave"
)
if search_fn is None:
    raise RuntimeError("execute_resumable_search_wave() not resolved")

search_calls=[]
fallback_branches=[]
leaf_expanded_assignments=[]
for node in ast.walk(search_fn):
    if isinstance(node,ast.Call):
        text=src(res_source,node)
        if (
            ".encode(" in text
            or ".expand(" in text
            or ".select_leaf(" in text
            or FALLBACK in text
        ):
            search_calls.append({
                "line":node.lineno,
                "source":text,
                "conditions":enclosing_ifs(
                    node,res_parents,res_source
                ),
                "excerpt":source_excerpt(
                    res_lines,node.lineno,10,14
                ),
            })
    if isinstance(node,ast.If):
        test=src(res_source,node.test)
        if "leaf.expanded" in test and "leaf.children" in test:
            fallback_branches.append({
                "line":node.lineno,
                "test":test,
                "body":"\n".join(
                    src(res_source,x) for x in node.body[:12]
                )[:16000],
                "excerpt":source_excerpt(
                    res_lines,node.lineno,8,18
                ),
            })
    if isinstance(node,ast.Assign):
        for target in node.targets:
            if src(res_source,target)=="leaf.expanded":
                leaf_expanded_assignments.append({
                    "line":node.lineno,
                    "source":src(res_source,node),
                    "conditions":enclosing_ifs(
                        node,res_parents,res_source
                    ),
                    "excerpt":source_excerpt(
                        res_lines,node.lineno,8,12
                    ),
                })

# Root binding path uniqueness itself is important because previous R43
# discriminator used positional list indexes.
binding_paths={
    label:{
        root:bindings[label][root]["path"]
        if root in bindings[label]
        else None
        for root in sorted(all_roots)
    }
    for label in bindings
}

if not binding_exact_all:
    classification=(
        "EXACT_ROOT_ARTIFACT_BINDING_NOT_RESOLVED_FOR_ALL_10_ROOTS"
    )
    next_action=(
        "R46_R14_R4_R3_R1_R1_TRACE_ROOT_ID_TO_ARTIFACT_RECORD_BINDING"
    )
elif static_action_space_discriminator_validated:
    classification=(
        "EXACT_ROOT_BINDING_VALIDATES_STATIC_PACKING_ACTION_SPACE_"
        "ZERO_ON_ALL_DEAD_ROOTS"
    )
    next_action=(
        "R46_R14_R4_R3_R2_TRACE_PACKING_FEATURE_ACTION_MASK_"
        "CONSTRUCTION_FOR_DEAD_VS_WORKING_ROOTS"
    )
elif static_action_discriminator_false_positive:
    classification=(
        "PREVIOUS_POSITIONAL_ACTION_DISCRIMINATOR_REJECTED_"
        "DYNAMIC_ENCODE_OR_EXPAND_TRACE_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_TRACE_DYNAMIC_EFFECTIVE_MASK_AND_EXPAND_"
        "INPUTS_ON_EXACT_DEAD_ROOTS"
    )
else:
    classification=(
        "EXACT_ACTION_SPACE_VALUES_RESOLVED_BUT_GROUP_CAUSE_"
        "REMAINS_MIXED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_TRACE_DYNAMIC_EFFECTIVE_MASK_"
        "AND_ROOT_POLICY_TRANSFORM"
    )

checks={
    "packing_feature_exact_10_root_binding":
        binding_counts["packing_feature_artifact"]==10,
    "packing_root_exact_10_root_binding":
        binding_counts["packing_root_artifact"]==10,
    "search_workplan_exact_10_root_binding":
        binding_counts["search_workplan"]==10,
    "binding_exact_all_10_roots":
        binding_exact_all,
    "packing_supported_action_count_complete":
        supported_complete,
    "packing_action_mask_true_count_complete":
        mask_complete,
    "seed_mutation_position_count_complete":
        seed_complete,
    "dead_supported_action_count_all_zero":
        dead_supported_all_zero,
    "working_supported_action_count_all_positive":
        working_supported_all_positive,
    "dead_packing_action_mask_all_zero":
        dead_mask_all_zero,
    "working_packing_action_mask_all_positive":
        working_mask_all_positive,
    "static_action_space_discriminator_validated":
        static_action_space_discriminator_validated,
    "previous_positional_discriminator_rejected":
        static_action_discriminator_false_positive,
    "encode_effective_assignment_found":
        bool(effective_assignments),
    "encode_effective_guard_found":
        bool(effective_guard_rows),
    "expand_branch_trace_found":
        bool(expand_early_branches),
    "resumable_fallback_branch_found":
        bool(fallback_branches),
}

report={
    "contract":"r46-r14-r4-r3-r1-exact-root-action-binding-audit-v1",
    "audit_mode":"READ_ONLY_EXACT_ROOT_BINDING_AND_PRODUCTION_ACTION_CALL_CHAIN_VALIDATION",
    "classification":classification,
    "next_action":next_action,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "artifact_paths":{
        label:{
            "path":str(path),
            "sha256":sha(path),
        }
        for label,path in artifact_paths.items()
    },
    "binding_counts":binding_counts,
    "binding_paths":binding_paths,
    "binding_candidates":binding_candidates,
    "root_authority":root_authority,
    "supported_action_counts":supported_counts,
    "packing_action_mask_true_counts":
        action_mask_true_counts,
    "seed_mutation_position_counts":
        seed_position_counts,
    "compatible_packing_counts":
        compatible_counts,
    "group_summary":{
        "dead_supported_action_counts":dead_supported,
        "working_supported_action_counts":working_supported,
        "dead_packing_action_mask_true_counts":dead_mask_true,
        "working_packing_action_mask_true_counts":working_mask_true,
    },
    "checks":checks,
    "executor_path":str(EXECUTOR),
    "executor_sha256":sha(EXECUTOR),
    "encode_line":encode_fn.lineno,
    "encode_source":encode_source[:40000],
    "effective_assignments":effective_assignments,
    "packing_action_mask_assignments":
        packing_mask_assignments,
    "effective_guard_rows":effective_guard_rows,
    "expand_line":expand_fn.lineno,
    "expand_source":expand_source[:50000],
    "expand_branch_rows":expand_early_branches,
    "resumable_path":str(RESUMABLE),
    "resumable_sha256":sha(RESUMABLE),
    "search_calls":search_calls,
    "fallback_branches":fallback_branches,
    "leaf_expanded_assignments":
        leaf_expanded_assignments,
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

print("ACTION_BINDING_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print(
    "BINDING_COUNTS="
    +json.dumps(d["binding_counts"],sort_keys=True)
)
print(
    "SUPPORTED_ACTION_COUNTS="
    +json.dumps(d["supported_action_counts"],sort_keys=True)
)
print(
    "PACKING_ACTION_MASK_TRUE_COUNTS="
    +json.dumps(
        d["packing_action_mask_true_counts"],
        sort_keys=True,
    )
)
print(
    "SEED_MUTATION_POSITION_COUNTS="
    +json.dumps(
        d["seed_mutation_position_counts"],
        sort_keys=True,
    )
)
print(
    "COMPATIBLE_PACKING_COUNTS="
    +json.dumps(
        d["compatible_packing_counts"],
        sort_keys=True,
    )
)
print(
    "DEAD_SUPPORTED_ACTION_COUNTS="
    +json.dumps(
        d["group_summary"]["dead_supported_action_counts"]
    )
)
print(
    "WORKING_SUPPORTED_ACTION_COUNTS="
    +json.dumps(
        d["group_summary"]["working_supported_action_counts"]
    )
)
print(
    "DEAD_PACKING_MASK_TRUE_COUNTS="
    +json.dumps(
        d["group_summary"]["dead_packing_action_mask_true_counts"]
    )
)
print(
    "WORKING_PACKING_MASK_TRUE_COUNTS="
    +json.dumps(
        d["group_summary"]["working_packing_action_mask_true_counts"]
    )
)
print("ENCODE_LINE="+str(d["encode_line"]))
print("EXPAND_LINE="+str(d["expand_line"]))

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_authority"].items()):
    feature=row["packing_feature_artifact"]
    proot=row["packing_root_artifact"]
    work=row["search_workplan"]
    state=row["snapshot_root_state"]

    fs=feature.get("fields",{})
    ps=proot.get("fields",{})
    ws=work.get("fields",{})

    supported=(fs.get("packing_supported_action_count") or {}).get(
        "value"
    )
    mask_stats=(fs.get("packing_action_mask") or {}).get(
        "bool_stats"
    )
    seed=(ps.get("seed_mutation_positions_zero_based") or {})
    compat=(ps.get("compatible_packing_count") or {}).get(
        "value"
    )

    print(
        "ROOT_ACTION_AUTHORITY "
        f"group={row['group']} "
        f"root_id={root} "
        f"feature_path={feature.get('binding_path')} "
        f"supported={supported} "
        f"mask_true={None if not mask_stats else mask_stats.get('true')} "
        f"mask_total={None if not mask_stats else mask_stats.get('total')} "
        f"packing_root_path={proot.get('binding_path')} "
        f"seed_positions_len={seed.get('list_len')} "
        f"compatible_packing_count={compat} "
        f"workplan_path={work.get('binding_path')} "
        f"nodes={state.get('node_count')} "
        f"children={state.get('child_action_count')} "
        f"remaining_budget={state.get('remaining_budget')}"
    )

for row in d["effective_assignments"]:
    print(
        "EFFECTIVE_ASSIGNMENT "
        f"line={row['line']} "
        f"value={row['value'].replace(chr(10),' ')[:3000]}"
    )

for row in d["effective_guard_rows"]:
    print(
        "EFFECTIVE_GUARD "
        f"line={row['line']} "
        f"test={row['test'].replace(chr(10),' ')[:3000]}"
    )

for row in d["expand_branch_rows"][:20]:
    print(
        "EXPAND_BRANCH "
        f"line={row['line']} "
        f"test={row['test'].replace(chr(10),' ')[:2500]}"
    )

for row in d["fallback_branches"]:
    print(
        "FALLBACK_BRANCH "
        f"line={row['line']} "
        f"test={row['test'].replace(chr(10),' ')[:2500]} "
        f"body={row['body'].replace(chr(10),' ')[:3500]}"
    )

for row in d["leaf_expanded_assignments"]:
    cond=" | ".join(
        f"{x['line']}:{x['test']}"
        for x in row["conditions"]
    )
    print(
        "LEAF_EXPANDED_ASSIGN "
        f"line={row['line']} "
        f"conditions={cond} "
        f"source={row['source'].replace(chr(10),' ')[:1600]}"
    )

for row in d["search_calls"][:30]:
    cond=" | ".join(
        f"{x['line']}:{x['test']}"
        for x in row["conditions"]
    )
    print(
        "SEARCH_CALL "
        f"line={row['line']} "
        f"conditions={cond} "
        f"source={row['source'].replace(chr(10),' ')[:3000]}"
    )
PY

CLASSIFICATION="$(
  grep '^ACTION_BINDING_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R1_R1_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_EXACT_ROOT_BINDING_AND_PRODUCTION_ACTION_CALL_CHAIN_VALIDATION"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_PROVEN=true"
  echo "R46_R14_R4_R3_R1_PREVIOUS_FAILURE_PHASE=READ_ONLY_AUDIT_BEFORE_GPU_OR_SEARCH"
  echo "FALLBACK_LITERAL_BINDING=INHERITED_TERMINAL_FALLBACK"

  grep -E \
'^(ACTION_BINDING_CLASSIFICATION|NEXT_ACTION|BINDING_COUNTS|SUPPORTED_ACTION_COUNTS|PACKING_ACTION_MASK_TRUE_COUNTS|SEED_MUTATION_POSITION_COUNTS|COMPATIBLE_PACKING_COUNTS|DEAD_SUPPORTED_ACTION_COUNTS|WORKING_SUPPORTED_ACTION_COUNTS|DEAD_PACKING_MASK_TRUE_COUNTS|WORKING_PACKING_MASK_TRUE_COUNTS|ENCODE_LINE|EXPAND_LINE|CHECK |ROOT_ACTION_AUTHORITY |EFFECTIVE_ASSIGNMENT |EFFECTIVE_GUARD |EXPAND_BRANCH |FALLBACK_BRANCH |LEAF_EXPANDED_ASSIGN |SEARCH_CALL )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    EXACT_ROOT_BINDING_VALIDATES_STATIC_PACKING_ACTION_SPACE_ZERO_ON_ALL_DEAD_ROOTS)
      echo "R46_R14_ACTION_SPACE_ROOT_CAUSE_VALIDATED=true"
      echo "NEXT=R46_R14_R4_R3_R2_TRACE_PACKING_FEATURE_ACTION_MASK_CONSTRUCTION_FOR_DEAD_VS_WORKING_ROOTS"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1_STATUS=PASS_STATIC_ACTION_CAUSE"
      ;;
    PREVIOUS_POSITIONAL_ACTION_DISCRIMINATOR_REJECTED_DYNAMIC_ENCODE_OR_EXPAND_TRACE_REQUIRED)
      echo "R46_R14_ACTION_SPACE_ROOT_CAUSE_VALIDATED=false"
      echo "R46_R14_POSITIONAL_DISCRIMINATOR_WAS_FALSE_POSITIVE=true"
      echo "NEXT=R46_R14_R4_R3_R2_TRACE_DYNAMIC_EFFECTIVE_MASK_AND_EXPAND_INPUTS_ON_EXACT_DEAD_ROOTS"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1_STATUS=PASS_FALSE_POSITIVE_REJECTED"
      ;;
    EXACT_ROOT_ARTIFACT_BINDING_NOT_RESOLVED_FOR_ALL_10_ROOTS)
      echo "R46_R14_ACTION_SPACE_ROOT_CAUSE_VALIDATED=UNRESOLVED"
      echo "NEXT=R46_R14_R4_R3_R1_R1_TRACE_ROOT_ID_TO_ARTIFACT_RECORD_BINDING"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1_STATUS=FAIL_BINDING_UNRESOLVED"
      ;;
    *)
      echo "R46_R14_ACTION_SPACE_ROOT_CAUSE_VALIDATED=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_R2_TRACE_DYNAMIC_EFFECTIVE_MASK_AND_ROOT_POLICY_TRANSFORM"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R1_STATUS=PASS_MIXED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
