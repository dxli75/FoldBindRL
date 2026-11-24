#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_exact_snapshot_serializer_restore_${STAMP}"
REPORT="$OUT/r46_r14_r4_r2_r2_serializer_restore.json"
DETAILS="$OUT/r46_r14_r4_r2_r2_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_R2R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R1_trace_snapshot_schema_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_EXEC="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R2R1:-}" ] && [ -d "$LATEST_R2R1" ] \
  || fail 2 "R46_R14_R4_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"

R2R1_REPORT="$LATEST_R2R1/r46_r14_r4_r2_r1_snapshot_schema.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
PRE="$LATEST_EXEC/preflight.json"
POST="$LATEST_EXEC/post_execution_audit.json"
SNAPSHOT_MODULE="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$R2R1_REPORT" "$PERSIST_REPORT" "$PRE" "$POST" "$SNAPSHOT_MODULE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R2R1_REPORT" "$PERSIST_REPORT" "$PRE" "$POST" \
  "$SNAPSHOT_MODULE" \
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
R2R1_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
PRE=pathlib.Path(sys.argv[4]).resolve()
POST=pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT_MODULE=pathlib.Path(sys.argv[6]).resolve()

CONTRACT="packing-puct-tree-snapshot-v1"
COUNTER="inherited_terminal_fallback_backup_count"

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

def field(record,key,default=None):
    if not isinstance(record,dict):
        return default
    return record.get(key,default)

def node_records(document):
    nodes=document.get("nodes")
    if isinstance(nodes,list):
        return [x for x in nodes if isinstance(x,dict)]
    if isinstance(nodes,dict):
        return [x for x in nodes.values() if isinstance(x,dict)]
    return []

def interesting_node(record):
    keys=(
        "node_id",
        "parent_node_id",
        "sequence",
        "action_from_parent",
        "expanded",
        "child_action_keys",
        "remaining_budget",
        "visits",
        "value_sum",
        "cached_value",
        "mutation_history",
        "prior",
        "viable_packing_fingerprints",
        "terminal_compatible_packing_fingerprints",
        "rotamer_assignments",
        "context_id",
    )
    result={}
    for key in keys:
        value=record.get(key)
        if isinstance(value,list) and len(value)>30:
            value=value[:30]+[f"...(+{len(value)-30})"]
        result[key]=value
    return result

def count_nested_filters(node):
    count=0
    for child in ast.walk(node):
        if isinstance(child,(ast.ListComp,ast.SetComp,ast.DictComp,ast.GeneratorExp)):
            for gen in child.generators:
                count+=len(gen.ifs)
    return count

def names_in(node):
    values=set()
    for child in ast.walk(node):
        if isinstance(child,ast.Name):
            values.add(child.id)
        elif isinstance(child,ast.Attribute):
            try:
                values.add(ast.unparse(child))
            except Exception:
                pass
    return values

def contains_nodes_collection(text):
    low=text.replace(" ","").lower()
    patterns=(
        ".nodes",
        "_nodes",
        "nodes.values()",
        "tree.nodes",
        "tree._nodes",
    )
    return any(p in low for p in patterns)

def subscript_key(node):
    if not isinstance(node,ast.Subscript):
        return None
    sl=node.slice
    if isinstance(sl,ast.Constant) and isinstance(sl.value,str):
        return sl.value
    return None

r2r1=obj(R2R1_REPORT)
persist=obj(PERSIST_REPORT)
pre=obj(PRE)
post=obj(POST)

expected_class=(
    "ZERO_EVENT_ROOTS_SERIALIZE_AS_SINGLETON_NODES_BUT_COMPLETE_TREE_"
    "SERIALIZATION_SCOPE_NOT_PROVEN"
)
if r2r1.get("classification")!=expected_class:
    raise RuntimeError(
        "R2R1 classification differs: "+str(r2r1.get("classification"))
    )

failed_roots=set(r2r1.get("failed_root_ids") or [])
zero_roots=set(persist.get("zero_event_root_ids") or [])
if failed_roots!=zero_roots or len(failed_roots)!=4:
    raise RuntimeError("zero-event root partition differs")

