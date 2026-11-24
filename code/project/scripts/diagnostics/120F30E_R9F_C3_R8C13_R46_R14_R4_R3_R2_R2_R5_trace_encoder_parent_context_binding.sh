#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R5"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_encoder_parent_context_binding_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r2_r5_parent_context_binding.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r2_r5_details.txt"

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

LATEST_R224="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R4_replay_restored_root_encoder_*'
)"
[ -n "${LATEST_R224:-}" ] && [ -d "$LATEST_R224" ] \
  || fail 2 "R46_R14_R4_R3_R2_R2_R4_RUN_DIR_NOT_FOUND"

R224_REPORT="$LATEST_R224/r46_r14_r4_r3_r2_r2_r1_restored_root_encoder.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R224_REPORT" "$EXECUTOR" "$RESUMABLE" "$SNAPSHOT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R224_REPORT" "$EXECUTOR" "$RESUMABLE" \
  "$SNAPSHOT" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import os
import pathlib
import re
import sys

P=pathlib.Path(sys.argv[1]).resolve()
R224_REPORT=pathlib.Path(sys.argv[2]).resolve()
EXECUTOR=pathlib.Path(sys.argv[3]).resolve()
RESUMABLE=pathlib.Path(sys.argv[4]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[5]).resolve()
RUNNER=pathlib.Path(sys.argv[6]).resolve()

