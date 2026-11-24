#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_zero_event_expansion_gate_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_expansion_gate.json"
DETAILS="$OUT/r46_r14_r4_r3_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_DEADEND="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_R1_trace_nodes_records_dataflow_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RUNTIME="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_DEADEND:-}" ] && [ -d "$LATEST_DEADEND" ] \
  || fail 2 "R46_R14_R4_R2_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"

DEADEND_REPORT="$LATEST_DEADEND/r46_r14_r4_r2_r2_r1_nodes_records_dataflow.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"

RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"

for f in "$DEADEND_REPORT" "$PERSIST_REPORT" "$RUNTIME_REPORT" \
         "$RESUMABLE" "$EXECUTOR"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$DEADEND_REPORT" "$PERSIST_REPORT" "$RUNTIME_REPORT" \
  "$RESUMABLE" "$EXECUTOR" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict, Counter
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
DEADEND_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[4]).resolve()
RESUMABLE=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()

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

def call_name(node):
    if not isinstance(node,ast.Call):
        return ""
    try:
        return ast.unparse(node.func)
    except Exception:
        return ""

def scalar_rows(value:Any,prefix="",depth=0,max_depth=8):
    rows=[]
    if depth>max_depth:
        return rows
    if isinstance(value,dict):
        for key,child in value.items():
            path=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                rows.append({
                    "path":path,
                    "key":str(key),
                    "value":child,
                })
            elif isinstance(child,(dict,list)):
                rows.extend(
                    scalar_rows(child,path,depth+1,max_depth)
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value[:10000]):
            path=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                rows.append({
                    "path":path,
                    "key":str(idx),
                    "value":child,
                })
            elif isinstance(child,(dict,list)):
                rows.extend(
                    scalar_rows(child,path,depth+1,max_depth)
                )
    return rows

def find_root_rows(document:Any,root_ids:set[str]):
    found=defaultdict(list)
    def rec(value,path=""):
        if isinstance(value,dict):
            root=value.get("root_id")
            if root is not None and str(root) in root_ids:
                found[str(root)].append({
                    "path":path or "<root>",
                    "document":value,
                })
            for key,child in value.items():
                if isinstance(child,(dict,list)):
                    rec(
                        child,
                        f"{path}.{key}" if path else str(key),
                    )
        elif isinstance(value,list):
            for idx,child in enumerate(value):
                if isinstance(child,(dict,list)):
                    rec(child,f"{path}[{idx}]")
    rec(document)
    return found

def collapse_root_fields(root_rows,interest_re):
    result={}
    for row in root_rows:
        base=row["path"]
        for item in scalar_rows(row["document"],max_depth=6):
            if not interest_re.search(item["path"]):
                continue
            # normalize list indexes to [] to align roots
            rel=re.sub(r"\[\d+\]","[]",item["path"])
            key=f"{base}:{rel}"
            result.setdefault(key,[]).append(item["value"])
    normalized={}
    for key,values in result.items():
        # retain scalar singleton, otherwise stable JSON list
        unique=[]
        seen=set()
        for value in values:
            marker=json.dumps(value,sort_keys=True,default=str)
            if marker in seen:
                continue
            seen.add(marker)
            unique.append(value)
        normalized[key]=unique[0] if len(unique)==1 else unique
    return normalized

def classify_value(value):
    if isinstance(value,bool):
        return ("bool",value)
    if isinstance(value,(int,float)) and not isinstance(value,bool):
        return ("num",float(value))
    if isinstance(value,str):
        return ("str",value)
    if value is None:
        return ("none",None)
    return ("other",json.dumps(value,sort_keys=True,default=str))

