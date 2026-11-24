#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_initial_sample_encoded_legal_mask_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r1_r3_initial_sample_legal_mask.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r1_r3_details.txt"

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

LATEST_SRC="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R2_trace_legal_action_mask_source_*'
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

[ -n "${LATEST_SRC:-}" ] && [ -d "$LATEST_SRC" ] \
  || fail 2 "R46_R14_R4_R3_R2_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_REPAIR:-}" ] && [ -d "$LATEST_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

SRC_REPORT="$LATEST_SRC/r46_r14_r4_r3_r2_r1_legal_mask_source.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$SRC_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
         "$PERSIST_REPORT" "$EXECUTOR" "$SNAPSHOT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$SRC_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
  "$PERSIST_REPORT" "$EXECUTOR" "$SNAPSHOT" "$RUNNER" \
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
SRC_REPORT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[3]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[4]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[7]).resolve()
RUNNER=pathlib.Path(sys.argv[8]).resolve()

LEGAL_KEY="legal_action_mask"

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
    out={}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[child]=parent
    return out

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

def summarize_mask(value):
    matrix=bool_matrix(value)
    if matrix is None:
        return None
    raw=json.dumps(matrix,separators=(",",":")).encode("utf-8")
    return {
        "shape":[len(matrix),len(matrix[0])],
        "true_count":sum(1 for row in matrix for x in row if x),
        "sha256":hashlib.sha256(raw).hexdigest(),
    }

def project_py_files():
    rows=[]
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if root.exists():
            rows.extend(root.rglob("*.py"))
    return sorted(set(path.resolve() for path in rows))

def class_defs_with_field(field_name):
    hits=[]
    for path in project_py_files():
        try:
            if path.stat().st_size>5_000_000:
                continue
            source=path.read_text(encoding="utf-8",errors="ignore")
            if field_name not in source:
                continue
            tree=ast.parse(source)
            parents=parent_map(tree)
        except Exception:
            continue
        for node in ast.walk(tree):
            if isinstance(node,(ast.AnnAssign,ast.Assign)):
                targets=node.targets if isinstance(node,ast.Assign) else [node.target]
                for target in targets:
                    text=src(source,target)
                    if not text.endswith(field_name):
                        continue
                    cls=enclosing_class(node,parents)
                    fn=enclosing_function(node,parents)
                    hits.append({
                        "path":str(path),
                        "line":node.lineno,
                        "class":None if cls is None else cls.name,
                        "function":None if fn is None else fn.name,
                        "target":text,
                        "statement":src(source,node)[:5000],
                    })
            elif isinstance(node,ast.keyword) and node.arg==field_name:
                cls=enclosing_class(node,parents)
                fn=enclosing_function(node,parents)
                hits.append({
                    "path":str(path),
                    "line":node.lineno,
                    "class":None if cls is None else cls.name,
                    "function":None if fn is None else fn.name,
                    "target":field_name,
                    "statement":src(source,node)[:5000],
                })
    return hits

def find_expr_assignments(path,expression):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    parents=parent_map(tree)
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        value=node.value
        if value is None:
            continue
        if src(source,value)!=expression:
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        rows.append({
            "line":node.lineno,
            "targets":[src(source,t) for t in targets],
            "function":(
                None if enclosing_function(node,parents) is None
                else enclosing_function(node,parents).name
            ),
            "class":(
                None if enclosing_class(node,parents) is None
                else enclosing_class(node,parents).name
            ),
            "statement":src(source,node),
        })
    return rows

def attr_chain_assignments(path,attr_text):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    parents=parent_map(tree)
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            if src(source,target)!=attr_text:
                continue
            value=node.value
            rows.append({
                "line":node.lineno,
                "function":(
                    None if enclosing_function(node,parents) is None
                    else enclosing_function(node,parents).name
                ),
                "class":(
                    None if enclosing_class(node,parents) is None
                    else enclosing_class(node,parents).name
                ),
                "value":None if value is None else src(source,value),
                "statement":src(source,node),
            })
    return rows