for key in (
    "runner_rc_zero",
    "total_simulations_320",
    "every_root_visit_delta_32",
    "same_run_q_visit_reuse_verified",
):
    if (post.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"real search check is not true: {key}")

latest=persist.get("latest_snapshot_by_root") or {}
inputs=pre.get("input_snapshots") or {}
if len(latest)!=10 or len(inputs)!=10:
    raise RuntimeError("10-root snapshot authority incomplete")

# ------------------------------------------------------------------
# Exact before/after singleton root records.
# ------------------------------------------------------------------
root_records={}
for root in sorted(failed_roots):
    in_path=pathlib.Path(inputs[root]["path"]).resolve()
    out_path=pathlib.Path(latest[root]["path"]).resolve()
    before=obj(in_path)
    after=obj(out_path)
    if before.get("contract")!=CONTRACT or after.get("contract")!=CONTRACT:
        raise RuntimeError(f"snapshot contract differs for {root}")
    bnodes=node_records(before)
    anodes=node_records(after)
    if len(bnodes)!=1 or len(anodes)!=1:
        raise RuntimeError(
            f"expected singleton nodes before/after for {root}: "
            f"{len(bnodes)}->{len(anodes)}"
        )
    b=bnodes[0]
    a=anodes[0]

    root_records[root]={
        "input_snapshot_path":str(in_path),
        "input_snapshot_sha256":sha(in_path),
        "output_snapshot_path":str(out_path),
        "output_snapshot_sha256":sha(out_path),
        "before":interesting_node(b),
        "after":interesting_node(a),
        "changes":{
            key:{
                "before":b.get(key),
                "after":a.get(key),
            }
            for key in (
                "expanded",
                "child_action_keys",
                "remaining_budget",
                "visits",
                "value_sum",
                "cached_value",
                "mutation_history",
                "viable_packing_fingerprints",
                "terminal_compatible_packing_fingerprints",
            )
            if b.get(key)!=a.get(key)
        },
        "counter_before":before.get("counters",{}).get(COUNTER),
        "counter_after":after.get("counters",{}).get(COUNTER),
        "total_leaf_backup_before":
            before.get("counters",{}).get("total_leaf_backup_count"),
        "total_leaf_backup_after":
            after.get("counters",{}).get("total_leaf_backup_count"),
    }

# ------------------------------------------------------------------
# Exact snapshot module AST trace.
# ------------------------------------------------------------------
snapshot_source=SNAPSHOT_MODULE.read_text(encoding="utf-8",errors="ignore")
snapshot_tree=ast.parse(snapshot_source)
snapshot_parents=parent_map(snapshot_tree)

nodes_payload_sites=[]

# Dict literals with "nodes": <expr>
for node in ast.walk(snapshot_tree):
    if isinstance(node,ast.Dict):
        for key,value in zip(node.keys,node.values):
            if (
                isinstance(key,ast.Constant)
                and key.value=="nodes"
            ):
                fn=enclosing_function(node,snapshot_parents)
                expr=src(snapshot_source,value)
                nodes_payload_sites.append({
                    "kind":"DICT_LITERAL",
                    "line":node.lineno,
                    "function":None if fn is None else fn.name,
                    "expression":expr,
                    "filter_count":count_nested_filters(value),
                    "references_nodes_collection":
                        contains_nodes_collection(expr),
                    "expression_names":sorted(names_in(value))[:100],
                })

# document["nodes"] = <expr>
for node in ast.walk(snapshot_tree):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    value=node.value
    for target in targets:
        if subscript_key(target)!="nodes":
            continue
        fn=enclosing_function(node,snapshot_parents)
        expr=src(snapshot_source,value)
        nodes_payload_sites.append({
            "kind":"SUBSCRIPT_ASSIGN",
            "line":node.lineno,
            "function":None if fn is None else fn.name,
            "expression":expr,
            "filter_count":count_nested_filters(value),
            "references_nodes_collection":
                contains_nodes_collection(expr),
            "expression_names":sorted(names_in(value))[:100],
        })