def discriminator_rows(dead_fields,working_fields,dead_roots,working_roots):
    all_keys=set()
    for fields in dead_fields.values():
        all_keys.update(fields)
    for fields in working_fields.values():
        all_keys.update(fields)

    rows=[]
    for key in sorted(all_keys):
        dead_vals={
            root:dead_fields.get(root,{}).get(key,"<MISSING>")
            for root in sorted(dead_roots)
        }
        working_vals={
            root:working_fields.get(root,{}).get(key,"<MISSING>")
            for root in sorted(working_roots)
        }
        dead_unique={
            json.dumps(v,sort_keys=True,default=str)
            for v in dead_vals.values()
        }
        working_unique={
            json.dumps(v,sort_keys=True,default=str)
            for v in working_vals.values()
        }
        # High-value if all dead roots agree and working differs.
        dead_uniform=len(dead_unique)==1
        groups_differ=dead_unique!=working_unique
        if not (dead_uniform and groups_differ):
            continue
        rows.append({
            "key":key,
            "dead_values":dead_vals,
            "working_values":working_vals,
            "dead_uniform":dead_uniform,
        })
    return rows

def node_records(document):
    nodes=document.get("nodes")
    if isinstance(nodes,list):
        return [x for x in nodes if isinstance(x,dict)]
    if isinstance(nodes,dict):
        return [x for x in nodes.values() if isinstance(x,dict)]
    return []

def root_node(document):
    nodes=node_records(document)
    roots=[
        row for row in nodes
        if row.get("parent_node_id") in (None,"","None","null")
    ]
    if len(roots)==1:
        return roots[0]
    if nodes:
        # Stable fallback: first node with empty mutation history.
        zero=[
            row for row in nodes
            if isinstance(row.get("mutation_history"),list)
            and len(row["mutation_history"])==0
        ]
        if len(zero)==1:
            return zero[0]
    return None

def compact_root_state(record):
    if not isinstance(record,dict):
        return None
    keys=(
        "node_id","sequence","expanded","child_action_keys",
        "remaining_budget","visits","value_sum","cached_value",
        "mutation_history","prior","viable_packing_fingerprints",
        "terminal_compatible_packing_fingerprints",
        "rotamer_assignments","context_id",
    )
    result={}
    for key in keys:
        value=record.get(key)
        if isinstance(value,list):
            if key.endswith("fingerprints") or key=="child_action_keys":
                result[key+"_count"]=len(value)
            if len(value)<=12:
                result[key]=value
        else:
            result[key]=value
    return result

def source_function_records(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    parents=parent_map(tree)
    functions=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        text=src(source,node)
        low=(node.name+"\n"+text).lower()
        if not re.search(
            r"(expand|legal|action|packing|fallback|select|leaf|policy)",
            low,
        ):
            continue
        functions.append({
            "path":str(path),
            "function":node.name,
            "line":node.lineno,
            "source":text[:30000],
        })
    return source,tree,parents,functions

def literal_hits(path,source,tree,parents,literal):
    hits=[]
    lines=source.splitlines()
    for node in ast.walk(tree):
        if not (
            isinstance(node,ast.Constant)
            and node.value==literal
        ):
            continue
        fn=enclosing_function(node,parents)
        parent=parents.get(node,node)
        hits.append({
            "path":str(path),
            "line":node.lineno,
            "function":None if fn is None else fn.name,
            "statement":src(source,parent),
            "conditions":enclosing_ifs(node,parents,source),
            "excerpt":"\n".join(
                f"{n}:{lines[n-1]}"
                for n in range(
                    max(1,node.lineno-12),
                    min(len(lines),node.lineno+14)+1,
                )
            ),
        })
    return hits

def expansion_mutation_sites(path,source,tree,parents):
    rows=[]
    lines=source.splitlines()
    for node in ast.walk(tree):
        hit=False
        kind=None
        if isinstance(node,ast.Assign):
            for target in node.targets:
                text=src(source,target)
                if (
                    ".expanded" in text
                    or "child_action_keys" in text
                ):
                    hit=True
                    kind="ASSIGN"
        elif isinstance(node,ast.Call) and isinstance(node.func,ast.Attribute):
            owner=src(source,node.func.value)
            if node.func.attr in {"append","extend","add","update"} and (
                "child_action" in owner
                or "children" in owner
            ):
                hit=True
                kind="MUTATION_CALL"
        if not hit:
            continue
        fn=enclosing_function(node,parents)
        rows.append({
            "path":str(path),
            "line":node.lineno,
            "function":None if fn is None else fn.name,
            "kind":kind,
            "source":src(source,node),
            "conditions":enclosing_ifs(node,parents,source),
            "excerpt":"\n".join(
                f"{n}:{lines[n-1]}"
                for n in range(
                    max(1,node.lineno-8),
                    min(len(lines),node.lineno+9)+1,
                )
            ),
        })
    return rows

def call_sites_in_function(path,source,tree,function_name):
    fn=next(
        (
            node for node in tree.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==function_name
        ),
        None,
    )
    if fn is None:
        return []
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,ast.Call):
            continue
        name=call_name(node)
        low=name.lower()
        if not re.search(
            r"(expand|legal|action|pack|select|policy|forward|backup)",
            low,
        ):
            continue
        rows.append({
            "line":node.lineno,
            "call":name,
            "source":src(source,node)[:5000],
        })
    rows.sort(key=lambda x:x["line"])
    return rows