def constructor_calls(class_name):
    rows=[]
    if not class_name:
        return rows
    for path in project_py_files():
        try:
            if path.stat().st_size>5_000_000:
                continue
            source=path.read_text(encoding="utf-8",errors="ignore")
            if class_name not in source:
                continue
            tree=ast.parse(source)
            parents=parent_map(tree)
        except Exception:
            continue
        for node in ast.walk(tree):
            if not isinstance(node,ast.Call):
                continue
            if call_name(node).split(".")[-1]!=class_name:
                continue
            fn=enclosing_function(node,parents)
            cls=enclosing_class(node,parents)
            rows.append({
                "path":str(path),
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "call":src(source,node)[:12000],
            })
    return rows

def json_artifact_candidates(inventory):
    rows=[]
    seen=set()
    for label,row in inventory.items():
        if not isinstance(row,dict):
            continue
        path_value=row.get("path")
        if not isinstance(path_value,str):
            continue
        path=pathlib.Path(path_value).resolve()
        if path in seen or not path.exists() or not path.is_file():
            continue
        seen.add(path)
        # Limit to reasonable structured text artifacts.
        if path.suffix.lower() not in {".json",".jsonl",".txt"}:
            continue
        try:
            if path.stat().st_size>150_000_000:
                continue
        except Exception:
            continue
        rows.append((label,path,row))
    return rows

def text_contains(path,needle):
    try:
        with path.open("r",encoding="utf-8",errors="ignore") as fh:
            while True:
                chunk=fh.read(1024*1024)
                if not chunk:
                    return False
                if needle in chunk:
                    return True
    except Exception:
        return False

source_report=obj(SRC_REPORT)
runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
persist=obj(PERSIST_REPORT)

expected=(
    "LEGAL_ACTION_MASK_SOURCE_OBJECT_RESOLVED_BUT_PERSISTED_"
    "ARTIFACT_AUTHORITY_STILL_AMBIGUOUS"
)
if source_report.get("classification")!=expected:
    raise RuntimeError(
        "R4_R3_R2_R1_R2 classification differs: "
        +str(source_report.get("classification"))
    )
if source_report.get("source_argument_expression")!="initial_sample.base.encoded":
    raise RuntimeError(
        "expected initial_sample.base.encoded source, got "
        +str(source_report.get("source_argument_expression"))
    )
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root state incomplete")

dead_roots=set(source_report.get("dead_root_ids") or [])
working_roots=set(source_report.get("working_root_ids") or [])
all_roots=dead_roots|working_roots
if len(dead_roots)!=4 or len(working_roots)!=6 or len(all_roots)!=10:
    raise RuntimeError("root partition differs")

# ------------------------------------------------------------------
# A) Exact source expression + class/type provenance.
# ------------------------------------------------------------------
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
exe_parents=parent_map(exe_tree)
encode_fn=get_function(exe_tree,"encode")
if encode_fn is None:
    raise RuntimeError("encode() not found")

# Find initial_sample parameter and any annotation/default information.
encode_params=[]
for arg in encode_fn.args.args:
    if arg.arg=="self":
        continue
    encode_params.append({
        "name":arg.arg,
        "annotation":None if arg.annotation is None else src(exe_source,arg.annotation),
    })
for arg in encode_fn.args.kwonlyargs:
    encode_params.append({
        "name":arg.arg,
        "annotation":None if arg.annotation is None else src(exe_source,arg.annotation),
    })

initial_param=next(
    (row for row in encode_params if row["name"]=="initial_sample"),
    None,
)
if initial_param is None:
    raise RuntimeError("encode initial_sample parameter not found")