# Return statements whose returned expression visibly contains a nodes key.
for node in ast.walk(snapshot_tree):
    if not isinstance(node,ast.Return) or node.value is None:
        continue
    text=src(snapshot_source,node.value)
    if '"nodes"' not in text and "'nodes'" not in text:
        continue
    fn=enclosing_function(node,snapshot_parents)
    nodes_payload_sites.append({
        "kind":"RETURN_WITH_NODES",
        "line":node.lineno,
        "function":None if fn is None else fn.name,
        "expression":text,
        "filter_count":count_nested_filters(node.value),
        "references_nodes_collection":
            contains_nodes_collection(text),
        "expression_names":sorted(names_in(node.value))[:100],
    })

# Function-level serializer candidates.
serializer_functions=[]
for node in snapshot_tree.body:
    if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        continue
    text=src(snapshot_source,node)
    if (
        ("nodes" in text and "snapshot" in node.name.lower())
        or CONTRACT in text
        or '"nodes"' in text
        or "'nodes'" in text
    ):
        serializer_functions.append({
            "function":node.name,
            "line":node.lineno,
            "source":text[:30000],
        })

# Prove all-node serialization through AST sites. Strong criterion:
# the nodes payload expression references a nodes collection and has no
# comprehension filter. Sorting/mapping calls are allowed.
all_node_sites=[
    row for row in nodes_payload_sites
    if row["references_nodes_collection"]
    and row["filter_count"]==0
]
filtered_node_sites=[
    row for row in nodes_payload_sites
    if row["filter_count"]>0
]
serializer_all_nodes_proven=(
    len(all_node_sites)>=1
    and len(filtered_node_sites)==0
)

# ------------------------------------------------------------------
# restore_tree exact behavior.
# ------------------------------------------------------------------
restore_fn=next(
    (
        node for node in snapshot_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="restore_tree"
    ),
    None,
)
if restore_fn is None:
    raise RuntimeError("restore_tree() not found")
restore_source=src(snapshot_source,restore_fn)

restore_node_reads=[]
restore_node_loops=[]
restore_filters=[]
for node in ast.walk(restore_fn):
    if isinstance(node,ast.Subscript) and subscript_key(node)=="nodes":
        restore_node_reads.append({
            "line":node.lineno,
            "source":src(snapshot_source,node),
        })
    if isinstance(node,ast.Call):
        # .get("nodes")
        if (
            isinstance(node.func,ast.Attribute)
            and node.func.attr=="get"
            and node.args
            and isinstance(node.args[0],ast.Constant)
            and node.args[0].value=="nodes"
        ):
            restore_node_reads.append({
                "line":node.lineno,
                "source":src(snapshot_source,node),
            })
    if isinstance(node,(ast.For,ast.AsyncFor)):
        iter_text=src(snapshot_source,node.iter)
        body_text=src(snapshot_source,node)
        if "nodes" in iter_text.lower() or "nodes" in body_text.lower():
            restore_node_loops.append({
                "line":node.lineno,
                "target":src(snapshot_source,node.target),
                "iter":iter_text,
                "filter_if_count":sum(
                    1 for child in ast.walk(node)
                    if isinstance(child,ast.If)
                ),
                "source":body_text[:20000],
            })

# A restore loop is considered all-record if it iterates directly over a
# document-derived nodes value and has no terminal/event/candidate gating.
restore_all_record_loops=[]
for row in restore_node_loops:
    low=row["source"].lower()
    gating=bool(re.search(
        r"if\s+.*(?:terminal|event|backup|candidate)",
        low,
    ))
    iter_reads_nodes=("nodes" in row["iter"].lower())
    if iter_reads_nodes and not gating:
        restore_all_record_loops.append(row)

restore_reads_nodes=bool(restore_node_reads)
restore_all_nodes_proven=bool(restore_all_record_loops)