def obj(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def parents(tree):
    out={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[child]=parent
    return out

def enclosing_function(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_class(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.ClassDef):
            return cur
    return None

def call_name(node):
    if not isinstance(node,ast.Call):
        return ""
    try:
        return ast.unparse(node.func)
    except Exception:
        return ""

def get_function(tree,name):
    return next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==name
        ),
        None,
    )

def get_class(tree,name):
    return next(
        (
            node for node in ast.walk(tree)
            if isinstance(node,ast.ClassDef) and node.name==name
        ),
        None,
    )

def project_py_files():
    rows=[]
    for root in (P/"src"/"foldbindrl", P/"scripts"):
        if root.exists():
            rows.extend(root.rglob("*.py"))
    return sorted(set(path.resolve() for path in rows))

def assignments_before(fn,source,target_text,before_line):
    rows=[]
    for node in ast.walk(fn):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        line=getattr(node,"lineno",10**9)
        if line>=before_line:
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            if src(source,target)==target_text:
                rows.append({
                    "line":line,
                    "target":target_text,
                    "value":None if node.value is None else src(source,node.value),
                    "statement":src(source,node),
                })
    return sorted(rows,key=lambda row:row["line"])

def resolve_argument(call,param_names,param_name):
    for kw in call.keywords:
        if kw.arg==param_name:
            return {
                "mode":"KEYWORD",
                "expression_node":kw.value,
            }
    if param_name in param_names:
        idx=param_names.index(param_name)
        if idx<len(call.args):
            return {
                "mode":"POSITIONAL",
                "expression_node":call.args[idx],
            }
    return None

def expression_provenance(fn,source,expression,line):
    text=src(source,expression)
    rows=[{
        "depth":0,
        "expression":text,
        "line":getattr(expression,"lineno",line),
    }]
    seen={text}
    current=text
    for depth in range(1,8):
        # direct local alias
        if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*",current):
            candidates=assignments_before(fn,source,current,line)
            if not candidates:
                break
            selected=candidates[-1]
            current=str(selected["value"])
            if current in seen:
                break
            seen.add(current)
            rows.append({
                "depth":depth,
                "expression":current,
                "assignment_line":selected["line"],
                "assignment_target":selected["target"],
            })
            continue
        # self.attr assignments inside same class method are not necessarily local;
        # preserve exact expression and stop.
        break
    return rows

def function_signature(fn,source):
    args=[
        arg.arg for arg in fn.args.args
        if arg.arg!="self"
    ]
    args += [arg.arg for arg in fn.args.kwonlyargs]
    return args

def tree_attr_inventory(source_path,class_name):
    source=source_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    cls=get_class(tree,class_name)
    rows=[]
    if cls is None:
        return rows
    for fn in cls.body:
        if not isinstance(fn,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        for node in ast.walk(fn):
            if not isinstance(node,(ast.Assign,ast.AnnAssign)):
                continue
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            for target in targets:
                target_text=src(source,target)
                if target_text.startswith("self."):
                    rows.append({
                        "function":fn.name,
                        "line":node.lineno,
                        "target":target_text,
                        "value":None if node.value is None else src(source,node.value),
                    })
    return rows

r224=obj(R224_REPORT)
if r224.get("classification")!="RESTORED_ROOT_ENCODER_REPLAY_NOT_EXACT_FOR_ALL_10_ROOTS":
    raise RuntimeError(
        "R2_R2_R4 classification differs: "
        +str(r224.get("classification"))
    )

errors=r224.get("restore_errors") or {}
if len(errors)!=10:
    raise RuntimeError(f"expected 10 replay errors, got {len(errors)}")
if not all(
    "encoder.encode required args unresolved: parent_sequence,context" in str(value)
    for value in errors.values()
):
    raise RuntimeError("R2_R2_R4 errors differ from parent_sequence/context binding failure")

# Exact encode signature.
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
encode_fn=get_function(exe_tree,"encode")
if encode_fn is None:
    raise RuntimeError("DynamicPackingSampleEncoder.encode not found")

encode_params=function_signature(encode_fn,exe_source)
if "parent_sequence" not in encode_params or "context" not in encode_params:
    raise RuntimeError(
        "encode signature no longer requires expected binding names: "
        +json.dumps(encode_params)
    )

# Search project for encode call sites that explicitly bind parent_sequence/context.
call_sites=[]
for path in project_py_files():
    try:
        if path.stat().st_size>5_000_000:
            continue
        source=path.read_text(encoding="utf-8",errors="ignore")
        if ".encode(" not in source:
            continue
        tree=ast.parse(source)
        pmap=parents(tree)
    except Exception:
        continue

    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        if not isinstance(node.func,ast.Attribute) or node.func.attr!="encode":
            continue

        bound={}
        for param in ("parent_sequence","context","node","initial_sample","initial_budget"):
            result=resolve_argument(node,encode_params,param)
            if result is None:
                continue
            expression=result["expression_node"]
            bound[param]={
                "mode":result["mode"],
                "expression":src(source,expression),
            }

        if not (
            "parent_sequence" in bound
            or "context" in bound
        ):
            continue

        fn=enclosing_function(node,pmap)
        cls=enclosing_class(node,pmap)
        if fn is None:
            continue

        provenance={}
        for param,row in bound.items():
            result=resolve_argument(node,encode_params,param)
            provenance[param]=expression_provenance(
                fn,source,result["expression_node"],node.lineno
            )

        call_sites.append({
            "path":str(path),
            "line":node.lineno,
            "function":fn.name,
            "class":None if cls is None else cls.name,
            "receiver":src(source,node.func.value),
            "call":src(source,node)[:12000],
            "bound_arguments":bound,
            "provenance":provenance,
        })

# Rank sites that bind BOTH missing args and are in production MCTS sources.
for row in call_sites:
    score=0
    if "parent_sequence" in row["bound_arguments"]:
        score+=100
    if "context" in row["bound_arguments"]:
        score+=100
    if "/src/foldbindrl/mcts/" in row["path"]:
        score+=50
    if row["path"].endswith("resumable_search_wave.py"):
        score+=40
    if row["path"].endswith("packing_puct_executor.py"):
        score+=30
    row["score"]=score

call_sites.sort(key=lambda row:(-row["score"],row["path"],row["line"]))
top_score=call_sites[0]["score"] if call_sites else None
top_sites=[
    row for row in call_sites
    if row["score"]==top_score
] if top_score is not None else []

unique_production_binding=(
    len(top_sites)==1
    and "parent_sequence" in top_sites[0]["bound_arguments"]
    and "context" in top_sites[0]["bound_arguments"]
)

# Inspect executor/tree attributes that can carry context.
tree_attrs=tree_attr_inventory(EXECUTOR,"PackingPUCTTree")
context_like_tree_attrs=[
    row for row in tree_attrs
    if re.search(
        r"(context|task|verified|root_record|target)",
        row["target"]+" "+str(row["value"]),
        re.I,
    )
]

# Inspect resumable search executor/caller attributes similarly.
res_source=RESUMABLE.read_text(encoding="utf-8",errors="ignore")
res_tree=ast.parse(res_source)
res_classes=[
    node.name for node in ast.walk(res_tree)
    if isinstance(node,ast.ClassDef)
]
res_attr_inventory=[]
for class_name in res_classes:
    res_attr_inventory.extend(
        {
            "class":class_name,
            **row,
        }
        for row in tree_attr_inventory(RESUMABLE,class_name)
    )
context_like_res_attrs=[
    row for row in res_attr_inventory
    if re.search(
        r"(context|encoder|tree|sample|root|parent)",
        row["target"]+" "+str(row["value"]),
        re.I,
    )
]

# Runner construction wiring for executor/search objects.
run_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
run_tree=ast.parse(run_source)
run_pmap=parents(run_tree)
runner_constructor_calls=[]
for node in ast.walk(run_tree):
    if not isinstance(node,ast.Call):
        continue
    name=call_name(node).split(".")[-1]
    if re.search(
        r"(Search|Executor|DynamicPackingSampleEncoder|PackingPUCTTree)",
        name,
    ):
        fn=enclosing_function(node,run_pmap)
        runner_constructor_calls.append({
            "line":node.lineno,
            "function":None if fn is None else fn.name,
            "name":name,
            "call":src(run_source,node)[:12000],
            "keywords":{
                kw.arg:src(run_source,kw.value)
                for kw in node.keywords
                if kw.arg is not None
            },
        })

if unique_production_binding:
    classification="EXACT_ENCODER_PARENT_SEQUENCE_AND_CONTEXT_BINDING_RESOLVED"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R6_REPLAY_10_ROOT_ENCODER_WITH_EXACT_"
        "PARENT_SEQUENCE_AND_CONTEXT_BINDING"
    )
elif call_sites:
    classification="ENCODER_PARENT_CONTEXT_BINDING_CANDIDATES_FOUND_NOT_UNIQUE"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R6_DISAMBIGUATE_PRODUCTION_ENCODER_CALLER"
    )
