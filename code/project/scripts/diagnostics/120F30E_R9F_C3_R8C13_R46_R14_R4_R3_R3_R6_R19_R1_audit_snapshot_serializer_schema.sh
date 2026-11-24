#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R19_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_snapshot_serializer_schema_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r19_r1_snapshot_schema.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r19_r1_details.txt"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_SNAPSHOT_SHA="695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

for f in "$EXECUTOR" "$SNAPSHOT" "$SEARCH" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "ROLLBACK_EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SNAPSHOT" | awk '{print $1}')" = "$EXPECTED_SNAPSHOT_SHA" ] \
  || fail 2 "ROLLBACK_SNAPSHOT_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "ROLLBACK_SEARCH_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$EXECUTOR" "$SNAPSHOT" "$SEARCH" >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import sys

P=pathlib.Path(sys.argv[1]).resolve()
EXECUTOR=pathlib.Path(sys.argv[2]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[3]).resolve()
SEARCH=pathlib.Path(sys.argv[4]).resolve()

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_SNAPSHOT_SHA="695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")
    return source,tree

def seg(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

for path,expected,label in (
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (SNAPSHOT,EXPECTED_SNAPSHOT_SHA,"snapshot"),
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs after rollback")

source,tree=parse(SNAPSHOT)

functions=[]
for node in tree.body:
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        text=seg(source,node)
        functions.append({
            "name":node.name,
            "line":node.lineno,
            "end_line":node.end_lineno,
            "contains_node_id":"node_id" in text,
            "contains_children":"children" in text,
            "contains_searchnode":"SearchNode(" in text,
            "contains_nodes_key":'"nodes"' in text or "'nodes'" in text,
            "contains_terminal_packings":
                "terminal_compatible_packing_fingerprints" in text,
            "contains_provider_binding":"packing_provider_id" in text,
            "text":text[:32000],
        })

serializer_candidates=[
    row for row in functions
    if (
        row["contains_node_id"]
        and row["contains_children"]
        and row["contains_terminal_packings"]
    )
]

restore_candidates=[
    row for row in functions
    if row["contains_searchnode"]
]

dict_nodes=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Dict):
        continue
    keys=[]
    for key in node.keys:
        if isinstance(key,ast.Constant) and isinstance(key.value,str):
            keys.append(key.value)
        else:
            keys.append(None)
    interesting=[
        value for value in keys
        if value in (
            "node_id",
            "children",
            "nodes",
            "terminal_compatible_packing_fingerprints",
            "packing_provider_id",
            "search_workplan_sha256",
            "checkpoint_sha256",
        )
    ]
    if interesting:
        dict_nodes.append({
            "line":node.lineno,
            "end_line":node.end_lineno,
            "keys":keys,
            "interesting_keys":interesting,
            "text":seg(source,node)[:24000],
        })

dict_nodes.sort(key=lambda row:(row["line"],row["end_line"]))

calls=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Call):
        continue
    try:
        fn=ast.unparse(node.func).split(".")[-1]
    except Exception:
        fn=""
    if fn!="SearchNode":
        continue
    calls.append({
        "line":node.lineno,
        "end_line":node.end_lineno,
        "keywords":[kw.arg for kw in node.keywords],
        "text":seg(source,node)[:24000],
    })

returns=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Return) or node.value is None:
        continue
    text=seg(source,node)
    if any(token in text for token in (
        "node_id",
        "children",
        "terminal_compatible_packing_fingerprints",
        "nodes",
    )):
        returns.append({
            "line":node.lineno,
            "end_line":node.end_lineno,
            "value_type":type(node.value).__name__,
            "text":text[:24000],
        })

assignments=[]
for node in ast.walk(tree):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    text=seg(source,node)
    if any(token in text for token in (
        "node_id",
        "children",
        "terminal_compatible_packing_fingerprints",
        '"nodes"',
        "'nodes'",
    )):
        assignments.append({
            "line":node.lineno,
            "end_line":node.end_lineno,
            "kind":type(node).__name__,
            "text":text[:24000],
        })

provider_binding=[]
for idx,line in enumerate(source.splitlines(),1):
    if any(token in line for token in (
        "packing_provider_id",
        "provider_id",
        "search_workplan_sha256",
        "checkpoint_sha256",
        "static_geometry",
        "geometry_fingerprint",
    )):
        provider_binding.append({
            "line":idx,
            "text":line.strip(),
        })

# Parent function ownership for interesting AST rows.
parent={}
for p in ast.walk(tree):
    for child in ast.iter_child_nodes(p):
        parent[child]=p

def owner(node):
    cur=node
    while cur in parent:
        cur=parent[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur.name
    return None

owned_dicts=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Dict):
        continue
    keys=[]
    for key in node.keys:
        if isinstance(key,ast.Constant) and isinstance(key.value,str):
            keys.append(key.value)
        else:
            keys.append(None)
    if any(k in (
        "node_id",
        "children",
        "nodes",
        "terminal_compatible_packing_fingerprints",
    ) for k in keys):
        owned_dicts.append({
            "owner":owner(node),
            "line":node.lineno,
            "keys":keys,
            "text":seg(source,node)[:20000],
        })

# Stable line excerpts around serializer/restore candidates.
lines=source.splitlines()
excerpts=[]
target_ranges=[]
for row in serializer_candidates+restore_candidates:
    target_ranges.append((row["name"],row["line"],row["end_line"]))