# Find source = initial_sample.base.encoded and all direct attribute uses.
source_assignments=[]
initial_sample_attr_uses=[]
for node in ast.walk(encode_fn):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        for target in targets:
            if isinstance(target,ast.Name) and target.id=="source":
                value=None if node.value is None else src(exe_source,node.value)
                source_assignments.append({
                    "line":node.lineno,
                    "value":value,
                    "statement":src(exe_source,node),
                })
    text=src(exe_source,node)
    if "initial_sample." in text and isinstance(
        node,(ast.Attribute,ast.Call,ast.Assign,ast.AnnAssign,ast.Return)
    ):
        initial_sample_attr_uses.append({
            "line":getattr(node,"lineno",None),
            "node_type":type(node).__name__,
            "source":text[:5000],
        })

# Dataclass/class field definitions that reference base/encoded/legal mask.
legal_field_defs=class_defs_with_field(LEGAL_KEY)

# Extract named class annotations from initial_sample if direct.
initial_sample_type=initial_param.get("annotation")
initial_sample_class_candidates=[]
if initial_sample_type:
    simple=re.findall(r"[A-Za-z_][A-Za-z0-9_]*",initial_sample_type)
    ignored={"Optional","Union","None","typing","Sequence","Tuple","List"}
    initial_sample_class_candidates=[
        x for x in simple if x not in ignored
    ]

initial_sample_class_defs=[]
for candidate in initial_sample_class_candidates:
    for path in project_py_files():
        try:
            if path.stat().st_size>5_000_000:
                continue
            source=path.read_text(encoding="utf-8",errors="ignore")
            if candidate not in source:
                continue
            tree=ast.parse(source)
        except Exception:
            continue
        for node in tree.body:
            if isinstance(node,ast.ClassDef) and node.name==candidate:
                initial_sample_class_defs.append({
                    "path":str(path),
                    "class":candidate,
                    "line":node.lineno,
                    "source":src(source,node)[:30000],
                })

# ------------------------------------------------------------------
# B) Trace restore_tree creation of DynamicPackingSampleEncoder and initial sample.
# ------------------------------------------------------------------
snapshot_source=SNAPSHOT.read_text(encoding="utf-8",errors="ignore")
snapshot_tree=ast.parse(snapshot_source)
snapshot_parents=parent_map(snapshot_tree)
restore_fn=get_function(snapshot_tree,"restore_tree")
if restore_fn is None:
    raise RuntimeError("restore_tree() not found")

restore_calls=[]
restore_assignments=[]
for node in ast.walk(restore_fn):
    if isinstance(node,ast.Call):
        name=call_name(node)
        if re.search(
            r"(DynamicPackingSampleEncoder|initial_sample|sample|encode|verified_context)",
            name,
            re.I,
        ):
            restore_calls.append({
                "line":node.lineno,
                "call":src(snapshot_source,node)[:12000],
            })
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        target_texts=[src(snapshot_source,t) for t in targets]
        value=None if node.value is None else src(snapshot_source,node.value)
        if any(
            re.search(r"(initial_sample|sample|encoder|base|encoded)",t,re.I)
            for t in target_texts
        ) or (
            value is not None
            and re.search(r"(initial_sample|sample|encoder|base|encoded)",value,re.I)
        ):
            restore_assignments.append({
                "line":node.lineno,
                "targets":target_texts,
                "value":value,
                "statement":src(snapshot_source,node)[:12000],
            })

# Runner restore args establish verified_context/task/root provenance.
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
runner_parents=parent_map(runner_tree)
runner_restore_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    if call_name(node).split(".")[-1]!="restore_tree":
        continue
    runner_restore_calls.append({
        "line":node.lineno,
        "function":(
            None if enclosing_function(node,runner_parents) is None
            else enclosing_function(node,runner_parents).name
        ),
        "keywords":{
            kw.arg:src(runner_source,kw.value)
            for kw in node.keywords
            if kw.arg is not None
        },
        "call":src(runner_source,node)[:15000],
    })

