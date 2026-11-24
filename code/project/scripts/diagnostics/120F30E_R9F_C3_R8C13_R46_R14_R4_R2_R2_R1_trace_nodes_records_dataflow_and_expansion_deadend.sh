#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_nodes_records_dataflow_${STAMP}"
REPORT="$OUT/r46_r14_r4_r2_r2_r1_nodes_records_dataflow.json"
DETAILS="$OUT/r46_r14_r4_r2_r2_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_R2R2="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_trace_exact_snapshot_serializer_restore_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R2R2:-}" ] && [ -d "$LATEST_R2R2" ] \
  || fail 2 "R46_R14_R4_R2_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R2R2_REPORT="$LATEST_R2R2/r46_r14_r4_r2_r2_serializer_restore.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
SNAPSHOT_MODULE="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$R2R2_REPORT" "$PERSIST_REPORT" "$SNAPSHOT_MODULE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R2R2_REPORT" "$PERSIST_REPORT" "$SNAPSHOT_MODULE" \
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
R2R2_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
SNAPSHOT_MODULE=pathlib.Path(sys.argv[4]).resolve()

CONTRACT="packing-puct-tree-snapshot-v1"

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

def node_name(node):
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        try:
            return ast.unparse(node)
        except Exception:
            return node.attr
    return None

def call_name(call):
    if not isinstance(call,ast.Call):
        return ""
    try:
        return ast.unparse(call.func)
    except Exception:
        return ""

def subscript_key(node):
    if not isinstance(node,ast.Subscript):
        return None
    sl=node.slice
    if isinstance(sl,ast.Constant) and isinstance(sl.value,str):
        return sl.value
    return None

def full_node_collection_signal(text:str)->bool:
    compact=re.sub(r"\s+","",text).lower()
    patterns=(
        ".nodes.values()",
        "._nodes.values()",
        ".nodes.items()",
        "._nodes.items()",
        ".nodes",
        "._nodes",
    )
    return any(token in compact for token in patterns)

def has_event_filter(text:str)->bool:
    low=text.lower()
    return bool(re.search(
        r"\bif\b[^\n]*(terminal|event|backup|candidate)",
        low,
    ))

def comprehension_filters(node):
    count=0
    for child in ast.walk(node):
        if isinstance(child,(ast.ListComp,ast.SetComp,ast.DictComp,ast.GeneratorExp)):
            for gen in child.generators:
                count += len(gen.ifs)
    return count

def find_function(tree,name):
    return next(
        (
            node for node in tree.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==name
        ),
        None,
    )

def function_local_assignments(fn,var_name,source):
    rows=[]
    for node in ast.walk(fn):
        if isinstance(node,ast.Assign):
            for target in node.targets:
                if isinstance(target,ast.Name) and target.id==var_name:
                    rows.append({
                        "kind":"ASSIGN",
                        "line":node.lineno,
                        "target":var_name,
                        "value":src(source,node.value),
                        "value_node":node.value,
                        "source":src(source,node),
                    })
        elif isinstance(node,ast.AnnAssign):
            if isinstance(node.target,ast.Name) and node.target.id==var_name:
                rows.append({
                    "kind":"ANN_ASSIGN",
                    "line":node.lineno,
                    "target":var_name,
                    "value":None if node.value is None else src(source,node.value),
                    "value_node":node.value,
                    "source":src(source,node),
                })
        elif isinstance(node,ast.AugAssign):
            if isinstance(node.target,ast.Name) and node.target.id==var_name:
                rows.append({
                    "kind":"AUG_ASSIGN",
                    "line":node.lineno,
                    "target":var_name,
                    "value":src(source,node.value),
                    "value_node":node.value,
                    "source":src(source,node),
                })
    rows.sort(key=lambda r:r["line"])
    return rows