deadend=obj(DEADEND_REPORT)
persist=obj(PERSIST_REPORT)
runtime=obj(RUNTIME_REPORT)

expected_class=(
    "COMPLETE_SINGLETON_TREE_AND_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_"
    "STATE_PATTERN_PROVEN"
)
if deadend.get("classification")!=expected_class:
    raise RuntimeError(
        "dead-end proof classification differs: "
        +str(deadend.get("classification"))
    )
if deadend.get("complete_tree_serialization_proven") is not True:
    raise RuntimeError("complete tree serialization not proven")
if deadend.get("all_root_state_pattern") is not True:
    raise RuntimeError("four-root dead-end state pattern not proven")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent state is not complete")

dead_roots=set(deadend.get("root_state_checks") or {})
if len(dead_roots)!=4:
    raise RuntimeError(f"dead root count={len(dead_roots)}")

latest=persist.get("latest_snapshot_by_root") or {}
all_roots=set(latest)
working_roots=all_roots-dead_roots
if len(all_roots)!=10 or len(working_roots)!=6:
    raise RuntimeError(
        f"root partition differs: total={len(all_roots)} "
        f"dead={len(dead_roots)} working={len(working_roots)}"
    )

# ------------------------------------------------------------------
# Real root-node comparison.
# ------------------------------------------------------------------
root_states={}
for root,row in sorted(latest.items()):
    path=pathlib.Path(row["path"]).resolve()
    document=obj(path)
    rn=root_node(document)
    if rn is None:
        raise RuntimeError(f"root node not resolved for {root}")
    root_states[root]={
        "group":"DEAD" if root in dead_roots else "WORKING",
        "snapshot_path":str(path),
        "snapshot_sha256":sha(path),
        "node_count":len(node_records(document)),
        "root_state":compact_root_state(rn),
        "counters":document.get("counters"),
    }

dead_child_counts={
    root:int(root_states[root]["root_state"].get(
        "child_action_keys_count",0
    ))
    for root in dead_roots
}
working_child_counts={
    root:int(root_states[root]["root_state"].get(
        "child_action_keys_count",0
    ))
    for root in working_roots
}
dead_all_zero_child=all(v==0 for v in dead_child_counts.values())
working_any_positive_child=any(v>0 for v in working_child_counts.values())
working_all_positive_child=all(v>0 for v in working_child_counts.values())

# ------------------------------------------------------------------
# Root-specific artifact evidence.
# ------------------------------------------------------------------
inventory=runtime.get("artifact_inventory") or {}
artifact_labels=(
    "search_workplan",
    "packing_feature_artifact",
    "packing_root_artifact",
    "geometry_audit",
)
artifact_paths={}
for label in artifact_labels:
    row=inventory.get(label)
    if isinstance(row,dict) and isinstance(row.get("path"),str):
        p=pathlib.Path(row["path"]).resolve()
        if p.exists():
            artifact_paths[label]=p