# ------------------------------------------------------------------
# C) Search all runtime inventory artifacts for the actual legal_action_mask key.
# ------------------------------------------------------------------
inventory=runtime.get("artifact_inventory") or {}
inventory_hits=[]
for label,path,row in json_artifact_candidates(inventory):
    if not text_contains(path, f'"{LEGAL_KEY}"'):
        continue
    try:
        if path.suffix.lower()==".json":
            document=json.loads(path.read_text(encoding="utf-8"))
        else:
            # Structured non-json files are only recorded as textual hits.
            inventory_hits.append({
                "label":label,
                "path":str(path),
                "sha256":sha(path),
                "parse_mode":"TEXT_ONLY",
                "legal_mask_hit_count":None,
                "root_ids_with_masks":[],
                "context_ids_with_masks":[],
            })
            continue
    except Exception:
        inventory_hits.append({
            "label":label,
            "path":str(path),
            "sha256":sha(path),
            "parse_mode":"JSON_PARSE_FAILED",
            "legal_mask_hit_count":None,
            "root_ids_with_masks":[],
            "context_ids_with_masks":[],
        })
        continue

    hits=recursive_hits(document,LEGAL_KEY)
    summaries=[]
    roots=set()
    contexts=set()
    for hit in hits:
        summary=summarize_mask(hit["value"])
        if summary is None:
            continue
        # Find nearest enclosing dicts by path is expensive; instead inspect all
        # dicts containing a legal mask directly and harvest identity fields.
        summaries.append({
            "path":hit["path"],
            **summary,
        })
    for dpath,rowdict in all_dicts(document):
        if LEGAL_KEY not in rowdict:
            continue
        if summarize_mask(rowdict[LEGAL_KEY]) is None:
            continue
        if rowdict.get("root_id") is not None:
            roots.add(str(rowdict["root_id"]))
        if rowdict.get("context_id") is not None:
            contexts.add(str(rowdict["context_id"]))

    inventory_hits.append({
        "label":label,
        "path":str(path),
        "sha256":sha(path),
        "parse_mode":"JSON",
        "legal_mask_hit_count":len(summaries),
        "mask_summaries":summaries[:500],
        "root_ids_with_masks":sorted(roots),
        "context_ids_with_masks":sorted(contexts),
        "covers_current_roots":
            sorted(set(roots)&all_roots),
    })

# Also scan referenced JSON paths in the runtime report itself that may not be
# listed in artifact_inventory, but stay inside the project or /tmp/a_x.
runtime_path_strings=set()
def collect_paths(value):
    if isinstance(value,dict):
        for child in value.values():
            collect_paths(child)
    elif isinstance(value,list):
        for child in value:
            collect_paths(child)
    elif isinstance(value,str):
        if value.endswith(".json") and (
            value.startswith(str(P)) or value.startswith("/tmp/a_x/")
        ):
            runtime_path_strings.add(value)
collect_paths(runtime)

inventory_known={row["path"] for row in inventory_hits}
extra_runtime_hits=[]
for value in sorted(runtime_path_strings):
    path=pathlib.Path(value)
    if str(path.resolve()) in inventory_known:
        continue
    if not path.exists() or not path.is_file():
        continue
    try:
        if path.stat().st_size>150_000_000:
            continue
    except Exception:
        continue
    if not text_contains(path,f'"{LEGAL_KEY}"'):
        continue
    try:
        document=json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        continue
    hits=recursive_hits(document,LEGAL_KEY)
    summaries=[]
    for hit in hits:
        summary=summarize_mask(hit["value"])
        if summary is not None:
            summaries.append({"path":hit["path"],**summary})
    extra_runtime_hits.append({
        "path":str(path.resolve()),
        "sha256":sha(path),
        "legal_mask_hit_count":len(summaries),
        "mask_summaries":summaries[:500],
    })