else:
    classification="ENCODER_PARENT_CONTEXT_BINDING_CALL_SITE_NOT_FOUND"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R6_TRACE_ENCODER_WRAPPER_OR_PARTIAL_CALL"
    )

checks={
    "r2_r2_r4_failure_exact_parent_sequence_context":True,
    "encode_parent_sequence_parameter_present":"parent_sequence" in encode_params,
    "encode_context_parameter_present":"context" in encode_params,
    "encoder_call_site_found":bool(call_sites),
    "top_production_binding_unique":unique_production_binding,
    "tree_context_like_attributes_found":bool(context_like_tree_attrs),
    "resumable_context_like_attributes_found":bool(context_like_res_attrs),
    "runner_constructor_wiring_found":bool(runner_constructor_calls),
    "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
}

print(json.dumps({
    "contract":"r46-r14-r4-r3-r2-r2-r5-encoder-parent-context-binding-v1",
    "audit_mode":"READ_ONLY_ENCODER_PARENT_SEQUENCE_CONTEXT_CALLER_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "encode_parameters":encode_params,
    "call_sites":call_sites,
    "top_sites":top_sites,
    "tree_context_like_attributes":context_like_tree_attrs,
    "resumable_context_like_attributes":context_like_res_attrs,
    "runner_constructor_calls":runner_constructor_calls,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
},indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("ENCODE_PARAMETERS="+json.dumps(d["encode_parameters"]))

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["top_sites"][:8]:
    print(
        "TOP_ENCODER_CALL "
        f"path={row['path']} line={row['line']} "
        f"class={row['class']} function={row['function']} "
        f"receiver={row['receiver']} "
        f"args={json.dumps(row['bound_arguments'],sort_keys=True)}"
    )
    for param,trace in sorted(row["provenance"].items()):
        for step in trace[:8]:
            print(
                "ARG_PROVENANCE "
                f"param={param} depth={step['depth']} "
                f"expression={str(step['expression']).replace(chr(10),' ')[:2600]}"
            )

for row in d["tree_context_like_attributes"][:30]:
    print(
        "TREE_CONTEXT_ATTR "
        f"function={row['function']} line={row['line']} "
        f"target={row['target']} "
        f"value={str(row['value']).replace(chr(10),' ')[:2600]}"
    )

for row in d["resumable_context_like_attributes"][:30]:
    print(
        "RESUMABLE_ATTR "
        f"class={row['class']} function={row['function']} line={row['line']} "
        f"target={row['target']} "
        f"value={str(row['value']).replace(chr(10),' ')[:2600]}"
    )

for row in d["runner_constructor_calls"][:20]:
    print(
        "RUNNER_CONSTRUCTOR "
        f"line={row['line']} name={row['name']} "
        f"keywords={json.dumps(row['keywords'],sort_keys=True)}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R2_R5_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_ENCODER_PARENT_SEQUENCE_CONTEXT_CALLER_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|ENCODE_PARAMETERS|CHECK |TOP_ENCODER_CALL |ARG_PROVENANCE |TREE_CONTEXT_ATTR |RESUMABLE_ATTR |RUNNER_CONSTRUCTOR )' \
    "$DETAILS" || true

  echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R5_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