interest_re=re.compile(
    r"(legal|action|mask|mutable|mutation|position|budget|packing|"
    r"rotamer|policy|prior|context|candidate|terminal|compatible|"
    r"viable|allowed|sequence|topology|length|clash)",
    re.I,
)

artifact_root_fields={}
artifact_discriminators={}
for label,path in artifact_paths.items():
    document=obj(path)
    rows=find_root_rows(document,all_roots)
    per_root={}
    for root in all_roots:
        per_root[root]=collapse_root_fields(
            [x for x in rows.get(root,[])],
            interest_re,
        )
    artifact_root_fields[label]={
        "path":str(path),
        "sha256":sha(path),
        "matched_root_counts":{
            root:len(rows.get(root,[]))
            for root in sorted(all_roots)
        },
        "fields":per_root,
    }
    dead_fields={root:per_root[root] for root in dead_roots}
    working_fields={root:per_root[root] for root in working_roots}
    artifact_discriminators[label]=discriminator_rows(
        dead_fields,
        working_fields,
        dead_roots,
        working_roots,
    )

# ------------------------------------------------------------------
# Production source trace.
# ------------------------------------------------------------------
res_source,res_tree,res_parents,res_functions=source_function_records(
    RESUMABLE
)
exe_source,exe_tree,exe_parents,exe_functions=source_function_records(
    EXECUTOR
)

fallback_hits=literal_hits(
    RESUMABLE,res_source,res_tree,res_parents,FALLBACK
)
fallback_hits += literal_hits(
    EXECUTOR,exe_source,exe_tree,exe_parents,FALLBACK
)

res_expansion_sites=expansion_mutation_sites(
    RESUMABLE,res_source,res_tree,res_parents
)
exe_expansion_sites=expansion_mutation_sites(
    EXECUTOR,exe_source,exe_tree,exe_parents
)

res_calls=call_sites_in_function(
    RESUMABLE,res_source,res_tree,"execute_resumable_search_wave"
)

# Find any explicit legal/action-empty/expanded branches in relevant functions.
branch_rows=[]
for path,source,tree,parents in (
    (RESUMABLE,res_source,res_tree,res_parents),
    (EXECUTOR,exe_source,exe_tree,exe_parents),
):
    for node in ast.walk(tree):
        if not isinstance(node,ast.If):
            continue
        test=src(source,node.test)
        low=test.lower()
        if not re.search(
            r"(expanded|child|action|legal|packing|budget|terminal|leaf)",
            low,
        ):
            continue
        fn=enclosing_function(node,parents)
        if fn is None:
            continue
        fn_low=fn.name.lower()
        fn_text=src(source,fn).lower()
        if not re.search(
            r"(expand|select|search|simulation|leaf|action|pack|backup)",
            fn_low+"\n"+fn_text,
        ):
            continue
        branch_rows.append({
            "path":str(path),
            "function":fn.name,
            "line":node.lineno,
            "test":test,
            "body_preview":"\n".join(
                src(source,x) for x in node.body[:6]
            )[:8000],
            "else_preview":"\n".join(
                src(source,x) for x in node.orelse[:6]
            )[:8000],
        })

# Find producer/consumer sites for child_action_keys and expanded.
field_hits=[]
for path in (RESUMABLE,EXECUTOR):
    source=path.read_text(encoding="utf-8",errors="ignore")
    lines=source.splitlines()
    for line_no,line in enumerate(lines,1):
        if (
            "child_action_keys" not in line
            and "expanded" not in line
            and "legal_action" not in line
            and "legal_actions" not in line
        ):
            continue
        field_hits.append({
            "path":str(path),
            "line":line_no,
            "text":line.strip(),
            "excerpt":"\n".join(
                f"{n}:{lines[n-1]}"
                for n in range(
                    max(1,line_no-5),
                    min(len(lines),line_no+6)+1,
                )
            ),
        })