for name,start,end in target_ranges:
    lo=max(1,start-4)
    hi=min(len(lines),end+4)
    excerpts.append({
        "name":name,
        "start":lo,
        "end":hi,
        "lines":[
            {"line":i,"text":lines[i-1]}
            for i in range(lo,hi+1)
        ],
    })

report={
    "contract":"r46-r14-r4-r3-r3-r6-r19-r1-snapshot-schema-audit-v1",
    "audit_mode":"READ_ONLY_SNAPSHOT_SERIALIZER_RESTORE_AST_DISCOVERY",
    "classification":"SNAPSHOT_SERIALIZER_SCHEMA_DISCOVERED_AFTER_R19_ROLLBACK",
    "next_action":"R46_R14_R4_R3_R3_R6_R19_R2_PATCH_NONREPEATING_FRONTIER_USING_DISCOVERED_SNAPSHOT_SCHEMA",
    "checks":{
        "rollback_executor_sha_exact":sha(EXECUTOR)==EXPECTED_EXECUTOR_SHA,
        "rollback_snapshot_sha_exact":sha(SNAPSHOT)==EXPECTED_SNAPSHOT_SHA,
        "rollback_search_sha_exact":sha(SEARCH)==EXPECTED_SEARCH_SHA,
        "snapshot_python_ast_valid":True,
        "snapshot_python_compile_valid":True,
        "serializer_candidate_found":bool(serializer_candidates),
        "restore_searchnode_call_found":bool(calls),
        "provider_binding_lines_found":bool(provider_binding),
        "cuda_hidden":True,
    },
    "functions":functions,
    "serializer_candidates":serializer_candidates,
    "restore_candidates":restore_candidates,
    "searchnode_calls":calls,
    "interesting_dict_nodes":dict_nodes,
    "owned_interesting_dict_nodes":owned_dicts,
    "interesting_returns":returns,
    "interesting_assignments":assignments,
    "provider_binding_lines":provider_binding,
    "candidate_excerpts":excerpts,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY_AUDIT

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

print("SERIALIZER_CANDIDATE_COUNT="+str(len(d["serializer_candidates"])))
print("RESTORE_CANDIDATE_COUNT="+str(len(d["restore_candidates"])))
print("SEARCHNODE_CALL_COUNT="+str(len(d["searchnode_calls"])))
print("INTERESTING_DICT_COUNT="+str(len(d["interesting_dict_nodes"])))
print("INTERESTING_ASSIGNMENT_COUNT="+str(len(d["interesting_assignments"])))
print("INTERESTING_RETURN_COUNT="+str(len(d["interesting_returns"])))

for row in d["serializer_candidates"]:
    print(
        "SERIALIZER_CANDIDATE "
        f"name={row['name']} line={row['line']} end_line={row['end_line']} "
        f"contains_nodes_key={str(bool(row['contains_nodes_key'])).lower()}"
    )

for row in d["restore_candidates"]:
    print(
        "RESTORE_CANDIDATE "
        f"name={row['name']} line={row['line']} end_line={row['end_line']}"
    )

for row in d["searchnode_calls"]:
    print(
        "SEARCHNODE_CALL "
        f"line={row['line']} end_line={row['end_line']} "
        f"keywords={json.dumps(row['keywords'])} "
        f"text={row['text'].replace(chr(10),' ')[:12000]}"
    )

for row in d["owned_interesting_dict_nodes"]:
    print(
        "OWNED_DICT "
        f"owner={row['owner']} line={row['line']} "
        f"keys={json.dumps(row['keys'])} "
        f"text={row['text'].replace(chr(10),' ')[:12000]}"
    )

for row in d["interesting_assignments"]:
    print(
        "SERIALIZER_ASSIGNMENT "
        f"line={row['line']} end_line={row['end_line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:12000]}"
    )

for row in d["interesting_returns"]:
    print(
        "SERIALIZER_RETURN "
        f"line={row['line']} end_line={row['end_line']} "
        f"value_type={row['value_type']} "
        f"text={row['text'].replace(chr(10),' ')[:12000]}"
    )

for row in d["provider_binding_lines"]:
    print(
        "SNAPSHOT_BINDING_LINE "
        f"line={row['line']} text={row['text']}"
    )

for ex in d["candidate_excerpts"]:
    print(
        "CANDIDATE_EXCERPT "
        f"name={ex['name']} start={ex['start']} end={ex['end']}"
    )
    for row in ex["lines"]:
        print(
            "SOURCE_LINE "
            f"name={ex['name']} line={row['line']} text={row['text']}"
        )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R19_R1_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_SNAPSHOT_SERIALIZER_RESTORE_AST_DISCOVERY"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |SERIALIZER_CANDIDATE_COUNT|RESTORE_CANDIDATE_COUNT|SEARCHNODE_CALL_COUNT|INTERESTING_DICT_COUNT|INTERESTING_ASSIGNMENT_COUNT|INTERESTING_RETURN_COUNT|SERIALIZER_CANDIDATE |RESTORE_CANDIDATE |SEARCHNODE_CALL |OWNED_DICT |SERIALIZER_ASSIGNMENT |SERIALIZER_RETURN |SNAPSHOT_BINDING_LINE |CANDIDATE_EXCERPT |SOURCE_LINE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