def find_mutations_of_var(fn,var_name,source,parents):
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,ast.Call):
            continue
        if not isinstance(node.func,ast.Attribute):
            continue
        owner=node_name(node.func.value)
        if owner!=var_name:
            continue
        if node.func.attr not in {"append","extend","insert","update","add"}:
            continue
        enc_loop=None
        enc_ifs=[]
        cur=node
        while cur in parents:
            cur=parents[cur]
            if enc_loop is None and isinstance(cur,(ast.For,ast.AsyncFor)):
                enc_loop=cur
            if isinstance(cur,ast.If):
                enc_ifs.append(cur)
            if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                break
        rows.append({
            "line":node.lineno,
            "method":node.func.attr,
            "call":src(source,node),
            "arg_sources":[src(source,arg) for arg in node.args],
            "loop_line":None if enc_loop is None else enc_loop.lineno,
            "loop_target":None if enc_loop is None else src(source,enc_loop.target),
            "loop_iter":None if enc_loop is None else src(source,enc_loop.iter),
            "loop_source":None if enc_loop is None else src(source,enc_loop)[:16000],
            "if_conditions":[
                {
                    "line":x.lineno,
                    "test":src(source,x.test),
                }
                for x in enc_ifs
            ],
        })
    rows.sort(key=lambda r:r["line"])
    return rows

def helper_definitions(tree):
    return {
        node.name:node
        for node in tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
    }

def trace_iterator_expr(expr_node,source,defs,depth=0,seen=None):
    if seen is None:
        seen=set()
    if expr_node is None or depth>5:
        return {
            "resolved":False,
            "reason":"DEPTH_OR_EMPTY",
        }

    text=src(source,expr_node)
    if full_node_collection_signal(text):
        return {
            "resolved":True,
            "all_nodes_source":True,
            "expression":text,
            "reason":"DIRECT_NODE_COLLECTION_REFERENCE",
            "filters":comprehension_filters(expr_node),
        }

    # sorted(<expr>), tuple(<expr>), list(<expr>)
    if isinstance(expr_node,ast.Call):
        fn=call_name(expr_node).split(".")[-1]
        if fn in {"sorted","list","tuple","reversed","iter"} and expr_node.args:
            inner=trace_iterator_expr(
                expr_node.args[0],source,defs,depth+1,seen
            )
            return {
                "resolved":inner.get("resolved",False),
                "all_nodes_source":inner.get("all_nodes_source",False),
                "expression":text,
                "reason":f"WRAPPER_{fn}",
                "filters":comprehension_filters(expr_node),
                "inner":inner,
            }

        # local helper call
        if isinstance(expr_node.func,ast.Name):
            helper_name=expr_node.func.id
            if helper_name in defs and helper_name not in seen:
                seen=set(seen)
                seen.add(helper_name)
                helper=defs[helper_name]
                helper_text=src(source,helper)
                helper_returns=[
                    child for child in ast.walk(helper)
                    if isinstance(child,ast.Return) and child.value is not None
                ]
                return_rows=[]
                for ret in helper_returns:
                    return_rows.append(
                        trace_iterator_expr(
                            ret.value,source,defs,depth+1,seen
                        )
                    )
                all_nodes=bool(return_rows) and all(
                    row.get("all_nodes_source") is True
                    for row in return_rows
                )
                helper_filtered=has_event_filter(helper_text)
                return {
                    "resolved":bool(return_rows),
                    "all_nodes_source":all_nodes and not helper_filtered,
                    "expression":text,
                    "reason":"LOCAL_HELPER_CALL",
                    "helper":helper_name,
                    "helper_line":helper.lineno,
                    "helper_source":helper_text[:16000],
                    "helper_filtered":helper_filtered,
                    "returns":return_rows,
                }

    # Generator/list comprehensions
    if isinstance(expr_node,(ast.ListComp,ast.SetComp,ast.GeneratorExp)):
        gens=[]
        all_nodes=True
        for gen in expr_node.generators:
            row=trace_iterator_expr(
                gen.iter,source,defs,depth+1,seen
            )
            gens.append({
                "iter":src(source,gen.iter),
                "if_count":len(gen.ifs),
                "trace":row,
            })
            if (
                row.get("all_nodes_source") is not True
                or len(gen.ifs)>0
            ):
                all_nodes=False
        return {
            "resolved":True,
            "all_nodes_source":all_nodes,
            "expression":text,
            "reason":"COMPREHENSION",
            "filters":comprehension_filters(expr_node),
            "generators":gens,
        }

    return {
        "resolved":False,
        "all_nodes_source":False,
        "expression":text,
        "reason":"UNRESOLVED_EXPRESSION",
        "filters":comprehension_filters(expr_node),
    }

r2r2=obj(R2R2_REPORT)
persist=obj(PERSIST_REPORT)