# ------------------------------------------------------------------
# Candidate discriminator summary.
# ------------------------------------------------------------------
all_discriminators=[]
for label,rows in artifact_discriminators.items():
    for row in rows:
        low=row["key"].lower()
        priority=0
        if re.search(r"(legal|action|mask|mutable|position)",low):
            priority+=100
        if re.search(r"(packing|viable|compatible|rotamer)",low):
            priority+=80
        if re.search(r"(budget|mutation|sequence)",low):
            priority+=50
        all_discriminators.append({
            **row,
            "artifact":label,
            "priority":priority,
        })
all_discriminators.sort(
    key=lambda row:(-row["priority"],row["artifact"],row["key"])
)

# A specific static root-cause class is only declared when a real artifact
# field directly separates all four dead roots from the working roots.
action_space_discriminators=[
    row for row in all_discriminators
    if re.search(
        r"(legal.*action|action.*count|mutable.*count|mask.*count|"
        r"allowed.*action|mutation.*position)",
        row["key"],
        re.I,
    )
]
packing_discriminators=[
    row for row in all_discriminators
    if re.search(
        r"(viable.*packing|compatible.*packing|rotamer.*count|"
        r"packing.*count)",
        row["key"],
        re.I,
    )
]

# Search root snapshots themselves for zero/positive child distinction is exact.
dead_state_exact=(
    dead_all_zero_child
    and all(
        root_states[root]["root_state"].get("expanded") is True
        for root in dead_roots
    )
    and all(
        float(root_states[root]["root_state"].get(
            "remaining_budget",0
        ))>0
        for root in dead_roots
    )
    and all(
        int(root_states[root]["root_state"].get(
            "viable_packing_fingerprints_count",0
        ))>0
        for root in dead_roots
    )
)

if action_space_discriminators:
    classification=(
        "ROOT_SPECIFIC_ACTION_SPACE_DISCRIMINATOR_FOUND_"
        "EXPANSION_GATE_ROOT_CAUSE_NARROWED"
    )
    next_action=(
        "R46_R14_R4_R3_R1_VALIDATE_ACTION_SPACE_DISCRIMINATOR_AGAINST_"
        "PRODUCTION_EXPANSION_CALL_CHAIN"
    )
elif packing_discriminators:
    classification=(
        "ROOT_SPECIFIC_PACKING_GATE_DISCRIMINATOR_FOUND_"
        "EXPANSION_GATE_ROOT_CAUSE_NARROWED"
    )
    next_action=(
        "R46_R14_R4_R3_R1_VALIDATE_PACKING_GATE_DISCRIMINATOR_AGAINST_"
        "PRODUCTION_EXPANSION_CALL_CHAIN"
    )
elif dead_state_exact and fallback_hits and field_hits:
    classification=(
        "EXPANSION_DEAD_END_CONFIRMED_BUT_STATIC_ARTIFACTS_DO_NOT_"
        "YET_IDENTIFY_ACTION_VS_GATE_CAUSE"
    )
    next_action=(
        "R46_R14_R4_R3_R1_TRACE_EXACT_EXPAND_CALL_ARGUMENTS_AND_"
        "ROOT_SPECIFIC_LEGAL_ACTION_PROVIDER"
    )
else:
    classification=(
        "EXPANSION_GATE_SOURCE_OR_ROOT_STATE_TRACE_INCOMPLETE"
    )
    next_action=(
        "R46_R14_R4_R3_R1_READ_ONLY_TRACE_EXECUTOR_EXPAND_API"
    )

checks={
    "four_dead_roots_exact":len(dead_roots)==4,
    "six_working_roots_exact":len(working_roots)==6,
    "dead_roots_all_zero_child_actions":dead_all_zero_child,
    "working_roots_any_positive_child_actions":
        working_any_positive_child,
    "dead_root_state_exact":dead_state_exact,
    "fallback_source_found":bool(fallback_hits),
    "production_expansion_field_hits_found":bool(field_hits),
    "resumable_relevant_calls_found":bool(res_calls),
    "artifact_root_evidence_found":bool(artifact_paths),
    "action_space_discriminator_found":
        bool(action_space_discriminators),
    "packing_discriminator_found":
        bool(packing_discriminators),
}