# ------------------------------------------------------------------
# Counter branch trace across production source.
# ------------------------------------------------------------------
counter_hits=[]
expanded_hits=[]
child_action_hits=[]
for root in (P/"src"/"foldbindrl",P/"scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        try:
            if path.stat().st_size>5_000_000:
                continue
            source=path.read_text(encoding="utf-8",errors="ignore")
            if (
                COUNTER not in source
                and "child_action_keys" not in source
                and ".expanded" not in source
                and '"expanded"' not in source
            ):
                continue
            tree=ast.parse(source)
        except Exception:
            continue
        parents=parent_map(tree)
        lines=source.splitlines()

        if COUNTER in source:
            for line_no,line in enumerate(lines,1):
                if COUNTER not in line:
                    continue
                # Find nearest AST node covering the line for enclosing branch.
                covering=[]
                for node in ast.walk(tree):
                    if not hasattr(node,"lineno"):
                        continue
                    end=getattr(node,"end_lineno",node.lineno)
                    if node.lineno<=line_no<=end:
                        covering.append(node)
                covering.sort(
                    key=lambda n:(
                        getattr(n,"end_lineno",n.lineno)-n.lineno,
                        -n.lineno,
                    )
                )
                anchor=covering[0] if covering else tree
                fn=enclosing_function(anchor,parents)
                counter_hits.append({
                    "path":str(path.resolve()),
                    "line":line_no,
                    "function":None if fn is None else fn.name,
                    "conditions":enclosing_ifs(anchor,parents,source),
                    "excerpt":"\n".join(
                        f"{n}:{lines[n-1]}"
                        for n in range(
                            max(1,line_no-8),
                            min(len(lines),line_no+9)+1,
                        )
                    ),
                })

        for line_no,line in enumerate(lines,1):
            low=line.lower()
            if "child_action_keys" in line:
                child_action_hits.append({
                    "path":str(path.resolve()),
                    "line":line_no,
                    "excerpt":"\n".join(
                        f"{n}:{lines[n-1]}"
                        for n in range(
                            max(1,line_no-4),
                            min(len(lines),line_no+5)+1,
                        )
                    ),
                })
            if (
                ".expanded" in line
                or '"expanded"' in line
                or "'expanded'" in line
            ):
                expanded_hits.append({
                    "path":str(path.resolve()),
                    "line":line_no,
                    "excerpt":"\n".join(
                        f"{n}:{lines[n-1]}"
                        for n in range(
                            max(1,line_no-4),
                            min(len(lines),line_no+5)+1,
                        )
                    ),
                })

# ------------------------------------------------------------------
# Root-state pattern.
# ------------------------------------------------------------------
after_records={
    root:row["after"] for root,row in root_records.items()
}
all_expanded_same=len({
    json.dumps(row.get("expanded"),sort_keys=True)
    for row in after_records.values()
})==1
all_child_keys_empty=all(
    isinstance(row.get("child_action_keys"),list)
    and len(row["child_action_keys"])==0
    for row in after_records.values()
)
remaining_budgets={
    root:row.get("remaining_budget")
    for root,row in after_records.items()
}
all_remaining_budget_positive=all(
    isinstance(value,(int,float))
    and not isinstance(value,bool)
    and value>0
    for value in remaining_budgets.values()
)

all_counter_delta_32=all(
    isinstance(row["counter_before"],int)
    and isinstance(row["counter_after"],int)
    and row["counter_after"]-row["counter_before"]==32
    for row in root_records.values()
)
all_leaf_backup_delta_32=all(
    isinstance(row["total_leaf_backup_before"],int)
    and isinstance(row["total_leaf_backup_after"],int)
    and row["total_leaf_backup_after"]-row["total_leaf_backup_before"]==32
    for row in root_records.values()
)

complete_tree_singletons_proven=(
    serializer_all_nodes_proven
    and restore_all_nodes_proven
)
expansion_gap_state_pattern=(
    complete_tree_singletons_proven
    and all_child_keys_empty
    and all_remaining_budget_positive
    and all_counter_delta_32
    and all_leaf_backup_delta_32
)

if expansion_gap_state_pattern:
    classification=(
        "COMPLETE_TREE_SINGLETON_ZERO_EVENT_ROOTS_WITH_POSITIVE_BUDGET_"
        "AND_EMPTY_CHILD_ACTIONS_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_TRACE_REAL_ZERO_EVENT_ROOT_LEGAL_ACTION_"
        "GENERATION_PACKING_GATE_AND_EXPANSION_BRANCH"
    )
elif complete_tree_singletons_proven:
    classification=(
        "COMPLETE_TREE_SINGLETON_ZERO_EVENT_ROOTS_PROVEN_"
        "EXPANSION_GATE_STATE_REQUIRES_FIELD_LEVEL_TRACE"
    )
    next_action=(
        "R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_EXPANSION_STATE_FIELDS"
    )
else:
    classification=(
        "SNAPSHOT_COMPLETE_TREE_SERIALIZATION_OR_RESTORE_SCOPE_"
        "STILL_NOT_FULLY_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R2_R2_R1_TRACE_NODES_PAYLOAD_HELPER_CALL_CHAIN"
    )

checks={
    "four_zero_event_singletons_exact":
        len(root_records)==4,
    "serializer_nodes_payload_site_found":
        bool(nodes_payload_sites),
    "serializer_all_nodes_proven":
        serializer_all_nodes_proven,
    "serializer_has_no_filtered_nodes_payload":
        len(filtered_node_sites)==0,
    "restore_reads_nodes":
        restore_reads_nodes,
    "restore_all_nodes_proven":
        restore_all_nodes_proven,
    "complete_tree_singletons_proven":
        complete_tree_singletons_proven,
    "all_child_action_keys_empty":
        all_child_keys_empty,
    "all_remaining_budget_positive":
        all_remaining_budget_positive,
    "all_inherited_fallback_counter_delta_32":
        all_counter_delta_32,
    "all_total_leaf_backup_delta_32":
        all_leaf_backup_delta_32,
    "counter_branch_source_hit_found":
        bool(counter_hits),
    "expansion_gap_state_pattern":
        expansion_gap_state_pattern,
}

report={
    "contract":"r46-r14-r4-r2-r2-exact-snapshot-serializer-restore-audit-v1",
    "audit_mode":"READ_ONLY_EXACT_SERIALIZER_RESTORE_AND_SINGLETON_ROOT_STATE_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "snapshot_module_path":str(SNAPSHOT_MODULE),
    "snapshot_module_sha256":sha(SNAPSHOT_MODULE),
    "nodes_payload_sites":nodes_payload_sites,
    "all_node_sites":all_node_sites,
    "filtered_node_sites":filtered_node_sites,
    "serializer_functions":serializer_functions,
    "serializer_all_nodes_proven":serializer_all_nodes_proven,
    "restore_tree_line":restore_fn.lineno,
    "restore_tree_source":restore_source[:40000],
    "restore_node_reads":restore_node_reads,
    "restore_node_loops":restore_node_loops,
    "restore_all_record_loops":restore_all_record_loops,
    "restore_reads_nodes":restore_reads_nodes,
    "restore_all_nodes_proven":restore_all_nodes_proven,
    "root_records":root_records,
    "remaining_budgets":remaining_budgets,
    "all_expanded_same":all_expanded_same,
    "all_child_action_keys_empty":all_child_keys_empty,
    "all_remaining_budget_positive":all_remaining_budget_positive,
    "counter_hits":counter_hits,
    "expanded_source_hits":expanded_hits[:120],
    "child_action_source_hits":child_action_hits[:120],
    "previous_global_proof":{
        "global_max_depth":r2r1.get(
            "previous_global_proof",{}
        ).get("global_max_depth"),
        "global_max_hamming_from_root":r2r1.get(
            "previous_global_proof",{}
        ).get("global_max_hamming_from_root"),
        "global_edge_hamming_distribution":r2r1.get(
            "previous_global_proof",{}
        ).get("global_edge_hamming_distribution"),
    },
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

print("SERIALIZER_RESTORE_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("SNAPSHOT_MODULE_PATH="+d["snapshot_module_path"])
print("SNAPSHOT_MODULE_SHA256="+d["snapshot_module_sha256"])
print(
    "SERIALIZER_ALL_NODES_PROVEN="
    +str(bool(d["serializer_all_nodes_proven"])).lower()
)
print(
    "RESTORE_ALL_NODES_PROVEN="
    +str(bool(d["restore_all_nodes_proven"])).lower()
)
print(
    "ALL_CHILD_ACTION_KEYS_EMPTY="
    +str(bool(d["all_child_action_keys_empty"])).lower()
)
print(
    "ALL_REMAINING_BUDGET_POSITIVE="
    +str(bool(d["all_remaining_budget_positive"])).lower()
)
print(
    "REMAINING_BUDGETS="
    +json.dumps(d["remaining_budgets"],sort_keys=True)
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["nodes_payload_sites"]:
    print(
        "NODES_PAYLOAD "
        f"line={row['line']} "
        f"function={row['function']} "
        f"kind={row['kind']} "
        f"all_collection={str(bool(row['references_nodes_collection'])).lower()} "
        f"filters={row['filter_count']} "
        f"expr={row['expression'].replace(chr(10),' ')[:1200]}"
    )

for row in d["restore_all_record_loops"]:
    print(
        "RESTORE_ALL_NODE_LOOP "
        f"line={row['line']} "
        f"target={row['target']} "
        f"iter={row['iter']}"
    )

for root,row in sorted(d["root_records"].items()):
    after=row["after"]
    before=row["before"]
    print(
        "ZERO_ROOT_STATE "
        f"root_id={root} "
        f"expanded={after.get('expanded')} "
        f"child_action_count={len(after.get('child_action_keys') or [])} "
        f"remaining_budget={after.get('remaining_budget')} "
        f"visits={before.get('visits')}->{after.get('visits')} "
        f"value_sum={before.get('value_sum')}->{after.get('value_sum')} "
        f"fallback={row['counter_before']}->{row['counter_after']} "
        f"leaf_backup={row['total_leaf_backup_before']}->{row['total_leaf_backup_after']} "
        f"viable_packing_count={len(after.get('viable_packing_fingerprints') or [])} "
        f"terminal_packing_count={len(after.get('terminal_compatible_packing_fingerprints') or [])} "
        f"mutation_history_count={len(after.get('mutation_history') or [])}"
    )

for row in d["counter_hits"][:20]:
    cond=" | ".join(
        f"{x['line']}:{x['test']}"
        for x in row["conditions"]
    )
    print(
        "FALLBACK_COUNTER_HIT "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']} "
        f"conditions={cond}"
    )
PY

CLASSIFICATION="$(
  grep '^SERIALIZER_RESTORE_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R2_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_EXACT_SERIALIZER_RESTORE_AND_SINGLETON_ROOT_STATE_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(SERIALIZER_RESTORE_CLASSIFICATION|NEXT_ACTION|SNAPSHOT_MODULE_PATH|SNAPSHOT_MODULE_SHA256|SERIALIZER_ALL_NODES_PROVEN|RESTORE_ALL_NODES_PROVEN|ALL_CHILD_ACTION_KEYS_EMPTY|ALL_REMAINING_BUDGET_POSITIVE|REMAINING_BUDGETS|CHECK |NODES_PAYLOAD |RESTORE_ALL_NODE_LOOP |ZERO_ROOT_STATE |FALLBACK_COUNTER_HIT )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    COMPLETE_TREE_SINGLETON_ZERO_EVENT_ROOTS_WITH_POSITIVE_BUDGET_AND_EMPTY_CHILD_ACTIONS_PROVEN)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=true"
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_GAP_STATE_PROVEN=true"
      echo "NEXT=R46_R14_R4_R3_TRACE_REAL_ZERO_EVENT_ROOT_LEGAL_ACTION_GENERATION_PACKING_GATE_AND_EXPANSION_BRANCH"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_STATUS=PASS"
      ;;
    COMPLETE_TREE_SINGLETON_ZERO_EVENT_ROOTS_PROVEN_EXPANSION_GATE_STATE_REQUIRES_FIELD_LEVEL_TRACE)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=true"
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_GAP_STATE_PROVEN=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_EXPANSION_STATE_FIELDS"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_STATUS=PASS_PARTIAL"
      ;;
    *)
      echo "R46_R14_ZERO_EVENT_ROOT_COMPLETE_TREE_SINGLETON_PROVEN=false"
      echo "NEXT=R46_R14_R4_R2_R2_R1_TRACE_NODES_PAYLOAD_HELPER_CALL_CHAIN"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