if r2r2.get("serializer_all_nodes_proven") is not False:
    raise RuntimeError(
        "R2R2 serializer_all_nodes_proven was expected false"
    )
if r2r2.get("restore_all_nodes_proven") is not True:
    raise RuntimeError(
        "R2R2 restore_all_nodes_proven was expected true"
    )
if r2r2.get("all_child_action_keys_empty") is not True:
    raise RuntimeError("R2R2 child action state differs")
if r2r2.get("all_remaining_budget_positive") is not True:
    raise RuntimeError("R2R2 remaining budget state differs")

source=SNAPSHOT_MODULE.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(source)
parents=parent_map(tree)
snapshot_fn=find_function(tree,"snapshot_tree")
if snapshot_fn is None:
    raise RuntimeError("snapshot_tree() not found")
defs=helper_definitions(tree)

# Resolve exact nodes payload.
nodes_payload=[]
for node in ast.walk(snapshot_fn):
    if not isinstance(node,ast.Dict):
        continue
    for key,value in zip(node.keys,node.values):
        if isinstance(key,ast.Constant) and key.value=="nodes":
            nodes_payload.append({
                "line":node.lineno,
                "expression":src(source,value),
                "expression_node":value,
            })

if len(nodes_payload)!=1:
    raise RuntimeError(
        f"snapshot_tree nodes payload site count={len(nodes_payload)}"
    )

payload=nodes_payload[0]
payload_expr=payload["expression"]
payload_node=payload["expression_node"]

# Common current shape is "nodes": records.
payload_var=payload_expr if isinstance(payload_node,ast.Name) else None
if payload_var is None:
    direct_trace=trace_iterator_expr(payload_node,source,defs)
else:
    direct_trace=None

assignments=[]
mutations=[]
dataflow_proof={}
if payload_var is not None:
    assignments=function_local_assignments(
        snapshot_fn,payload_var,source
    )
    mutations=find_mutations_of_var(
        snapshot_fn,payload_var,source,parents
    )

    init_empty=False
    direct_full_assignment=False
    direct_assignment_traces=[]

    for row in assignments:
        node=row["value_node"]
        if isinstance(node,(ast.List,ast.Dict,ast.Set,ast.Tuple)) and len(node.elts if hasattr(node,"elts") else [])==0:
            init_empty=True
        if isinstance(node,ast.List) and len(node.elts)==0:
            init_empty=True
        if node is not None:
            tr=trace_iterator_expr(node,source,defs)
            direct_assignment_traces.append({
                "line":row["line"],
                "trace":tr,
            })
            if tr.get("all_nodes_source") is True and tr.get("filters",0)==0:
                direct_full_assignment=True

    append_full=[]
    append_filtered=[]
    append_unresolved=[]
    for row in mutations:
        loop_iter_text=row["loop_iter"]
        if row["loop_line"] is None:
            append_unresolved.append({
                **row,
                "reason":"NO_ENCLOSING_LOOP",
            })
            continue

        # Recover actual enclosing loop AST by line.
        loop_node=next(
            (
                x for x in ast.walk(snapshot_fn)
                if isinstance(x,(ast.For,ast.AsyncFor))
                and x.lineno==row["loop_line"]
            ),
            None,
        )
        trace=(
            trace_iterator_expr(
                loop_node.iter,source,defs
            )
            if loop_node is not None
            else {
                "resolved":False,
                "all_nodes_source":False,
                "reason":"LOOP_NODE_NOT_FOUND",
            }
        )
        mutation_record={
            **row,
            "iterator_trace":trace,
        }
        if row["if_conditions"]:
            append_filtered.append(mutation_record)
        elif trace.get("all_nodes_source") is True:
            append_full.append(mutation_record)
        else:
            append_unresolved.append(mutation_record)

    # Strong all-node proof:
    # A) direct assignment from full node collection with no filters, OR
    # B) empty initialization then append/extend under one or more full-node
    #    loops, with no conditional mutation sites and no unresolved mutation.
    all_nodes_by_direct=direct_full_assignment
    all_nodes_by_append=(
        init_empty
        and bool(append_full)
        and not append_filtered
        and not append_unresolved
    )

    dataflow_proof={
        "payload_var":payload_var,
        "init_empty":init_empty,
        "direct_full_assignment":direct_full_assignment,
        "direct_assignment_traces":direct_assignment_traces,
        "append_full_count":len(append_full),
        "append_filtered_count":len(append_filtered),
        "append_unresolved_count":len(append_unresolved),
        "append_full":append_full,
        "append_filtered":append_filtered,
        "append_unresolved":append_unresolved,
        "all_nodes_by_direct_assignment":all_nodes_by_direct,
        "all_nodes_by_append_loop":all_nodes_by_append,
        "all_nodes_proven":
            all_nodes_by_direct or all_nodes_by_append,
    }