# ------------------------------------------------------------------
# D) Search source for builders/serializers around `.base.encoded`.
# ------------------------------------------------------------------
base_encoded_source_hits=[]
for path in project_py_files():
    try:
        if path.stat().st_size>5_000_000:
            continue
        source=path.read_text(encoding="utf-8",errors="ignore")
        if (
            ".base.encoded" not in source
            and "base=" not in source
            and "encoded=" not in source
        ):
            continue
        tree=ast.parse(source)
        parents=parent_map(tree)
    except Exception:
        continue

    for node in ast.walk(tree):
        text=src(source,node)
        if ".base.encoded" in text:
            fn=enclosing_function(node,parents)
            cls=enclosing_class(node,parents)
            base_encoded_source_hits.append({
                "path":str(path),
                "line":getattr(node,"lineno",None),
                "kind":"BASE_ENCODED_USE",
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "source":text[:5000],
            })
        elif isinstance(node,ast.keyword) and node.arg in {"base","encoded"}:
            fn=enclosing_function(node,parents)
            cls=enclosing_class(node,parents)
            base_encoded_source_hits.append({
                "path":str(path),
                "line":node.lineno,
                "kind":"CONSTRUCTOR_KEYWORD",
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "source":text[:5000],
            })

# Exact assignments to source expression in executor are known, but find any
# direct variable receiving initial_sample.base.encoded.
source_expr_assignments=find_expr_assignments(
    EXECUTOR,"initial_sample.base.encoded"
)

# ------------------------------------------------------------------
# E) Classification.
# ------------------------------------------------------------------
json_inventory_mask_hits=[
    row for row in inventory_hits
    if row.get("parse_mode")=="JSON"
    and isinstance(row.get("legal_mask_hit_count"),int)
    and row["legal_mask_hit_count"]>0
]

covers_current_root_hits=[
    row for row in json_inventory_mask_hits
    if len(row.get("covers_current_roots") or [])>0
]

single_runtime_artifact_authority=(
    json_inventory_mask_hits[0]
    if len(json_inventory_mask_hits)==1
    else None
)

restore_initial_sample_trace_found=bool(
    restore_calls or restore_assignments
)
source_expression_confirmed=(
    len(source_expr_assignments)>=1
    and source_report.get("source_argument_expression")
        =="initial_sample.base.encoded"
)

if not source_expression_confirmed:
    classification="INITIAL_SAMPLE_BASE_ENCODED_SOURCE_NOT_RECONFIRMED"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R4_TRACE_ENCODER_SOURCE_ASSIGNMENT"
    )
elif not restore_initial_sample_trace_found:
    classification="RESTORE_TREE_INITIAL_SAMPLE_CONSTRUCTION_NOT_RESOLVED"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R4_TRACE_RESTORE_TREE_ENCODER_CONSTRUCTION"
    )
elif single_runtime_artifact_authority is not None:
    classification=(
        "INITIAL_SAMPLE_BASE_ENCODED_SOURCE_AND_SINGLE_RUNTIME_"
        "LEGAL_MASK_ARTIFACT_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_FROM_RESOLVED_"
        "ENCODED_LEGAL_MASK_ARTIFACT"
    )
elif covers_current_root_hits:
    classification=(
        "INITIAL_SAMPLE_BASE_ENCODED_SOURCE_RESOLVED_RUNTIME_"
        "LEGAL_MASK_ARTIFACTS_FOUND_ROOT_BINDING_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_R4_BIND_CONTEXT_ROOT_TO_ENCODED_"
        "LEGAL_MASK_ARTIFACT"
    )
elif json_inventory_mask_hits or extra_runtime_hits:
    classification=(
        "INITIAL_SAMPLE_BASE_ENCODED_SOURCE_RESOLVED_LEGAL_MASK_"
        "ARTIFACTS_FOUND_WITHOUT_DIRECT_ROOT_IDS"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_R4_BIND_CONTEXT_ID_TO_ENCODED_"
        "LEGAL_MASK_ARTIFACT"
    )
else:
    classification=(
        "INITIAL_SAMPLE_BASE_ENCODED_SOURCE_RESOLVED_BUT_LEGAL_MASK_"
        "NOT_PERSISTED_IN_RUNTIME_INVENTORY"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_R4_TRACE_INITIAL_SAMPLE_BUILDER_"
        "AND_RECONSTRUCT_ENCODED_LEGAL_MASK_READ_ONLY"
    )

