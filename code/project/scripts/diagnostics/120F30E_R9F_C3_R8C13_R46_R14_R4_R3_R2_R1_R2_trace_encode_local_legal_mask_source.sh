#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_legal_action_mask_source_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r1_legal_mask_source.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r1_details.txt"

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

LATEST_R32="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_replay_exact_mask_intersection_*'
)"
LATEST_CHAIN="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_close_workplan_and_trace_dynamic_effective_*'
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

[ -n "${LATEST_R32:-}" ] && [ -d "$LATEST_R32" ] \
  || fail 2 "R46_R14_R4_R3_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_CHAIN:-}" ] && [ -d "$LATEST_CHAIN" ] \
  || fail 2 "R46_R14_R4_R3_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_REPAIR:-}" ] && [ -d "$LATEST_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R32_REPORT="$LATEST_R32/r46_r14_r4_r3_r2_mask_intersection.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RESUMABLE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R32_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
         "$REPAIR_REPORT" "$PERSIST_REPORT" "$EXECUTOR" \
         "$RESUMABLE" "$SNAPSHOT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R32_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
  "$REPAIR_REPORT" "$PERSIST_REPORT" "$EXECUTOR" \
  "$RESUMABLE" "$SNAPSHOT" "$RUNNER" \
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
R32_REPORT=pathlib.Path(sys.argv[2]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[4]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[5]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[6]).resolve()
EXECUTOR=pathlib.Path(sys.argv[7]).resolve()
RESUMABLE=pathlib.Path(sys.argv[8]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[9]).resolve()
RUNNER=pathlib.Path(sys.argv[10]).resolve()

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
    result={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            result[child]=parent
    return result

def enclosing_function(node,parents):
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_class(node,parents):
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,ast.ClassDef):
            return cur
    return None

def call_name(call):
    if not isinstance(call,ast.Call):
        return ""
    try:
        return ast.unparse(call.func)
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

def choose_row(rows,required_keys):
    scored=[]
    for item in rows:
        row=item["document"]
        score=sum(25 for key in required_keys if key in row)
        score += min(len(row),150)*0.01
        scored.append((score,item))
    if not scored:
        return None,[]
    scored.sort(key=lambda x:(-x[0],x[1]["path"]))
    top=scored[0][0]
    best=[item for score,item in scored if score==top]
    meta=[
        {
            "score":score,
            "path":item["path"],
            "keys":sorted(item["document"])[:120],
        }
        for score,item in scored[:20]
    ]
    return (best[0] if len(best)==1 else None),meta

def recursive_hits(value:Any,key_name:str,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if key==key_name:
                rows.append({"path":p,"value":child})
            if isinstance(child,(dict,list)):
                rows.extend(recursive_hits(child,key_name,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            p=f"{path}[{idx}]"
            if isinstance(child,(dict,list)):
                rows.extend(recursive_hits(child,key_name,p))
    return rows

def bool_matrix(value):
    if not isinstance(value,list) or not value:
        return None
    if not all(isinstance(row,list) for row in value):
        return None
    widths={len(row) for row in value}
    if len(widths)!=1:
        return None
    width=next(iter(widths))
    if width<1:
        return None
    matrix=[]
    for row in value:
        if not all(isinstance(x,bool) for x in row):
            return None
        matrix.append([bool(x) for x in row])
    return matrix

def mask_summary(hit):
    matrix=bool_matrix(hit["value"])
    if matrix is None:
        return None
    true_count=sum(
        1 for row in matrix for value in row if value
    )
    digest=hashlib.sha256(
        json.dumps(
            matrix,separators=(",",":"),sort_keys=False
        ).encode("utf-8")
    ).hexdigest()
    return {
        "path":hit["path"],
        "shape":[len(matrix),len(matrix[0])],
        "true_count":true_count,
        "mask_sha256":digest,
        "matrix":matrix,
    }

def dedupe_mask_summaries(summaries):
    unique={}
    for row in summaries:
        unique.setdefault(row["mask_sha256"],row)
    return list(unique.values())

def attr_chain(node):
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        left=attr_chain(node.value)
        return f"{left}.{node.attr}" if left else node.attr
    return src("",node)

def resolve_call_argument(call,param_names,param_name):
    # param_names excludes self
    for kw in call.keywords:
        if kw.arg==param_name:
            return kw.value,"KEYWORD"
    if param_name not in param_names:
        return None,None
    idx=param_names.index(param_name)
    if idx < len(call.args):
        return call.args[idx],"POSITIONAL"
    return None,None

def simple_assignment_trace(fn,source,expr_text,call_line):
    # Resolve local Name or self.attr back to assignments before call.
    rows=[]
    if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*",expr_text):
        for node in ast.walk(fn):
            if not isinstance(node,(ast.Assign,ast.AnnAssign)):
                continue
            line=getattr(node,"lineno",10**9)
            if line>=call_line:
                continue
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            for target in targets:
                if isinstance(target,ast.Name) and target.id==expr_text:
                    value=node.value
                    rows.append({
                        "line":line,
                        "target":expr_text,
                        "value":None if value is None else src(source,value),
                    })
    elif expr_text.startswith("self."):
        target_text=expr_text
        for node in ast.walk(fn):
            if not isinstance(node,(ast.Assign,ast.AnnAssign)):
                continue
            line=getattr(node,"lineno",10**9)
            if line>=call_line:
                continue
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            for target in targets:
                if src(source,target)==target_text:
                    value=node.value
                    rows.append({
                        "line":line,
                        "target":target_text,
                        "value":None if value is None else src(source,value),
                    })
    return sorted(rows,key=lambda x:x["line"])

def project_python_paths():
    rows=[]
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if root.exists():
            rows.extend(root.rglob("*.py"))
    return sorted(set(path.resolve() for path in rows))

r32=obj(R32_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
persist=obj(PERSIST_REPORT)

if r32.get("classification")!="PERSISTED_DYNAMIC_MASK_REPLAY_NOT_EXACT_FOR_ALL_ROOTS":
    raise RuntimeError(
        "R4_R3_R2 classification differs: "
        +str(r32.get("classification"))
    )
if chain.get("checks",{}).get("dynamic_deadend_chain_proven") is not True:
    raise RuntimeError("dynamic dead-end chain not proven")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent state incomplete")

dead_roots=set(chain.get("dead_root_ids") or [])
working_roots=set(chain.get("working_root_ids") or [])
all_roots=dead_roots|working_roots
if len(dead_roots)!=4 or len(working_roots)!=6 or len(all_roots)!=10:
    raise RuntimeError("root partition differs")

# ------------------------------------------------------------------
# 1) Exact production source dataflow for source.legal_action_mask.
# ------------------------------------------------------------------
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
exe_parents=parent_map(exe_tree)
encode_fn=get_function(exe_tree,"encode")
if encode_fn is None:
    raise RuntimeError("encode() not found")

encode_class=enclosing_class(encode_fn,exe_parents)
encode_class_name=None if encode_class is None else encode_class.name
encode_params=[
    arg.arg for arg in encode_fn.args.args
    if arg.arg!="self"
]
encode_legal_reads=[]
for node in ast.walk(encode_fn):
    if not isinstance(node,ast.Attribute) or node.attr!="legal_action_mask":
        continue
    parent=exe_parents.get(node)
    encode_legal_reads.append({
        "line":node.lineno,
        "expression":src(exe_source,node),
        "base_expression":src(exe_source,node.value),
        "parent_type":None if parent is None else type(parent).__name__,
        "parent_statement":None if parent is None else src(exe_source,parent),
    })

if not encode_legal_reads:
    raise RuntimeError("encode legal_action_mask read count=0")

legal_bases=sorted({
    str(row["base_expression"])
    for row in encode_legal_reads
})
if len(legal_bases)!=1:
    raise RuntimeError(
        "encode legal_action_mask uses multiple base objects: "
        +json.dumps(legal_bases,sort_keys=True)
    )

legal_base=legal_bases[0]
if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*",legal_base):
    raise RuntimeError(
        "encode legal_action_mask base is not a simple parameter: "
        +legal_base
    )
source_param=legal_base
source_is_parameter=(source_param in encode_params)

# `source` may be either a formal encode() parameter or a local variable
# selected/constructed inside encode(). Trace local assignments before the
# first legal_action_mask read rather than assuming a signature shape.
first_legal_read_line=min(row["line"] for row in encode_legal_reads)
source_local_assignments=[]
if not source_is_parameter:
    for node in ast.walk(encode_fn):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        line=getattr(node,"lineno",10**9)
        if line>=first_legal_read_line:
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            if isinstance(target,ast.Name) and target.id==source_param:
                value=node.value
                source_local_assignments.append({
                    "line":line,
                    "value":None if value is None else src(exe_source,value),
                    "statement":src(exe_source,node),
                    "conditions":[],
                })
source_local_assignments.sort(key=lambda row:row["line"])

# Prefer the latest assignment before first use, which is the reaching
# definition in straight-line code. If several assignments are present, keep
# all of them in the report and mark provenance partial until later tracing
# shows whether they are mutually exclusive/equivalent.
source_local_assignment_expr=(
    source_local_assignments[-1]["value"]
    if source_local_assignments
    else None
)

legal_read_base_unique=(
    bool(encode_legal_reads)
    and len(legal_bases)==1
)

source_base_resolution=(
    "ENCODE_PARAMETER"
    if source_is_parameter
    else
    "ENCODE_LOCAL_ASSIGNMENT"
    if source_local_assignment_expr is not None
    else
    "UNRESOLVED"
)

# Calls to this exact encode method inside executor module. Only resolve a
# source argument from the call when `source` is a formal parameter. When
# `source` is local to encode(), the caller is still recorded but provenance
# continues through the local reaching definition instead.
encode_call_sites=[]
for node in ast.walk(exe_tree):
    if not isinstance(node,ast.Call):
        continue
    if not (
        isinstance(node.func,ast.Attribute)
        and node.func.attr=="encode"
    ):
        continue
    fn=enclosing_function(node,exe_parents)
    cls=enclosing_class(node,exe_parents)

    arg_node=None
    mode=None
    expr=None
    trace=[]
    if source_is_parameter:
        arg_node,mode=resolve_call_argument(
            node,encode_params,source_param
        )
        if arg_node is not None:
            expr=src(exe_source,arg_node)
            trace=(
                []
                if fn is None
                else simple_assignment_trace(
                    fn,exe_source,expr,node.lineno
                )
            )

    encode_call_sites.append({
        "line":node.lineno,
        "function":None if fn is None else fn.name,
        "class":None if cls is None else cls.name,
        "call":src(exe_source,node),
        "source_argument_mode":mode,
        "source_argument_expression":expr,
        "local_assignment_trace":trace,
    })

# Search whole project for constructor/loader fields named legal_action_mask and
# for encode-call source expressions; this is provenance evidence only.
legal_mask_definition_hits=[]
encode_class_usage_hits=[]
for path in project_python_paths():
    try:
        if path.stat().st_size>5_000_000:
            continue
        source=path.read_text(encoding="utf-8",errors="ignore")
        if (
            "legal_action_mask" not in source
            and (encode_class_name is None or encode_class_name not in source)
        ):
            continue
        tree=ast.parse(source)
    except Exception:
        continue
    lines=source.splitlines()

    if "legal_action_mask" in source:
        for node in ast.walk(tree):
            hit=False
            kind=None
            if isinstance(node,ast.AnnAssign):
                target=src(source,node.target)
                if target.endswith("legal_action_mask"):
                    hit=True
                    kind="ANN_ASSIGN"
            elif isinstance(node,ast.Assign):
                for target in node.targets:
                    if src(source,target).endswith("legal_action_mask"):
                        hit=True
                        kind="ASSIGN"
            elif isinstance(node,ast.keyword) and node.arg=="legal_action_mask":
                hit=True
                kind="CALL_KEYWORD"
            if hit:
                fn=enclosing_function(node,parent_map(tree))
                legal_mask_definition_hits.append({
                    "path":str(path),
                    "line":node.lineno,
                    "kind":kind,
                    "function":None if fn is None else fn.name,
                    "source":src(source,node)[:3000],
                })

    if encode_class_name and encode_class_name in source:
        for line_no,line in enumerate(lines,1):
            if encode_class_name not in line:
                continue
            encode_class_usage_hits.append({
                "path":str(path),
                "line":line_no,
                "text":line.strip(),
            })

# ------------------------------------------------------------------
# 2) Exact root artifact binding and legal mask inventory by artifact.
# ------------------------------------------------------------------
inventory=runtime.get("artifact_inventory") or {}

def load_artifact(label):
    row=inventory.get(label)
    if not isinstance(row,dict) or not isinstance(row.get("path"),str):
        raise RuntimeError(f"artifact missing: {label}")
    path=pathlib.Path(row["path"]).resolve()
    if not path.exists() or sha(path)!=str(row["sha256"]):
        raise RuntimeError(f"artifact changed: {label}:{path}")
    return path,obj(path)

feature_path,feature_doc=load_artifact("packing_feature_artifact")
packing_root_path,packing_root_doc=load_artifact("packing_root_artifact")
primary_path,primary_doc=load_artifact("search_workplan")
historical_path,historical_doc=load_artifact("historical_task_workplan")

historical_roots={
    str(x) for x in repair.get("historical_root_ids",[])
}
primary_roots={
    str(x) for x in repair.get("primary_root_ids",[])
}
if historical_roots|primary_roots!=all_roots:
    raise RuntimeError("8+2 workplan authority differs")

bindings={}
binding_errors={}
for root in sorted(all_roots):
    rows=root_rows(feature_doc,root)
    selected,meta=choose_row(
        rows,
        ("root_id","packing_action_mask","packing_supported_action_count"),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["feature"]=meta
    else:
        bindings.setdefault(root,{})["feature"]=selected

    rows=root_rows(packing_root_doc,root)
    selected,meta=choose_row(
        rows,
        ("root_id","compatible_packing_count","seed_mutation_positions_zero_based"),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["packing_root"]=meta
    else:
        bindings.setdefault(root,{})["packing_root"]=selected

    wdoc=historical_doc if root in historical_roots else primary_doc
    rows=root_rows(wdoc,root)
    selected,meta=choose_row(
        rows,
        ("root_id","task_id","context_id"),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["workplan"]=meta
    else:
        bindings.setdefault(root,{})["workplan"]=selected

binding_exact=(len(bindings)==10 and not binding_errors)

root_mask_inventory={}
for root in sorted(all_roots):
    if root not in bindings:
        continue
    sources=(
        ("PACKING_FEATURE",bindings[root]["feature"]["document"]),
        ("PACKING_ROOT",bindings[root]["packing_root"]["document"]),
        ("WORKPLAN",bindings[root]["workplan"]["document"]),
    )
    per_source={}
    all_summaries=[]
    for source_name,row in sources:
        summaries=[]
        for hit in recursive_hits(row,"legal_action_mask"):
            summary=mask_summary(hit)
            if summary is None:
                continue
            summaries.append(summary)
        summaries=dedupe_mask_summaries(summaries)
        per_source[source_name]=[
            {
                k:v for k,v in summary.items()
                if k!="matrix"
            }
            for summary in summaries
        ]
        for summary in summaries:
            all_summaries.append({
                "source":source_name,
                **summary,
            })

    unique={}
    for row in all_summaries:
        unique.setdefault(row["mask_sha256"],row)
    unique_rows=list(unique.values())

    root_mask_inventory[root]={
        "group":"DEAD" if root in dead_roots else "WORKING",
        "per_source":per_source,
        "unique_mask_count":len(unique_rows),
        "unique_masks":[
            {
                k:v for k,v in row.items()
                if k!="matrix"
            }
            for row in unique_rows
        ],
    }

# Does one artifact alone carry exactly one legal mask for every root?
def source_uniqueness(source_name):
    values={}
    for root,row in root_mask_inventory.items():
        masks=row["per_source"].get(source_name) or []
        values[root]=len(masks)
    return values

feature_unique_counts=source_uniqueness("PACKING_FEATURE")
packing_root_unique_counts=source_uniqueness("PACKING_ROOT")
workplan_unique_counts=source_uniqueness("WORKPLAN")

feature_unique_all=all(v==1 for v in feature_unique_counts.values())
packing_root_unique_all=all(v==1 for v in packing_root_unique_counts.values())
workplan_unique_all=all(v==1 for v in workplan_unique_counts.values())

# Cross-source equality by SHA where each source has one mask.
cross_source_rows={}
for root,row in root_mask_inventory.items():
    source_sha={}
    for source_name in ("PACKING_FEATURE","PACKING_ROOT","WORKPLAN"):
        masks=row["per_source"].get(source_name) or []
        source_sha[source_name]=(
            masks[0]["mask_sha256"] if len(masks)==1 else None
        )
    nonnull=[x for x in source_sha.values() if x is not None]
    cross_source_rows[root]={
        "source_mask_sha256":source_sha,
        "all_present_masks_identical":
            bool(nonnull) and len(set(nonnull))==1,
    }

# ------------------------------------------------------------------
# 3) Trace source object construction/call chain beyond encode().
# ------------------------------------------------------------------
# Resolve the actual legal-mask source expression:
# - formal parameter: expression at the unique encode call site;
# - local variable: latest reaching assignment inside encode().
encode_call_unique=(len(encode_call_sites)==1)
source_expr=(
    encode_call_sites[0]["source_argument_expression"]
    if source_is_parameter and encode_call_unique
    else source_local_assignment_expr
)

# If source expression is a simple local alias, trace one additional level
# inside encode(). This handles shapes such as `source = initial_sample`.
source_alias_trace=[]
if (
    not source_is_parameter
    and isinstance(source_expr,str)
    and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*",source_expr)
):
    for node in ast.walk(encode_fn):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        line=getattr(node,"lineno",10**9)
        if line>=first_legal_read_line:
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            if isinstance(target,ast.Name) and target.id==source_expr:
                value=node.value
                source_alias_trace.append({
                    "line":line,
                    "target":source_expr,
                    "value":None if value is None else src(exe_source,value),
                })
    source_alias_trace.sort(key=lambda row:row["line"])
    if source_alias_trace:
        source_expr=source_alias_trace[-1]["value"]

# If the resolved source expression is self.<attr>, inspect enclosing class
# __init__. If it is an encode parameter/local alias, preserve it as direct
# provenance even when no constructor hop is needed.
source_attr_assignments=[]
source_constructor_param=None
caller_class_name=(
    encode_class_name
    if not source_is_parameter
    else
    encode_call_sites[0]["class"]
    if encode_call_unique
    else None
)

if source_expr and source_expr.startswith("self.") and caller_class_name:
    caller_class=next(
        (
            node for node in exe_tree.body
            if isinstance(node,ast.ClassDef)
            and node.name==caller_class_name
        ),
        None,
    )
    if caller_class is not None:
        init_fn=next(
            (
                node for node in caller_class.body
                if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
                and node.name=="__init__"
            ),
            None,
        )
        if init_fn is not None:
            for node in ast.walk(init_fn):
                if not isinstance(node,ast.Assign):
                    continue
                for target in node.targets:
                    if src(exe_source,target)==source_expr:
                        value=src(exe_source,node.value)
                        source_attr_assignments.append({
                            "line":node.lineno,
                            "target":source_expr,
                            "value":value,
                        })
                        if re.fullmatch(
                            r"[A-Za-z_][A-Za-z0-9_]*",
                            value,
                        ):
                            source_constructor_param=value

# Search project for constructor calls if source resolves through a caller class.
constructor_call_sites=[]
if caller_class_name and source_constructor_param:
    for path in project_python_paths():
        try:
            if path.stat().st_size>5_000_000:
                continue
            source=path.read_text(encoding="utf-8",errors="ignore")
            if caller_class_name not in source:
                continue
            tree=ast.parse(source)
            parents=parent_map(tree)
        except Exception:
            continue
        for node in ast.walk(tree):
            if not isinstance(node,ast.Call):
                continue
            if call_name(node).split(".")[-1]!=caller_class_name:
                continue
            value_node=None
            mode=None
            # Need constructor signature from caller class.
            cls=next(
                (
                    x for x in exe_tree.body
                    if isinstance(x,ast.ClassDef)
                    and x.name==caller_class_name
                ),
                None,
            )
            init=(
                next(
                    (
                        x for x in cls.body
                        if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef))
                        and x.name=="__init__"
                    ),
                    None,
                )
                if cls is not None else None
            )
            params=[
                arg.arg for arg in init.args.args
                if arg.arg!="self"
            ] if init is not None else []
            for kw in node.keywords:
                if kw.arg==source_constructor_param:
                    value_node=kw.value
                    mode="KEYWORD"
                    break
            if value_node is None and source_constructor_param in params:
                idx=params.index(source_constructor_param)
                if idx<len(node.args):
                    value_node=node.args[idx]
                    mode="POSITIONAL"
            if value_node is None:
                continue
            fn=enclosing_function(node,parents)
            constructor_call_sites.append({
                "path":str(path),
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "mode":mode,
                "argument_expression":src(source,value_node),
                "call":src(source,node)[:5000],
            })

# Find restore_tree and runner call wiring for initial_sample-like params.
snapshot_source=SNAPSHOT.read_text(encoding="utf-8",errors="ignore")
snapshot_tree=ast.parse(snapshot_source)
restore_fn=get_function(snapshot_tree,"restore_tree")
restore_signature=[]
restore_constructor_calls=[]
if restore_fn is not None:
    restore_signature=[
        arg.arg for arg in restore_fn.args.args
        if arg.arg!="self"
    ] + [
        arg.arg for arg in restore_fn.args.kwonlyargs
    ]
    for node in ast.walk(restore_fn):
        if not isinstance(node,ast.Call):
            continue
        if caller_class_name and call_name(node).split(".")[-1]==caller_class_name:
            restore_constructor_calls.append({
                "line":node.lineno,
                "call":src(snapshot_source,node)[:8000],
            })

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
runner_restore_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    if call_name(node).split(".")[-1]!="restore_tree":
        continue
    runner_restore_calls.append({
        "line":node.lineno,
        "call":src(runner_source,node)[:10000],
        "keywords":{
            kw.arg:src(runner_source,kw.value)
            for kw in node.keywords
            if kw.arg is not None
        },
    })

# Source class definitions carrying legal_action_mask.
legal_mask_class_fields=[]
for hit in legal_mask_definition_hits:
    legal_mask_class_fields.append(hit)

# ------------------------------------------------------------------
# Classification.
# ------------------------------------------------------------------
# Prefer exact static provenance if encode source argument is clearly
# self.initial_sample and that object is restored/constructed through a named
# parameter.
provenance_chain_strong=(
    legal_read_base_unique
    and source_base_resolution!="UNRESOLVED"
    and source_expr is not None
    and (
        # Direct encode parameter/local alias is itself a valid source-object
        # provenance endpoint for the next serializer trace.
        source_is_parameter
        or bool(source_local_assignments)
    )
)

artifact_unique_candidates=[]
if feature_unique_all:
    artifact_unique_candidates.append("PACKING_FEATURE")
if packing_root_unique_all:
    artifact_unique_candidates.append("PACKING_ROOT")
if workplan_unique_all:
    artifact_unique_candidates.append("WORKPLAN")

single_artifact_unique=(
    artifact_unique_candidates[0]
    if len(artifact_unique_candidates)==1
    else None
)

all_cross_source_identical=all(
    row["all_present_masks_identical"]
    for row in cross_source_rows.values()
)

if not binding_exact:
    classification="ROOT_BINDING_INCOMPLETE"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R3_TRACE_ROOT_BINDING"
    )
elif provenance_chain_strong and single_artifact_unique is not None:
    classification=(
        "LEGAL_ACTION_MASK_SOURCE_OBJECT_AND_SINGLE_ARTIFACT_AUTHORITY_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_FROM_PROVEN_"
        "LEGAL_SOURCE_AND_PACKING_MASK"
    )
elif provenance_chain_strong and all_cross_source_identical:
    classification=(
        "LEGAL_ACTION_MASK_SOURCE_OBJECT_RESOLVED_ALL_PERSISTED_"
        "COPIES_IDENTICAL"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_USING_"
        "IDENTICAL_PERSISTED_LEGAL_MASK"
    )
elif provenance_chain_strong:
    classification=(
        "LEGAL_ACTION_MASK_SOURCE_OBJECT_RESOLVED_BUT_PERSISTED_"
        "ARTIFACT_AUTHORITY_STILL_AMBIGUOUS"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_R1_TRACE_SOURCE_OBJECT_SERIALIZER_"
        "TO_ARTIFACT_FIELD"
    )
else:
    classification=(
        "ENCODE_LEGAL_ACTION_MASK_SOURCE_OBJECT_CALL_CHAIN_"
        "NOT_FULLY_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_R3_TRACE_ENCODE_LOCAL_SOURCE_ASSIGNMENT_OR_CALLER"
    )

checks={
    "root_binding_exact_10_roots":binding_exact,
    "encode_legal_action_mask_read_count_positive":
        len(encode_legal_reads)>=1,
    "encode_legal_action_mask_unique_base_object":
        legal_read_base_unique,
    "encode_source_base_unique":
        legal_read_base_unique,
    "encode_source_is_formal_parameter":
        source_is_parameter,
    "encode_source_local_assignment_resolved":
        bool(source_local_assignments),
    "encode_source_base_resolution_ready":
        source_base_resolution!="UNRESOLVED",
    "encode_call_site_unique":
        encode_call_unique,
    "encode_source_argument_expression_resolved":
        source_expr is not None,
    "source_attribute_assignment_resolved":
        bool(source_attr_assignments),
    "source_constructor_parameter_resolved":
        source_constructor_param is not None,
    "provenance_chain_strong":
        provenance_chain_strong,
    "packing_feature_one_legal_mask_per_root":
        feature_unique_all,
    "packing_root_one_legal_mask_per_root":
        packing_root_unique_all,
    "workplan_one_legal_mask_per_root":
        workplan_unique_all,
    "all_present_cross_source_masks_identical":
        all_cross_source_identical,
    "single_artifact_unique_authority_resolved":
        single_artifact_unique is not None,
}

report={
    "contract":"r46-r14-r4-r3-r2-r1-legal-action-mask-source-audit-v1",
    "audit_mode":"READ_ONLY_ENCODE_SOURCE_OBJECT_AND_PERSISTED_LEGAL_MASK_PROVENANCE_TRACE",
    "classification":classification,
    "next_action":next_action,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "checks":checks,
    "encode_class_name":encode_class_name,
    "encode_line":encode_fn.lineno,
    "encode_parameters":encode_params,
    "encode_legal_action_mask_reads":encode_legal_reads,
    "encode_legal_action_mask_read_count":len(encode_legal_reads),
    "encode_legal_action_mask_base_objects":legal_bases,
    "encode_legal_action_mask_unique_base_object":
        legal_read_base_unique,
    "legal_action_mask_source_parameter":source_param,
    "legal_action_mask_source_is_parameter":source_is_parameter,
    "legal_action_mask_source_base_resolution":source_base_resolution,
    "source_local_assignments":source_local_assignments,
    "source_local_assignment_expression":source_local_assignment_expr,
    "source_alias_trace":source_alias_trace,
    "encode_call_sites":encode_call_sites,
    "encode_call_unique":encode_call_unique,
    "source_argument_expression":source_expr,
    "source_attribute_assignments":source_attr_assignments,
    "source_constructor_parameter":source_constructor_param,
    "caller_class_name":caller_class_name,
    "constructor_call_sites":constructor_call_sites,
    "restore_signature":restore_signature,
    "restore_constructor_calls":restore_constructor_calls,
    "runner_restore_calls":runner_restore_calls,
    "legal_mask_definition_hits":legal_mask_definition_hits[:200],
    "encode_class_usage_hits":encode_class_usage_hits[:100],
    "artifact_paths":{
        "packing_feature_artifact":str(feature_path),
        "packing_root_artifact":str(packing_root_path),
        "primary_workplan":str(primary_path),
        "historical_workplan":str(historical_path),
    },
    "root_binding_errors":binding_errors,
    "root_mask_inventory":root_mask_inventory,
    "feature_legal_mask_count_by_root":feature_unique_counts,
    "packing_root_legal_mask_count_by_root":packing_root_unique_counts,
    "workplan_legal_mask_count_by_root":workplan_unique_counts,
    "artifact_unique_candidates":artifact_unique_candidates,
    "single_artifact_unique_authority":single_artifact_unique,
    "cross_source_mask_equality":cross_source_rows,
    "all_cross_source_identical":all_cross_source_identical,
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
print("ENCODE_CLASS="+str(d["encode_class_name"]))
print(
    "LEGAL_MASK_READ_COUNT="
    +str(d["encode_legal_action_mask_read_count"])
)
print(
    "LEGAL_MASK_BASE_OBJECTS="
    +json.dumps(d["encode_legal_action_mask_base_objects"],sort_keys=True)
)
print(
    "LEGAL_SOURCE_BASE="
    +str(d["legal_action_mask_source_parameter"])
)
print(
    "LEGAL_SOURCE_BASE_RESOLUTION="
    +str(d["legal_action_mask_source_base_resolution"])
)
print(
    "LEGAL_SOURCE_IS_PARAMETER="
    +str(bool(d["legal_action_mask_source_is_parameter"])).lower()
)
print(
    "LEGAL_SOURCE_LOCAL_ASSIGNMENT_COUNT="
    +str(len(d["source_local_assignments"]))
)
print(
    "LEGAL_SOURCE_PARAM="
    +str(d["legal_action_mask_source_parameter"])
)
print(
    "SOURCE_ARGUMENT_EXPRESSION="
    +str(d["source_argument_expression"])
)
print(
    "CALLER_CLASS="
    +str(d["caller_class_name"])
)
print(
    "SOURCE_CONSTRUCTOR_PARAM="
    +str(d["source_constructor_parameter"])
)
print(
    "ARTIFACT_UNIQUE_CANDIDATES="
    +",".join(d["artifact_unique_candidates"])
)
print(
    "SINGLE_ARTIFACT_UNIQUE_AUTHORITY="
    +str(d["single_artifact_unique_authority"])
)
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["encode_legal_action_mask_reads"]:
    print(
        "LEGAL_MASK_READ "
        f"line={row['line']} "
        f"expr={row['expression']} "
        f"base={row['base_expression']} "
        f"parent={str(row.get('parent_statement')).replace(chr(10),' ')[:1600]}"
    )

for row in d["source_local_assignments"]:
    print(
        "LEGAL_SOURCE_LOCAL_ASSIGN "
        f"line={row['line']} "
        f"value={str(row['value']).replace(chr(10),' ')[:2200]}"
    )
for row in d["source_alias_trace"]:
    print(
        "LEGAL_SOURCE_ALIAS_ASSIGN "
        f"line={row['line']} "
        f"target={row['target']} "
        f"value={str(row['value']).replace(chr(10),' ')[:2200]}"
    )

for row in d["encode_call_sites"]:
    print(
        "ENCODE_CALL "
        f"line={row['line']} "
        f"function={row['function']} "
        f"class={row['class']} "
        f"source_arg={row['source_argument_expression']} "
        f"mode={row['source_argument_mode']}"
    )
for row in d["source_attribute_assignments"]:
    print(
        "SOURCE_ATTR_ASSIGN "
        f"line={row['line']} "
        f"target={row['target']} "
        f"value={row['value']}"
    )
for row in d["constructor_call_sites"][:12]:
    print(
        "CONSTRUCTOR_CALL "
        f"path={row['path']} "
        f"line={row['line']} "
        f"function={row['function']} "
        f"arg={row['argument_expression']}"
    )
for row in d["runner_restore_calls"][:8]:
    print(
        "RUNNER_RESTORE_CALL "
        f"line={row['line']} "
        f"keywords={json.dumps(row['keywords'],sort_keys=True)}"
    )

for root,row in sorted(d["root_mask_inventory"].items()):
    counts={
        source:len(row["per_source"].get(source) or [])
        for source in ("PACKING_FEATURE","PACKING_ROOT","WORKPLAN")
    }
    masks=[]
    for source in ("PACKING_FEATURE","PACKING_ROOT","WORKPLAN"):
        for item in row["per_source"].get(source) or []:
            masks.append(
                f"{source}:{item['true_count']}@{item['path']}"
            )
    print(
        "ROOT_LEGAL_MASK "
        f"group={row['group']} "
        f"root_id={root} "
        f"counts={json.dumps(counts,sort_keys=True)} "
        f"masks={' | '.join(masks[:8])}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R1_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_ENCODE_SOURCE_OBJECT_AND_PERSISTED_LEGAL_MASK_PROVENANCE_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "LEGAL_ACTION_MASK_MULTIPLE_READS_ALLOWED_IF_SAME_BASE=true"
  echo "PREVIOUS_R4_R3_R2_R1_FAILURE_PHASE=READ_ONLY_AUDIT_NO_GPU_NO_SEARCH"
  echo "LEGAL_SOURCE_MAY_BE_ENCODE_LOCAL_VARIABLE=true"
  echo "PREVIOUS_R4_R3_R2_R1_R1_FAILURE_PHASE=READ_ONLY_AUDIT_NO_GPU_NO_SEARCH"

  grep -E \
'^(NEXT_ACTION|ENCODE_CLASS|LEGAL_MASK_READ_COUNT|LEGAL_MASK_BASE_OBJECTS|LEGAL_SOURCE_BASE|LEGAL_SOURCE_BASE_RESOLUTION|LEGAL_SOURCE_IS_PARAMETER|LEGAL_SOURCE_LOCAL_ASSIGNMENT_COUNT|LEGAL_SOURCE_PARAM|SOURCE_ARGUMENT_EXPRESSION|CALLER_CLASS|SOURCE_CONSTRUCTOR_PARAM|ARTIFACT_UNIQUE_CANDIDATES|SINGLE_ARTIFACT_UNIQUE_AUTHORITY|CHECK |LEGAL_MASK_READ |LEGAL_SOURCE_LOCAL_ASSIGN |LEGAL_SOURCE_ALIAS_ASSIGN |ENCODE_CALL |SOURCE_ATTR_ASSIGN |CONSTRUCTOR_CALL |RUNNER_RESTORE_CALL |ROOT_LEGAL_MASK )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    LEGAL_ACTION_MASK_SOURCE_OBJECT_AND_SINGLE_ARTIFACT_AUTHORITY_RESOLVED)
      echo "R46_R14_LEGAL_ACTION_MASK_SOURCE_READY=true"
      echo "NEXT=R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_FROM_PROVEN_LEGAL_SOURCE_AND_PACKING_MASK"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2_STATUS=PASS"
      ;;
    LEGAL_ACTION_MASK_SOURCE_OBJECT_RESOLVED_ALL_PERSISTED_COPIES_IDENTICAL)
      echo "R46_R14_LEGAL_ACTION_MASK_SOURCE_READY=true"
      echo "NEXT=R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_USING_IDENTICAL_PERSISTED_LEGAL_MASK"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2_STATUS=PASS"
      ;;
    LEGAL_ACTION_MASK_SOURCE_OBJECT_RESOLVED_BUT_PERSISTED_ARTIFACT_AUTHORITY_STILL_AMBIGUOUS)
      echo "R46_R14_LEGAL_ACTION_MASK_SOURCE_READY=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_R2_R1_R3_TRACE_SOURCE_OBJECT_SERIALIZER_TO_ARTIFACT_FIELD"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
    *)
      echo "R46_R14_LEGAL_ACTION_MASK_SOURCE_READY=false"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