else:
    dataflow_proof={
        "payload_var":None,
        "direct_trace":direct_trace,
        "all_nodes_proven":
            bool(
                direct_trace
                and direct_trace.get("all_nodes_source") is True
                and direct_trace.get("filters",0)==0
            ),
    }

serializer_all_nodes_proven=(
    dataflow_proof.get("all_nodes_proven") is True
)

# Exact snapshot_tree source excerpt and helper calls used in records construction.
snapshot_source=src(source,snapshot_fn)
helper_call_names=set()
for row in mutations:
    for arg in row.get("arg_sources",[]):
        try:
            parsed=ast.parse(arg,mode="eval")
        except Exception:
            continue
        for call in ast.walk(parsed):
            if isinstance(call,ast.Call) and isinstance(call.func,ast.Name):
                if call.func.id in defs:
                    helper_call_names.add(call.func.id)

for row in assignments:
    node=row.get("value_node")
    if node is None:
        continue
    for call in ast.walk(node):
        if isinstance(call,ast.Call) and isinstance(call.func,ast.Name):
            if call.func.id in defs:
                helper_call_names.add(call.func.id)

helper_rows=[]
for name in sorted(helper_call_names):
    fn=defs[name]
    helper_rows.append({
        "function":name,
        "line":fn.lineno,
        "source":src(source,fn)[:20000],
    })

# Restore proof retained from R2R2.
restore_all_nodes_proven=(
    r2r2.get("restore_all_nodes_proven") is True
)
complete_tree_serialization_proven=(
    serializer_all_nodes_proven
    and restore_all_nodes_proven
)

# Root state from R2R2.
root_records=r2r2.get("root_records") or {}
if len(root_records)!=4:
    raise RuntimeError(
        f"R2R2 root_records count={len(root_records)}"
    )

root_state_checks={}
for root,row in sorted(root_records.items()):
    after=row.get("after") or {}
    root_state_checks[root]={
        "expanded_true":after.get("expanded") is True,
        "child_action_keys_empty":
            isinstance(after.get("child_action_keys"),list)
            and len(after.get("child_action_keys"))==0,
        "remaining_budget_positive":
            isinstance(after.get("remaining_budget"),(int,float))
            and not isinstance(after.get("remaining_budget"),bool)
            and after.get("remaining_budget")>0,
        "viable_packing_positive":
            isinstance(after.get("viable_packing_fingerprints"),list)
            and len(after.get("viable_packing_fingerprints"))>0,
        "terminal_packing_positive":
            isinstance(
                after.get("terminal_compatible_packing_fingerprints"),
                list,
            )
            and len(
                after.get("terminal_compatible_packing_fingerprints")
            )>0,
        "mutation_history_empty":
            isinstance(after.get("mutation_history"),list)
            and len(after.get("mutation_history"))==0,
        "fallback_delta_32":
            isinstance(row.get("counter_before"),int)
            and isinstance(row.get("counter_after"),int)
            and row["counter_after"]-row["counter_before"]==32,
        "leaf_backup_delta_32":
            isinstance(row.get("total_leaf_backup_before"),int)
            and isinstance(row.get("total_leaf_backup_after"),int)
            and row["total_leaf_backup_after"]
                -row["total_leaf_backup_before"]==32,
    }

all_root_state_pattern=all(
    all(checks.values())
    for checks in root_state_checks.values()
)