report={
    "contract":"r46-r14-r4-r3-zero-event-expansion-gate-audit-v1",
    "audit_mode":"READ_ONLY_REAL_ROOT_DIFFERENTIAL_AND_PRODUCTION_EXPANSION_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "dead_child_action_counts":dead_child_counts,
    "working_child_action_counts":working_child_counts,
    "working_all_positive_child_actions":
        working_all_positive_child,
    "root_states":root_states,
    "artifact_paths":{
        label:{
            "path":str(path),
            "sha256":sha(path),
        }
        for label,path in artifact_paths.items()
    },
    "artifact_root_fields":artifact_root_fields,
    "artifact_discriminators":artifact_discriminators,
    "all_discriminators":all_discriminators[:300],
    "action_space_discriminators":
        action_space_discriminators[:100],
    "packing_discriminators":
        packing_discriminators[:100],
    "fallback_hits":fallback_hits,
    "resumable_calls":res_calls,
    "resumable_expansion_sites":res_expansion_sites,
    "executor_expansion_sites":exe_expansion_sites,
    "production_branch_rows":branch_rows[:300],
    "production_field_hits":field_hits[:300],
    "resumable_relevant_functions":res_functions[:80],
    "executor_relevant_functions":exe_functions[:80],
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

print("EXPANSION_GATE_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print(
    "DEAD_ROOT_IDS="
    +",".join(d["dead_root_ids"])
)
print(
    "WORKING_ROOT_IDS="
    +",".join(d["working_root_ids"])
)
print(
    "DEAD_CHILD_ACTION_COUNTS="
    +json.dumps(d["dead_child_action_counts"],sort_keys=True)
)
print(
    "WORKING_CHILD_ACTION_COUNTS="
    +json.dumps(d["working_child_action_counts"],sort_keys=True)
)
print(
    "ACTION_SPACE_DISCRIMINATOR_COUNT="
    +str(len(d["action_space_discriminators"]))
)
print(
    "PACKING_DISCRIMINATOR_COUNT="
    +str(len(d["packing_discriminators"]))
)
print(
    "TOTAL_DISCRIMINATOR_COUNT="
    +str(len(d["all_discriminators"]))
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_states"].items()):
    state=row["root_state"]
    print(
        "ROOT_STATE "
        f"group={row['group']} "
        f"root_id={root} "
        f"nodes={row['node_count']} "
        f"expanded={state.get('expanded')} "
        f"children={state.get('child_action_keys_count')} "
        f"remaining_budget={state.get('remaining_budget')} "
        f"visits={state.get('visits')} "
        f"viable_packing_count={state.get('viable_packing_fingerprints_count')} "
        f"terminal_packing_count={state.get('terminal_compatible_packing_fingerprints_count')} "
        f"mutation_history_count={len(state.get('mutation_history') or [])}"
    )

for row in d["action_space_discriminators"][:20]:
    print(
        "ACTION_DISCRIMINATOR "
        f"artifact={row['artifact']} "
        f"key={row['key']} "
        f"dead={json.dumps(row['dead_values'],sort_keys=True)} "
        f"working={json.dumps(row['working_values'],sort_keys=True)}"
    )

for row in d["packing_discriminators"][:20]:
    print(
        "PACKING_DISCRIMINATOR "
        f"artifact={row['artifact']} "
        f"key={row['key']} "
        f"dead={json.dumps(row['dead_values'],sort_keys=True)} "
        f"working={json.dumps(row['working_values'],sort_keys=True)}"
    )

for row in d["all_discriminators"][:25]:
    print(
        "DISCRIMINATOR "
        f"priority={row['priority']} "
        f"artifact={row['artifact']} "
        f"key={row['key']} "
        f"dead={json.dumps(row['dead_values'],sort_keys=True)} "
        f"working={json.dumps(row['working_values'],sort_keys=True)}"
    )

for row in d["fallback_hits"][:12]:
    cond=" | ".join(
        f"{x['line']}:{x['test']}"
        for x in row["conditions"]
    )
    print(
        "FALLBACK_SOURCE "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']} "
        f"conditions={cond} "
        f"statement={row['statement'].replace(chr(10),' ')[:1200]}"
    )

for row in d["resumable_calls"][:30]:
    print(
        "SEARCH_CALL "
        f"line={row['line']} "
        f"call={row['call']} "
        f"source={row['source'].replace(chr(10),' ')[:1200]}"
    )

for row in d["resumable_expansion_sites"][:20]:
    print(
        "RESUMABLE_EXPANSION_SITE "
        f"line={row['line']} "
        f"function={row['function']} "
        f"source={row['source'].replace(chr(10),' ')[:1200]}"
    )

for row in d["executor_expansion_sites"][:20]:
    print(
        "EXECUTOR_EXPANSION_SITE "
        f"line={row['line']} "
        f"function={row['function']} "
        f"source={row['source'].replace(chr(10),' ')[:1200]}"
    )

for row in d["production_branch_rows"][:30]:
    print(
        "EXPANSION_BRANCH "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']} "
        f"test={row['test'].replace(chr(10),' ')[:1600]}"
    )
PY

CLASSIFICATION="$(
  grep '^EXPANSION_GATE_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_REAL_ROOT_DIFFERENTIAL_AND_PRODUCTION_EXPANSION_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_DEAD_END_PROVEN=true"

  grep -E \
'^(EXPANSION_GATE_CLASSIFICATION|NEXT_ACTION|DEAD_ROOT_IDS|WORKING_ROOT_IDS|DEAD_CHILD_ACTION_COUNTS|WORKING_CHILD_ACTION_COUNTS|ACTION_SPACE_DISCRIMINATOR_COUNT|PACKING_DISCRIMINATOR_COUNT|TOTAL_DISCRIMINATOR_COUNT|CHECK |ROOT_STATE |ACTION_DISCRIMINATOR |PACKING_DISCRIMINATOR |DISCRIMINATOR |FALLBACK_SOURCE |SEARCH_CALL |RESUMABLE_EXPANSION_SITE |EXECUTOR_EXPANSION_SITE |EXPANSION_BRANCH )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    ROOT_SPECIFIC_ACTION_SPACE_DISCRIMINATOR_FOUND_EXPANSION_GATE_ROOT_CAUSE_NARROWED)
      echo "R46_R14_EXPANSION_ROOT_CAUSE_LAYER=ACTION_SPACE"
      echo "NEXT=R46_R14_R4_R3_R1_VALIDATE_ACTION_SPACE_DISCRIMINATOR_AGAINST_PRODUCTION_EXPANSION_CALL_CHAIN"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_STATUS=PASS_ACTION_SPACE_NARROWED"
      ;;
    ROOT_SPECIFIC_PACKING_GATE_DISCRIMINATOR_FOUND_EXPANSION_GATE_ROOT_CAUSE_NARROWED)
      echo "R46_R14_EXPANSION_ROOT_CAUSE_LAYER=PACKING_GATE"
      echo "NEXT=R46_R14_R4_R3_R1_VALIDATE_PACKING_GATE_DISCRIMINATOR_AGAINST_PRODUCTION_EXPANSION_CALL_CHAIN"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_STATUS=PASS_PACKING_NARROWED"
      ;;
    EXPANSION_DEAD_END_CONFIRMED_BUT_STATIC_ARTIFACTS_DO_NOT_YET_IDENTIFY_ACTION_VS_GATE_CAUSE)
      echo "R46_R14_EXPANSION_ROOT_CAUSE_LAYER=CALL_ARGUMENT_TRACE_REQUIRED"
      echo "NEXT=R46_R14_R4_R3_R1_TRACE_EXACT_EXPAND_CALL_ARGUMENTS_AND_ROOT_SPECIFIC_LEGAL_ACTION_PROVIDER"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
    *)
      echo "R46_R14_EXPANSION_ROOT_CAUSE_LAYER=UNRESOLVED"
      echo "NEXT=R46_R14_R4_R3_R1_READ_ONLY_TRACE_EXECUTOR_EXPAND_API"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
