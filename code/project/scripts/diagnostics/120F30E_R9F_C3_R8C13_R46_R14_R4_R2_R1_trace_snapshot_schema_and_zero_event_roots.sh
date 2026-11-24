#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_snapshot_schema_${STAMP}"
REPORT="$OUT/r46_r14_r4_r2_r1_snapshot_schema.json"
DETAILS="$OUT/r46_r14_r4_r2_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_TREE_AUDIT="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_R2_audit_tree_depth_and_cumulative_mutations_*' \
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

[ -n "${LATEST_TREE_AUDIT:-}" ] && [ -d "$LATEST_TREE_AUDIT" ] \
  || fail 2 "R46_R14_R4_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"

TREE_REPORT="$LATEST_TREE_AUDIT/r46_r14_r4_r2_tree_depth_mutations.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
PRE="$LATEST_EXEC/preflight.json"
POST="$LATEST_EXEC/post_execution_audit.json"

for f in "$TREE_REPORT" "$PERSIST_REPORT" "$PRE" "$POST"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$TREE_REPORT" "$PERSIST_REPORT" "$PRE" "$POST" \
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
TREE_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
PRE=pathlib.Path(sys.argv[4]).resolve()
POST=pathlib.Path(sys.argv[5]).resolve()

CONTRACT="packing-puct-tree-snapshot-v1"
AA=set("ACDEFGHIKLMNPQRSTVWY")

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def is_seq(value:Any)->bool:
    if not isinstance(value,str):
        return False
    s=value.strip().upper()
    return 5 <= len(s) <= 1000 and set(s) <= AA

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def scalar_map(value:Any,prefix="",depth=0,max_depth=8):
    result={}
    if depth>max_depth:
        return result
    if isinstance(value,dict):
        for key,child in value.items():
            path=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                result[path]=child
            elif isinstance(child,(dict,list)):
                result.update(
                    scalar_map(child,path,depth+1,max_depth)
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            path=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                result[path]=child
            elif isinstance(child,(dict,list)):
                result.update(
                    scalar_map(child,path,depth+1,max_depth)
                )
    return result

def changed_scalars(before:dict,after:dict):
    b=scalar_map(before)
    a=scalar_map(after)
    keys=sorted(set(b)|set(a))
    rows=[]
    interest=re.compile(
        r"(visit|value_sum|q_value|prior|child|expand|node|depth|"
        r"terminal|action|sequence|state|count|virtual|backup)",
        re.I,
    )
    for key in keys:
        bv=b.get(key,"<MISSING>")
        av=a.get(key,"<MISSING>")
        if bv==av:
            continue
        if not interest.search(key):
            continue
        rows.append({
            "path":key,
            "before":bv,
            "after":av,
        })
    return rows

def compact_shape(value:Any,depth=0,max_depth=4):
    if depth>max_depth:
        return {"type":type(value).__name__}
    if isinstance(value,dict):
        return {
            "type":"dict",
            "len":len(value),
            "keys":sorted(map(str,value.keys()))[:100],
            "children":{
                str(key):compact_shape(child,depth+1,max_depth)
                for key,child in list(value.items())[:30]
                if isinstance(child,(dict,list))
            },
        }
    if isinstance(value,list):
        item_types=sorted(set(type(x).__name__ for x in value))
        return {
            "type":"list",
            "len":len(value),
            "item_types":item_types,
            "sample_items":[
                compact_shape(x,depth+1,max_depth)
                for x in value[:3]
                if isinstance(x,(dict,list))
            ],
        }
    return {
        "type":type(value).__name__,
        "value_preview":str(value)[:200],
    }

def find_node_like_collections(document):
    rows=[]
    def rec(value,path=""):
        if isinstance(value,list):
            dicts=[x for x in value if isinstance(x,dict)]
            if dicts and len(dicts)==len(value):
                keys=sorted(set().union(*(x.keys() for x in dicts)))
                seq_fields=[]
                id_fields=[]
                parent_fields=[]
                depth_fields=[]
                for idx,item in enumerate(dicts[:50]):
                    for key,child in item.items():
                        low=str(key).lower()
                        if is_seq(child):
                            seq_fields.append(str(key))
                        if low in {
                            "node_id","state_id","tree_node_id","id","key"
                        }:
                            id_fields.append(str(key))
                        if "parent" in low:
                            parent_fields.append(str(key))
                        if "depth" in low:
                            depth_fields.append(str(key))
                rows.append({
                    "path":path or "<root>",
                    "container_type":"list",
                    "record_count":len(value),
                    "keys":keys[:120],
                    "sequence_fields":sorted(set(seq_fields)),
                    "id_fields":sorted(set(id_fields)),
                    "parent_fields":sorted(set(parent_fields)),
                    "depth_fields":sorted(set(depth_fields)),
                })
            for idx,child in enumerate(value):
                if isinstance(child,(dict,list)):
                    rec(child,f"{path}[{idx}]")
        elif isinstance(value,dict):
            mapping_values=[
                x for x in value.values()
                if isinstance(x,dict)
            ]
            if mapping_values and len(mapping_values)==len(value):
                keys=sorted(
                    set().union(*(x.keys() for x in mapping_values))
                )
                rows.append({
                    "path":path or "<root>",
                    "container_type":"mapping",
                    "record_count":len(value),
                    "keys":keys[:120],
                    "sequence_fields":[],
                    "id_fields":["<mapping_key>"],
                    "parent_fields":[
                        key for key in keys
                        if "parent" in str(key).lower()
                    ],
                    "depth_fields":[
                        key for key in keys
                        if "depth" in str(key).lower()
                    ],
                })
            for key,child in value.items():
                if isinstance(child,(dict,list)):
                    rec(
                        child,
                        f"{path}.{key}" if path else str(key)
                    )
    rec(document)
    return rows

def find_sequence_scalars(document):
    rows=[]
    for path,value in scalar_map(document,max_depth=8).items():
        if is_seq(value):
            rows.append({
                "path":path,
                "sequence":str(value).strip().upper(),
                "length":len(str(value).strip()),
            })
    return rows

def source_files():
    paths=[]
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if root.exists():
            paths.extend(root.rglob("*.py"))
    return sorted(set(path.resolve() for path in paths))

tree_report=obj(TREE_REPORT)
persist=obj(PERSIST_REPORT)
pre=obj(PRE)
post=obj(POST)

schema_failures=tree_report.get("schema_failures") or {}
failed_roots=set(schema_failures)
if len(failed_roots)!=4:
    raise RuntimeError(
        f"expected 4 unresolved roots, got {len(failed_roots)}"
    )

zero_event_roots=set(persist.get("zero_event_root_ids") or [])
if failed_roots!=zero_event_roots:
    raise RuntimeError(
        "schema-failure roots differ from zero-event roots"
    )

resolved_roots=set(tree_report.get("root_reports") or {})
if len(resolved_roots)!=6:
    raise RuntimeError(
        f"expected 6 resolved roots, got {len(resolved_roots)}"
    )

latest=persist.get("latest_snapshot_by_root") or {}
input_snapshots=pre.get("input_snapshots") or {}
if len(latest)!=10 or len(input_snapshots)!=10:
    raise RuntimeError("10-root snapshot authority incomplete")

root_schema={}
for root in sorted(latest):
    out_row=latest[root]
    out_path=pathlib.Path(out_row["path"]).resolve()
    in_path=pathlib.Path(input_snapshots[root]["path"]).resolve()
    before=obj(in_path)
    after=obj(out_path)

    if before.get("contract")!=CONTRACT or after.get("contract")!=CONTRACT:
        raise RuntimeError(f"snapshot contract differs for {root}")
    if str(after.get("root_id"))!=root:
        raise RuntimeError(f"post snapshot root mismatch: {root}")

    nodes_value=after.get("nodes","<MISSING>")
    before_nodes=before.get("nodes","<MISSING>")

    nodes_type=type(nodes_value).__name__
    before_nodes_type=type(before_nodes).__name__
    if isinstance(nodes_value,(list,dict)):
        nodes_len=len(nodes_value)
    else:
        nodes_len=None
    if isinstance(before_nodes,(list,dict)):
        before_nodes_len=len(before_nodes)
    else:
        before_nodes_len=None

    root_schema[root]={
        "is_schema_failure_root":root in failed_roots,
        "is_zero_event_root":root in zero_event_roots,
        "input_snapshot_path":str(in_path),
        "input_snapshot_sha256":sha(in_path),
        "output_snapshot_path":str(out_path),
        "output_snapshot_sha256":sha(out_path),
        "top_level_keys":sorted(after),
        "input_top_level_keys":sorted(before),
        "nodes_type":nodes_type,
        "nodes_len":nodes_len,
        "input_nodes_type":before_nodes_type,
        "input_nodes_len":before_nodes_len,
        "nodes_shape":
            compact_shape(nodes_value)
            if nodes_value!="<MISSING>"
            else {"type":"MISSING"},
        "node_like_collections":find_node_like_collections(after),
        "sequence_scalars":find_sequence_scalars(after)[:80],
        "changed_search_scalars":changed_scalars(before,after)[:300],
    }

failed_nodes_lens={
    root:root_schema[root]["nodes_len"]
    for root in sorted(failed_roots)
}
resolved_nodes_lens={
    root:root_schema[root]["nodes_len"]
    for root in sorted(resolved_roots)
}

failed_all_singleton_nodes=all(
    value==1 for value in failed_nodes_lens.values()
)
failed_all_nodes_present=all(
    root_schema[root]["nodes_type"] in {"list","dict"}
    for root in failed_roots
)

# Check whether their node-count stayed singleton across the real +32 wave.
failed_singleton_before_and_after=all(
    root_schema[root]["input_nodes_len"]==1
    and root_schema[root]["nodes_len"]==1
    for root in failed_roots
)

failed_changed_search_stats={
    root:len(root_schema[root]["changed_search_scalars"])
    for root in sorted(failed_roots)
}
failed_all_have_changed_search_stats=all(
    value>0 for value in failed_changed_search_stats.values()
)

# ------------------------------------------------------------------
# Trace contract definition, serializer and restorer/restore_tree.
# ------------------------------------------------------------------
contract_hits=[]
serializer_candidates=[]
restore_candidates=[]
node_serialization_candidates=[]
all_paths=source_files()

for path in all_paths:
    try:
        if path.stat().st_size>5_000_000:
            continue
        source=path.read_text(encoding="utf-8",errors="ignore")
        tree=ast.parse(source)
    except Exception:
        continue

    if CONTRACT in source:
        lines=source.splitlines()
        for line_no,line in enumerate(lines,1):
            if CONTRACT not in line:
                continue
            contract_hits.append({
                "path":str(path),
                "line":line_no,
                "excerpt":"\n".join(
                    f"{n}:{lines[n-1]}"
                    for n in range(
                        max(1,line_no-3),
                        min(len(lines),line_no+4)+1,
                    )
                ),
            })

    for node in ast.walk(tree):
        if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        fn_source=src(source,node)
        low_name=node.name.lower()
        low_source=fn_source.lower()

        if (
            ("snapshot" in low_name or "serial" in low_name or "to_dict" in low_name)
            and (
                '"nodes"' in fn_source
                or "'nodes'" in fn_source
                or "nodes=" in fn_source
                or ".nodes" in fn_source
            )
        ):
            serializer_candidates.append({
                "path":str(path),
                "function":node.name,
                "line":node.lineno,
                "source":fn_source[:24000],
            })

        if (
            "restore" in low_name
            and (
                "tree" in low_name
                or CONTRACT in fn_source
                or '"nodes"' in fn_source
                or "'nodes'" in fn_source
            )
        ):
            restore_candidates.append({
                "path":str(path),
                "function":node.name,
                "line":node.lineno,
                "source":fn_source[:24000],
            })

        if (
            (
                "for " in fn_source
                and (
                    ".nodes" in fn_source
                    or '["nodes"]' in fn_source
                    or "['nodes']" in fn_source
                )
            )
            and (
                "snapshot" in low_source
                or "serial" in low_source
                or "to_dict" in low_source
                or CONTRACT in fn_source
            )
        ):
            node_serialization_candidates.append({
                "path":str(path),
                "function":node.name,
                "line":node.lineno,
                "source":fn_source[:24000],
            })

# Deduplicate source candidate rows.
def dedupe(rows):
    seen=set()
    out=[]
    for row in rows:
        key=(row["path"],row["function"],row["line"])
        if key in seen:
            continue
        seen.add(key)
        out.append(row)
    return out

serializer_candidates=dedupe(serializer_candidates)
restore_candidates=dedupe(restore_candidates)
node_serialization_candidates=dedupe(node_serialization_candidates)

# Fail-closed static inference: serializer is "all nodes" only if source clearly
# iterates over a tree/node collection without event/terminal filtering in the
# same function.
serializer_all_nodes_rows=[]
serializer_filtered_rows=[]
for row in serializer_candidates:
    s=row["source"]
    low=s.lower()

    iter_all=bool(re.search(
        r"for\s+\w+\s+in\s+(?:self\.)?(?:tree\.)?nodes"
        r"|for\s+\w+\s+in\s+(?:self\.)?_nodes"
        r"|for\s+\w+\s+in\s+nodes\.values\(\)"
        r"|for\s+\w+\s+in\s+\w+\.nodes\.values\(\)",
        s,
    ))
    writes_nodes=(
        '"nodes"' in s or "'nodes'" in s
    )
    filter_signal=bool(re.search(
        r"if\s+.*(?:terminal|event|backup|candidate)",
        low,
    ))

    if iter_all and writes_nodes and not filter_signal:
        serializer_all_nodes_rows.append(row)
    if writes_nodes and filter_signal:
        serializer_filtered_rows.append(row)

serializer_all_nodes_proven=len(serializer_all_nodes_rows)>0

# ------------------------------------------------------------------
# Exact singleton node inspection for the four unresolved roots.
# ------------------------------------------------------------------
singleton_node_details={}
for root in sorted(failed_roots):
    path=pathlib.Path(latest[root]["path"])
    document=obj(path)
    nodes=document.get("nodes")

    records=[]
    if isinstance(nodes,list):
        records=[
            {"container_key":str(idx),"record":value}
            for idx,value in enumerate(nodes)
            if isinstance(value,dict)
        ]
    elif isinstance(nodes,dict):
        records=[
            {"container_key":str(key),"record":value}
            for key,value in nodes.items()
            if isinstance(value,dict)
        ]

    compact=[]
    for item in records[:20]:
        record=item["record"]
        scalars=scalar_map(record,max_depth=5)
        compact.append({
            "container_key":item["container_key"],
            "keys":sorted(record),
            "sequence_fields":{
                key:value
                for key,value in scalars.items()
                if is_seq(value)
            },
            "visit_fields":{
                key:value
                for key,value in scalars.items()
                if re.search(
                    r"(visit|value_sum|q_value|count|backup|virtual)",
                    key,re.I,
                )
                and isinstance(value,(int,float))
                and not isinstance(value,bool)
            },
            "id_parent_depth_fields":{
                key:value
                for key,value in scalars.items()
                if re.search(
                    r"(node_id|parent|depth|state_id|tree_node_id)",
                    key,re.I,
                )
            },
        })
    singleton_node_details[root]=compact

# ------------------------------------------------------------------
# Classification.
# ------------------------------------------------------------------
if (
    failed_all_singleton_nodes
    and failed_singleton_before_and_after
    and serializer_all_nodes_proven
):
    classification=(
        "ZERO_EVENT_ROOTS_REMAIN_SINGLETON_COMPLETE_TREES_AFTER_32_"
        "SIMULATIONS_EXPANSION_GAP_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_LEGAL_ACTION_AND_"
        "EXPANSION_GATE_ON_REAL_STATE"
    )
elif (
    failed_all_singleton_nodes
    and failed_singleton_before_and_after
    and not serializer_all_nodes_proven
):
    classification=(
        "ZERO_EVENT_ROOTS_SERIALIZE_AS_SINGLETON_NODES_BUT_COMPLETE_TREE_"
        "SERIALIZATION_SCOPE_NOT_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R2_R2_TRACE_EXACT_SNAPSHOT_SERIALIZER_AND_"
        "RESTORE_TREE_CONTRACT"
    )
elif failed_all_nodes_present and not failed_all_singleton_nodes:
    classification=(
        "FOUR_UNRESOLVED_ROOTS_HAVE_MULTI_NODE_SNAPSHOTS_PREVIOUS_PARSER_"
        "SCHEMA_MISMATCH_PROVEN"
    )
    next_action=(
        "R46_R14_R4_R2_R2_REBUILD_DEPTH_AUDIT_WITH_EXACT_NODE_SCHEMA"
    )
else:
    classification=(
        "FOUR_ZERO_EVENT_ROOT_NODE_SCHEMA_OR_SERIALIZER_SCOPE_STILL_"
        "UNRESOLVED"
    )
    next_action=(
        "R46_R14_R4_R2_R2_TRACE_EXACT_SNAPSHOT_SERIALIZER_AND_NODE_SCHEMA"
    )

checks={
    "four_schema_failure_roots_exact":
        len(failed_roots)==4,
    "schema_failures_equal_zero_event_roots":
        failed_roots==zero_event_roots,
    "six_previously_resolved_roots_exact":
        len(resolved_roots)==6,
    "all_10_post_search_snapshots_present":
        len(latest)==10,
    "failed_roots_nodes_field_present":
        failed_all_nodes_present,
    "failed_roots_all_singleton_nodes":
        failed_all_singleton_nodes,
    "failed_roots_singleton_before_and_after":
        failed_singleton_before_and_after,
    "failed_roots_all_have_changed_search_stats":
        failed_all_have_changed_search_stats,
    "snapshot_serializer_all_nodes_proven":
        serializer_all_nodes_proven,
}

report={
    "contract":"r46-r14-r4-r2-r1-snapshot-schema-trace-v1",
    "audit_mode":"READ_ONLY_REAL_SNAPSHOT_SCHEMA_AND_SERIALIZER_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "failed_root_ids":sorted(failed_roots),
    "resolved_root_ids":sorted(resolved_roots),
    "failed_nodes_lens":failed_nodes_lens,
    "resolved_nodes_lens":resolved_nodes_lens,
    "failed_changed_search_scalar_counts":
        failed_changed_search_stats,
    "root_schema":root_schema,
    "singleton_node_details":singleton_node_details,
    "contract_hits":contract_hits,
    "serializer_candidates":serializer_candidates,
    "restore_candidates":restore_candidates,
    "node_serialization_candidates":node_serialization_candidates,
    "serializer_all_nodes_rows":serializer_all_nodes_rows,
    "serializer_filtered_rows":serializer_filtered_rows,
    "serializer_all_nodes_proven":serializer_all_nodes_proven,
    "previous_global_proof":{
        "global_max_depth":
            tree_report.get("global_metrics",{}).get(
                "global_max_depth"
            ),
        "global_max_hamming_from_root":
            tree_report.get("global_metrics",{}).get(
                "global_max_hamming_from_root"
            ),
        "global_edge_hamming_distribution":
            tree_report.get("global_metrics",{}).get(
                "global_edge_hamming_distribution"
            ),
        "single_substitution_edge_contract_proven":
            tree_report.get("checks",{}).get(
                "single_substitution_edge_contract_proven"
            ),
        "multi_step_depth_proven":
            tree_report.get("checks",{}).get(
                "multi_step_depth_proven"
            ),
        "multi_residue_cumulative_mutation_proven":
            tree_report.get("checks",{}).get(
                "multi_residue_cumulative_mutation_proven"
            ),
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

print("SNAPSHOT_SCHEMA_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print(
    "SERIALIZER_ALL_NODES_PROVEN="
    +str(bool(d["serializer_all_nodes_proven"])).lower()
)
print(
    "FAILED_ROOT_IDS="
    +",".join(d["failed_root_ids"])
)
print(
    "RESOLVED_ROOT_IDS="
    +",".join(d["resolved_root_ids"])
)
print(
    "FAILED_NODES_LENS="
    +json.dumps(d["failed_nodes_lens"],sort_keys=True)
)
print(
    "RESOLVED_NODES_LENS="
    +json.dumps(d["resolved_nodes_lens"],sort_keys=True)
)
print(
    "FAILED_CHANGED_SEARCH_SCALAR_COUNTS="
    +json.dumps(
        d["failed_changed_search_scalar_counts"],
        sort_keys=True,
    )
)
prev=d["previous_global_proof"]
print("PREVIOUS_GLOBAL_MAX_DEPTH="+str(prev["global_max_depth"]))
print(
    "PREVIOUS_GLOBAL_MAX_HAMMING="
    +str(prev["global_max_hamming_from_root"])
)
print(
    "PREVIOUS_GLOBAL_EDGE_HAMMING="
    +json.dumps(
        prev["global_edge_hamming_distribution"],
        sort_keys=True,
    )
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root in d["failed_root_ids"]:
    row=d["root_schema"][root]
    print(
        "FAILED_ROOT_SCHEMA "
        f"root_id={root} "
        f"input_nodes_type={row['input_nodes_type']} "
        f"input_nodes_len={row['input_nodes_len']} "
        f"output_nodes_type={row['nodes_type']} "
        f"output_nodes_len={row['nodes_len']} "
        f"changed_search_scalars={len(row['changed_search_scalars'])}"
    )
    for coll in row["node_like_collections"][:12]:
        print(
            "NODE_COLLECTION "
            f"root_id={root} "
            f"path={coll['path']} "
            f"type={coll['container_type']} "
            f"records={coll['record_count']} "
            f"keys={','.join(coll['keys'][:20])}"
        )
    for change in row["changed_search_scalars"][:20]:
        print(
            "SEARCH_SCALAR_CHANGE "
            f"root_id={root} "
            f"path={change['path']} "
            f"before={change['before']} "
            f"after={change['after']}"
        )

for row in d["serializer_all_nodes_rows"][:10]:
    print(
        "SERIALIZER_ALL_NODES "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']}"
    )

for row in d["restore_candidates"][:10]:
    print(
        "RESTORE_CANDIDATE "
        f"path={row['path']} "
        f"function={row['function']} "
        f"line={row['line']}"
    )

for row in d["contract_hits"][:12]:
    print(
        "CONTRACT_HIT "
        f"path={row['path']} line={row['line']}"
    )
PY

CLASSIFICATION="$(
  grep '^SNAPSHOT_SCHEMA_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R2_R1_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_REAL_SNAPSHOT_SCHEMA_AND_SERIALIZER_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(SNAPSHOT_SCHEMA_CLASSIFICATION|NEXT_ACTION|SERIALIZER_ALL_NODES_PROVEN|FAILED_ROOT_IDS|RESOLVED_ROOT_IDS|FAILED_NODES_LENS|RESOLVED_NODES_LENS|FAILED_CHANGED_SEARCH_SCALAR_COUNTS|PREVIOUS_GLOBAL_MAX_DEPTH|PREVIOUS_GLOBAL_MAX_HAMMING|PREVIOUS_GLOBAL_EDGE_HAMMING|CHECK |FAILED_ROOT_SCHEMA |NODE_COLLECTION |SEARCH_SCALAR_CHANGE |SERIALIZER_ALL_NODES |RESTORE_CANDIDATE |CONTRACT_HIT )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    ZERO_EVENT_ROOTS_REMAIN_SINGLETON_COMPLETE_TREES_AFTER_32_SIMULATIONS_EXPANSION_GAP_PROVEN)
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_READY=false"
      echo "NEXT=R46_R14_R4_R3_TRACE_ZERO_EVENT_ROOT_LEGAL_ACTION_AND_EXPANSION_GATE_ON_REAL_STATE"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R1_STATUS=PASS_BUG_PROVEN"
      ;;
    FOUR_UNRESOLVED_ROOTS_HAVE_MULTI_NODE_SNAPSHOTS_PREVIOUS_PARSER_SCHEMA_MISMATCH_PROVEN)
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_READY=LIKELY_TRUE"
      echo "NEXT=R46_R14_R4_R2_R2_REBUILD_DEPTH_AUDIT_WITH_EXACT_NODE_SCHEMA"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R1_STATUS=PASS_SCHEMA_CAUSE_PROVEN"
      ;;
    *)
      echo "R46_R14_ZERO_EVENT_ROOT_EXPANSION_READY=UNRESOLVED"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R2_R1_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