# Trace INHERITED_TERMINAL_FALLBACK production origin sites (not merely backup
# counter increments), to prepare the exact next-stage branch audit.
fallback_origin_hits=[]
literal="INHERITED_TERMINAL_FALLBACK"
for root in (P/"src"/"foldbindrl",P/"scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        try:
            if path.stat().st_size>5_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
            if literal not in text:
                continue
            t=ast.parse(text)
        except Exception:
            continue
        ps=parent_map(t)
        lines=text.splitlines()
        for node in ast.walk(t):
            if not (
                isinstance(node,ast.Constant)
                and node.value==literal
            ):
                continue
            fn=enclosing_function(node,ps)
            parent=ps.get(node,node)
            fallback_origin_hits.append({
                "path":str(path.resolve()),
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "statement":src(text,parent),
                "excerpt":"\n".join(
                    f"{n}:{lines[n-1]}"
                    for n in range(
                        max(1,node.lineno-8),
                        min(len(lines),node.lineno+10)+1,
                    )
                ),
            })

# Final classification.
if complete_tree_serialization_proven and all_root_state_pattern:
    classification=(
        "COMPLETE_SINGLETON_TREE_AND_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_"
        "STATE_PATTERN_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_TRACE_REAL_ZERO_EVENT_ROOT_LEGAL_ACTION_"
        "GENERATION_PACKING_GATE_EXPANSION_BRANCH_AND_FALLBACK_SOURCE"
    )
elif complete_tree_serialization_proven:
    classification=(
        "COMPLETE_SINGLETON_TREE_PROVEN_ROOT_STATE_PATTERN_PARTIAL"
    )
    next_action=(
        "R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_EXPANSION_STATE_FIELDS"
    )
else:
    classification=(
        "NODES_RECORDS_DATAFLOW_STILL_NOT_SUFFICIENT_TO_PROVE_"
        "COMPLETE_TREE_SERIALIZATION"
    )
    next_action=(
        "R46_R14_R4_R2_R2_R2_TRACE_RECORDS_ITERATOR_HELPER_OR_EXECUTOR_"
        "NODE_COLLECTION_PROPERTY"
    )

checks={
    "nodes_payload_exact_single_site":
        len(nodes_payload)==1,
    "nodes_payload_is_records_name":
        payload_var=="records",
    "serializer_all_nodes_proven":
        serializer_all_nodes_proven,
    "restore_all_nodes_proven":
        restore_all_nodes_proven,
    "complete_tree_serialization_proven":
        complete_tree_serialization_proven,
    "four_zero_event_root_state_records_exact":
        len(root_records)==4,
    "all_four_expansion_dead_end_state_fields_exact":
        all_root_state_pattern,
    "fallback_origin_literal_found":
        bool(fallback_origin_hits),
}

report={
    "contract":"r46-r14-r4-r2-r2-r1-nodes-records-dataflow-audit-v1",
    "audit_mode":"READ_ONLY_EXACT_NODES_PAYLOAD_DATAFLOW_AND_ROOT_STATE_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "snapshot_module_path":str(SNAPSHOT_MODULE),
    "snapshot_module_sha256":sha(SNAPSHOT_MODULE),
    "snapshot_tree_line":snapshot_fn.lineno,
    "snapshot_tree_source":snapshot_source[:40000],
    "nodes_payload":{
        "line":payload["line"],
        "expression":payload_expr,
        "payload_var":payload_var,
    },
    "records_assignments":[
        {k:v for k,v in row.items() if k!="value_node"}
        for row in assignments
    ],
    "records_mutations":mutations,
    "records_dataflow_proof":dataflow_proof,
    "helper_rows":helper_rows,
    "serializer_all_nodes_proven":serializer_all_nodes_proven,
    "restore_all_nodes_proven":restore_all_nodes_proven,
    "complete_tree_serialization_proven":
        complete_tree_serialization_proven,
    "root_state_checks":root_state_checks,
    "all_root_state_pattern":all_root_state_pattern,
    "fallback_origin_hits":fallback_origin_hits,
    "checks":checks,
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
proof=d["records_dataflow_proof"]

print("RECORDS_DATAFLOW_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("SNAPSHOT_MODULE_SHA256="+d["snapshot_module_sha256"])
print("SNAPSHOT_TREE_LINE="+str(d["snapshot_tree_line"]))
print(
    "NODES_PAYLOAD_EXPRESSION="
    +str(d["nodes_payload"]["expression"])
)
print(
    "SERIALIZER_ALL_NODES_PROVEN="
    +str(bool(d["serializer_all_nodes_proven"])).lower()
)
print(
    "RESTORE_ALL_NODES_PROVEN="
    +str(bool(d["restore_all_nodes_proven"])).lower()
)
print(
    "COMPLETE_TREE_SERIALIZATION_PROVEN="
    +str(bool(d["complete_tree_serialization_proven"])).lower()
)
print(
    "ALL_ROOT_STATE_PATTERN="
    +str(bool(d["all_root_state_pattern"])).lower()
)
print(
    "RECORDS_INIT_EMPTY="
    +str(bool(proof.get("init_empty"))).lower()
)
print(
    "RECORDS_APPEND_FULL_COUNT="
    +str(proof.get("append_full_count"))
)
print(
    "RECORDS_APPEND_FILTERED_COUNT="
    +str(proof.get("append_filtered_count"))
)
print(
    "RECORDS_APPEND_UNRESOLVED_COUNT="
    +str(proof.get("append_unresolved_count"))
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["records_assignments"]:
    print(
        "RECORDS_ASSIGN "
        f"line={row['line']} kind={row['kind']} "
        f"value={str(row['value']).replace(chr(10),' ')[:1200]}"
    )

for row in d["records_mutations"]:
    print(
        "RECORDS_MUTATION "
        f"line={row['line']} method={row['method']} "
        f"loop_line={row['loop_line']} "
        f"loop_target={row['loop_target']} "
        f"loop_iter={str(row['loop_iter']).replace(chr(10),' ')[:1000]} "
        f"if_count={len(row['if_conditions'])}"
    )

for row in proof.get("append_full",[]):
    trace=row.get("iterator_trace") or {}
    print(
        "ALL_NODE_APPEND "
        f"line={row['line']} "
        f"loop_iter={row['loop_iter']} "
        f"trace_reason={trace.get('reason')} "
        f"all_nodes={str(bool(trace.get('all_nodes_source'))).lower()}"
    )

for root,checks in sorted(d["root_state_checks"].items()):
    print(
        "ZERO_ROOT_CHECK "
        f"root_id={root} "
        + " ".join(
            f"{key}={str(bool(value)).lower()}"
            for key,value in sorted(checks.items())
        )
    )

for row in d["fallback_origin_hits"][:20]:
    print(
        "FALLBACK_ORIGIN "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']} "
        f"statement={row['statement'].replace(chr(10),' ')[:1200]}"
    )

for row in d["helper_rows"][:12]:
    print(
        "RECORD_HELPER "
        f"function={row['function']} line={row['line']}"
    )
PY

CLASSIFICATION="$(
  grep '^RECORDS_DATAFLOW_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R2_R2_R1_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_EXACT_NODES_PAYLOAD_DATAFLOW_AND_ROOT_STATE_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(RECORDS_DATAFLOW_CLASSIFICATION|NEXT_ACTION|SNAPSHOT_MODULE_SHA256|SNAPSHOT_TREE_LINE|NODES_PAYLOAD_EXPRESSION|SERIALIZER_ALL_NODES_PROVEN|RESTORE_ALL_NODES_PROVEN|COMPLETE_TREE_SERIALIZATION_PROVEN|ALL_ROOT_STATE_PATTERN|RECORDS_INIT_EMPTY|RECORDS_APPEND_FULL_COUNT|RECORDS_APPEND_FILTERED_COUNT|RECORDS_APPEND_UNRESOLVED_COUNT|CHECK |RECORDS_ASSIGN |RECORDS_MUTATION |ALL_NODE_APPEND |ZERO_ROOT_CHECK |FALLBACK_ORIGIN |RECORD_HELPER )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    COMPLETE_SINGLETON_TREE_AND_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_STATE_PATTERN_PROVEN)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=true"
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_STATE_PROVEN=true"
      echo "NEXT=R46_R14_R4_R3_TRACE_REAL_ZERO_EVENT_ROOT_LEGAL_ACTION_GENERATION_PACKING_GATE_EXPANSION_BRANCH_AND_FALLBACK_SOURCE"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_R1_STATUS=PASS"
      ;;
    COMPLETE_SINGLETON_TREE_PROVEN_ROOT_STATE_PATTERN_PARTIAL)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=true"
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_STATE_PROVEN=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_EXPANSION_STATE_FIELDS"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_R1_STATUS=PASS_PARTIAL"
      ;;
    *)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=false"
      echo "NEXT=R46_R14_R4_R2_R2_R2_TRACE_RECORDS_ITERATOR_HELPER_OR_EXECUTOR_NODE_COLLECTION_PROPERTY"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_R1_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