checks={
    "source_expression_initial_sample_base_encoded_confirmed":
        source_expression_confirmed,
    "encode_initial_sample_parameter_found":
        initial_param is not None,
    "source_assignment_exact_found":
        len(source_assignments)>=1,
    "restore_tree_initial_sample_trace_found":
        restore_initial_sample_trace_found,
    "runner_restore_call_found":
        bool(runner_restore_calls),
    "legal_action_mask_field_definitions_found":
        bool(legal_field_defs),
    "runtime_inventory_legal_mask_json_artifact_found":
        bool(json_inventory_mask_hits),
    "runtime_inventory_legal_mask_current_root_coverage_found":
        bool(covers_current_root_hits),
    "extra_runtime_legal_mask_json_found":
        bool(extra_runtime_hits),
    "base_encoded_source_hits_found":
        bool(base_encoded_source_hits),
}

report={
    "contract":"r46-r14-r4-r3-r2-r1-r3-initial-sample-encoded-legal-mask-audit-v1",
    "audit_mode":"READ_ONLY_INITIAL_SAMPLE_BASE_ENCODED_AND_RUNTIME_LEGAL_MASK_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "source_expression":"initial_sample.base.encoded",
    "encode_initial_sample_parameter":initial_param,
    "encode_parameters":encode_params,
    "source_assignments":source_assignments,
    "initial_sample_attribute_uses":initial_sample_attr_uses[:200],
    "initial_sample_class_candidates":initial_sample_class_candidates,
    "initial_sample_class_definitions":initial_sample_class_defs[:50],
    "legal_action_mask_field_definitions":legal_field_defs[:300],
    "restore_tree_line":restore_fn.lineno,
    "restore_calls":restore_calls[:200],
    "restore_assignments":restore_assignments[:300],
    "runner_restore_calls":runner_restore_calls,
    "runtime_inventory_legal_mask_hits":inventory_hits,
    "extra_runtime_legal_mask_hits":extra_runtime_hits,
    "base_encoded_source_hits":base_encoded_source_hits[:300],
    "source_expression_assignments":source_expr_assignments,
    "single_runtime_artifact_authority":single_runtime_artifact_authority,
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
param=d.get("encode_initial_sample_parameter") or {}
print("INITIAL_SAMPLE_ANNOTATION="+str(param.get("annotation")))
print("SOURCE_EXPRESSION="+d["source_expression"])
print(
    "SOURCE_ASSIGNMENT_COUNT="
    +str(len(d["source_assignments"]))
)
print(
    "RESTORE_CALL_COUNT="
    +str(len(d["restore_calls"]))
)
print(
    "RESTORE_ASSIGNMENT_COUNT="
    +str(len(d["restore_assignments"]))
)
print(
    "LEGAL_MASK_FIELD_DEF_COUNT="
    +str(len(d["legal_action_mask_field_definitions"]))
)
json_hits=[
    x for x in d["runtime_inventory_legal_mask_hits"]
    if x.get("parse_mode")=="JSON"
    and isinstance(x.get("legal_mask_hit_count"),int)
    and x["legal_mask_hit_count"]>0
]
print("RUNTIME_LEGAL_MASK_JSON_ARTIFACT_COUNT="+str(len(json_hits)))
print(
    "EXTRA_RUNTIME_LEGAL_MASK_JSON_COUNT="
    +str(len(d["extra_runtime_legal_mask_hits"]))
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["source_assignments"]:
    print(
        "SOURCE_ASSIGN "
        f"line={row['line']} "
        f"value={row['value']}"
    )

for row in d["restore_assignments"][:30]:
    print(
        "RESTORE_ASSIGN "
        f"line={row['line']} "
        f"targets={','.join(row['targets'])} "
        f"value={str(row['value']).replace(chr(10),' ')[:2400]}"
    )

for row in d["restore_calls"][:20]:
    print(
        "RESTORE_CALL "
        f"line={row['line']} "
        f"call={row['call'].replace(chr(10),' ')[:2600]}"
    )

for row in d["legal_action_mask_field_definitions"][:20]:
    print(
        "LEGAL_MASK_FIELD_DEF "
        f"path={row['path']} "
        f"line={row['line']} "
        f"class={row['class']} "
        f"function={row['function']} "
        f"statement={row['statement'].replace(chr(10),' ')[:2200]}"
    )

for row in json_hits[:20]:
    print(
        "RUNTIME_LEGAL_MASK_ARTIFACT "
        f"label={row['label']} "
        f"path={row['path']} "
        f"mask_hits={row['legal_mask_hit_count']} "
        f"current_roots={len(row.get('covers_current_roots') or [])} "
        f"context_ids={len(row.get('context_ids_with_masks') or [])}"
    )

for row in d["extra_runtime_legal_mask_hits"][:12]:
    print(
        "EXTRA_LEGAL_MASK_ARTIFACT "
        f"path={row['path']} "
        f"mask_hits={row['legal_mask_hit_count']}"
    )

for row in d["base_encoded_source_hits"][:20]:
    print(
        "BASE_ENCODED_SOURCE_HIT "
        f"path={row['path']} "
        f"line={row['line']} "
        f"kind={row['kind']} "
        f"function={row['function']} "
        f"class={row['class']} "
        f"source={row['source'].replace(chr(10),' ')[:1800]}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R1_R3_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_INITIAL_SAMPLE_BASE_ENCODED_AND_RUNTIME_LEGAL_MASK_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|INITIAL_SAMPLE_ANNOTATION|SOURCE_EXPRESSION|SOURCE_ASSIGNMENT_COUNT|RESTORE_CALL_COUNT|RESTORE_ASSIGNMENT_COUNT|LEGAL_MASK_FIELD_DEF_COUNT|RUNTIME_LEGAL_MASK_JSON_ARTIFACT_COUNT|EXTRA_RUNTIME_LEGAL_MASK_JSON_COUNT|CHECK |SOURCE_ASSIGN |RESTORE_ASSIGN |RESTORE_CALL |LEGAL_MASK_FIELD_DEF |RUNTIME_LEGAL_MASK_ARTIFACT |EXTRA_LEGAL_MASK_ARTIFACT |BASE_ENCODED_SOURCE_HIT )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    INITIAL_SAMPLE_BASE_ENCODED_SOURCE_AND_SINGLE_RUNTIME_LEGAL_MASK_ARTIFACT_RESOLVED)
      echo "R46_R14_ENCODED_LEGAL_MASK_AUTHORITY_READY=true"
      echo "NEXT=R46_R14_R4_R3_R2_R2_REPLAY_EFFECTIVE_MASK_FROM_RESOLVED_ENCODED_LEGAL_MASK_ARTIFACT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3_STATUS=PASS"
      ;;
    INITIAL_SAMPLE_BASE_ENCODED_SOURCE_RESOLVED_RUNTIME_LEGAL_MASK_ARTIFACTS_FOUND_ROOT_BINDING_REQUIRED)
      echo "R46_R14_ENCODED_LEGAL_MASK_AUTHORITY_READY=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_R2_R1_R4_BIND_CONTEXT_ROOT_TO_ENCODED_LEGAL_MASK_ARTIFACT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
    INITIAL_SAMPLE_BASE_ENCODED_SOURCE_RESOLVED_LEGAL_MASK_ARTIFACTS_FOUND_WITHOUT_DIRECT_ROOT_IDS)
      echo "R46_R14_ENCODED_LEGAL_MASK_AUTHORITY_READY=PARTIAL"
      echo "NEXT=R46_R14_R4_R3_R2_R1_R4_BIND_CONTEXT_ID_TO_ENCODED_LEGAL_MASK_ARTIFACT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
    *)
      echo "R46_R14_ENCODED_LEGAL_MASK_AUTHORITY_READY=false"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
