#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_reconstruct_production_legal_mask_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r1_r4_production_legal_mask.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r1_r4_details.txt"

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

LATEST_R3="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R3_trace_initial_sample_encoded_legal_mask_*'
)"
LATEST_CHAIN="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_close_workplan_and_trace_dynamic_effective_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R14_R4_R3_R2_R1_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_CHAIN:-}" ] && [ -d "$LATEST_CHAIN" ] \
  || fail 2 "R46_R14_R4_R3_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

R3_REPORT="$LATEST_R3/r46_r14_r4_r3_r2_r1_r3_initial_sample_legal_mask.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

LOADER="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$R3_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
         "$PERSIST_REPORT" "$LOADER" "$EXECUTOR" "$SNAPSHOT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R3_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
  "$PERSIST_REPORT" "$LOADER" "$EXECUTOR" "$SNAPSHOT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import dataclasses
import hashlib
import inspect
import json
import os
import pathlib
import re
import sys
from typing import Any

import numpy as np

P=pathlib.Path(sys.argv[1]).resolve()
R3_REPORT=pathlib.Path(sys.argv[2]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[4]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[5]).resolve()
LOADER=pathlib.Path(sys.argv[6]).resolve()
EXECUTOR=pathlib.Path(sys.argv[7]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[8]).resolve()

AA_ORDER="ACDEFGHIKLMNPQRSTVWY"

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

def existing_path_values(value:Any,key_path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            path=f"{key_path}.{key}" if key_path else str(key)
            if isinstance(child,str) and child.startswith("/"):
                p=pathlib.Path(child)
                if p.exists():
                    rows.append({
                        "key_path":path,
                        "value":child,
                        "is_file":p.is_file(),
                        "is_dir":p.is_dir(),
                    })
            if isinstance(child,(dict,list)):
                rows.extend(existing_path_values(child,path))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            path=f"{key_path}[{idx}]"
            if isinstance(child,(dict,list)):
                rows.extend(existing_path_values(child,path))
    return rows

def artifact_path(inventory,label_candidates):
    for label in label_candidates:
        row=inventory.get(label)
        if not isinstance(row,dict):
            continue
        value=row.get("path")
        if not isinstance(value,str):
            continue
        path=pathlib.Path(value).resolve()
        if not path.exists():
            continue
        expected=row.get("sha256")
        if path.is_file() and isinstance(expected,str) and len(expected)==64:
            if sha(path)!=expected:
                raise RuntimeError(f"artifact SHA changed: {label}:{path}")
        return label,path
    return None,None

def resolve_scaffold_root(runtime,project):
    candidates=[]
    for row in existing_path_values(runtime):
        if not row["is_dir"]:
            continue
        low=(row["key_path"]+" "+row["value"]).lower()
        score=0
        if "scaffold_root" in low:
            score+=100
        if "scaffold" in low:
            score+=50
        if "cao" in low:
            score+=20
        if score:
            candidates.append((score,row["value"],row["key_path"]))
    candidates.sort(key=lambda x:(-x[0],x[1]))
    if candidates:
        return pathlib.Path(candidates[0][1]).resolve(),[
            {"score":score,"path":path,"key_path":key_path}
            for score,path,key_path in candidates[:20]
        ]

    fallbacks=[
        project/"data"/"scaffolds",
        project/"data"/"cao_scaffolds",
        project/"cache"/"scaffolds",
    ]
    found=[p.resolve() for p in fallbacks if p.is_dir()]
    return (found[0] if len(found)==1 else None),[
        {"score":0,"path":str(p),"key_path":"FALLBACK"}
        for p in found
    ]

def to_bool_matrix(value):
    arr=np.asarray(value,dtype=np.bool_)
    if arr.ndim!=2:
        raise RuntimeError(f"expected 2D bool mask, got shape={arr.shape}")
    return arr

def mask_digest(mask):
    arr=np.asarray(mask,dtype=np.bool_)
    return hashlib.sha256(
        arr.astype(np.uint8,copy=False).tobytes(order="C")
    ).hexdigest()

def sample_fields(sample):
    if dataclasses.is_dataclass(sample):
        return [f.name for f in dataclasses.fields(sample)]
    if hasattr(sample,"__dict__"):
        return sorted(sample.__dict__)
    return []

def get_attr_if_present(value,names):
    for name in names:
        if hasattr(value,name):
            return name,getattr(value,name)
    return None,None

def node_records(document):
    nodes=document.get("nodes")
    if isinstance(nodes,list):
        return [x for x in nodes if isinstance(x,dict)]
    if isinstance(nodes,dict):
        return [x for x in nodes.values() if isinstance(x,dict)]
    return []

def root_node(document):
    rows=node_records(document)
    roots=[
        row for row in rows
        if row.get("parent_node_id") in (None,"","None","null")
    ]
    if len(roots)==1:
        return roots[0]
    zero=[
        row for row in rows
        if isinstance(row.get("mutation_history"),list)
        and len(row["mutation_history"])==0
    ]
    return zero[0] if len(zero)==1 else None

def direct_child_mutations(document,root_record):
    seq=root_record.get("sequence")
    if not isinstance(seq,str):
        return []
    out=[]
    for row in node_records(document):
        if row.get("parent_node_id")!=root_record.get("node_id"):
            continue
        child=row.get("sequence")
        if not isinstance(child,str) or len(child)!=len(seq):
            continue
        diffs=[
            (idx,a,b)
            for idx,(a,b) in enumerate(zip(seq,child))
            if a!=b
        ]
        out.append({
            "child_node_id":row.get("node_id"),
            "diffs":diffs,
        })
    return out

def resolve_packing_mask(sample,feature_doc_for_root=None):
    candidate_names=(
        "packing_action_mask",
        "packing_mask",
        "action_mask",
    )
    name,value=get_attr_if_present(sample,candidate_names)
    if value is not None:
        try:
            return {
                "source":f"SAMPLE.{name}",
                "mask":to_bool_matrix(value),
            }
        except Exception:
            pass

    for holder_name in ("packing","packing_features","features"):
        if not hasattr(sample,holder_name):
            continue
        holder=getattr(sample,holder_name)
        name,value=get_attr_if_present(holder,candidate_names)
        if value is not None:
            try:
                return {
                    "source":f"SAMPLE.{holder_name}.{name}",
                    "mask":to_bool_matrix(value),
                }
            except Exception:
                pass

    if isinstance(feature_doc_for_root,dict):
        hits=[]
        def rec(v,path=""):
            if isinstance(v,dict):
                for k,c in v.items():
                    p=f"{path}.{k}" if path else str(k)
                    if k=="packing_action_mask":
                        try:
                            hits.append((p,to_bool_matrix(c)))
                        except Exception:
                            pass
                    if isinstance(c,(dict,list)):
                        rec(c,p)
            elif isinstance(v,list):
                for i,c in enumerate(v):
                    if isinstance(c,(dict,list)):
                        rec(c,f"{path}[{i}]")
        rec(feature_doc_for_root)
        unique={}
        for path,mask in hits:
            unique.setdefault(mask_digest(mask),(path,mask))
        if len(unique)==1:
            path,mask=next(iter(unique.values()))
            return {
                "source":f"PACKING_FEATURE.{path}",
                "mask":mask,
            }
    return None

def root_rows(document,root_id):
    return [
        (path,row)
        for path,row in all_dicts(document)
        if str(row.get("root_id"))==root_id
    ]

def choose_feature_row(rows):
    scored=[]
    for path,row in rows:
        score=0
        if "packing_action_mask" in row:
            score+=100
        if "packing_supported_action_count" in row:
            score+=50
        if "root_id" in row:
            score+=20
        score+=min(len(row),100)*0.01
        scored.append((score,path,row))
    if not scored:
        return None
    scored.sort(key=lambda x:(-x[0],x[1]))
    top=scored[0][0]
    best=[x for x in scored if x[0]==top]
    return best[0][2] if len(best)==1 else None

def source_trace_snapshot(snapshot_path):
    source=snapshot_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    restore=get_function(tree,"restore_tree")
    if restore is None:
        return {}
    calls=[]
    assignments=[]
    for node in ast.walk(restore):
        if isinstance(node,ast.Call):
            calls.append({
                "line":node.lineno,
                "call_name":call_name(node),
                "call":src(source,node)[:10000],
                "keyword_names":[
                    kw.arg for kw in node.keywords
                    if kw.arg is not None
                ],
            })
        elif isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            value=None if node.value is None else src(source,node.value)
            assignments.append({
                "line":node.lineno,
                "targets":[src(source,t) for t in targets],
                "value":value,
            })
    return {
        "restore_line":restore.lineno,
        "all_calls":sorted(calls,key=lambda x:x["line"]),
        "all_assignments":sorted(assignments,key=lambda x:x["line"]),
    }

r3=obj(R3_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
persist=obj(PERSIST_REPORT)

if r3.get("classification")!="RESTORE_TREE_INITIAL_SAMPLE_CONSTRUCTION_NOT_RESOLVED":
    raise RuntimeError(
        "R4_R3_R2_R1_R3 classification differs: "
        +str(r3.get("classification"))
    )
if chain.get("checks",{}).get("dynamic_deadend_chain_proven") is not True:
    raise RuntimeError("dynamic dead-end chain not proven")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root state incomplete")

dead_roots=set(chain.get("dead_root_ids") or [])
working_roots=set(chain.get("working_root_ids") or [])
all_roots=dead_roots|working_roots
if len(dead_roots)!=4 or len(working_roots)!=6 or len(all_roots)!=10:
    raise RuntimeError("root partition differs")

inventory=runtime.get("artifact_inventory") or {}

labels={}
labels["context_artifact"],context_path=artifact_path(
    inventory,("context_artifact","scaffold_pose_context_artifact")
)
labels["verified_context_artifact"],verified_path=artifact_path(
    inventory,("verified_context_artifact","verified_contexts_artifact")
)
labels["packing_root_artifact"],packing_root_path=artifact_path(
    inventory,("packing_root_artifact","packing_seed_root_artifact")
)
labels["packing_feature_artifact"],packing_feature_path=artifact_path(
    inventory,("packing_feature_artifact",)
)
labels["field_artifact"],field_path=artifact_path(
    inventory,("field_artifact","target_field_artifact","interaction_field_artifact")
)

missing=[
    key for key,path in (
        ("context_artifact",context_path),
        ("verified_context_artifact",verified_path),
        ("packing_root_artifact",packing_root_path),
        ("packing_feature_artifact",packing_feature_path),
        ("field_artifact",field_path),
    )
    if path is None
]

scaffold_root,scaffold_root_candidates=resolve_scaffold_root(runtime,P)

path_rows=existing_path_values(runtime)
if field_path is None:
    field_candidates=[]
    for row in path_rows:
        if not row["is_file"]:
            continue
        low=row["key_path"].lower()
        if "field" not in low or not row["value"].endswith(".json"):
            continue
        field_candidates.append(pathlib.Path(row["value"]).resolve())
    field_candidates=list(dict.fromkeys(field_candidates))
    if len(field_candidates)==1:
        field_path=field_candidates[0]
        missing=[x for x in missing if x!="field_artifact"]

loader_inputs_ready=(
    context_path is not None
    and verified_path is not None
    and packing_root_path is not None
    and packing_feature_path is not None
    and field_path is not None
    and scaffold_root is not None
)

snapshot_trace=source_trace_snapshot(SNAPSHOT)

feature_doc=(
    json.loads(packing_feature_path.read_text(encoding="utf-8"))
    if packing_feature_path is not None
    else None
)
feature_rows_by_root={}
if isinstance(feature_doc,dict):
    for root in all_roots:
        feature_rows_by_root[root]=choose_feature_row(
            root_rows(feature_doc,root)
        )

loader_signature=None
loader_error=None
sample_inventory={}
sample_count=None

if loader_inputs_ready:
    try:
        from foldbindrl.model.packing_aware_policy_value import (
            load_real_packing_policy_value_samples,
        )

        loader_signature=str(
            inspect.signature(load_real_packing_policy_value_samples)
        )

        samples=load_real_packing_policy_value_samples(
            context_artifact=context_path,
            verified_context_artifact=verified_path,
            packing_seed_root_artifact=packing_root_path,
            packing_feature_artifact=packing_feature_path,
            field_artifact=field_path,
            scaffold_root=scaffold_root,
        )
        samples=list(samples)
        sample_count=len(samples)

        for sample in samples:
            base=getattr(sample,"base",None)
            if base is None:
                continue
            root_id=str(getattr(base,"root_id",""))
            if root_id not in all_roots:
                continue

            encoded=getattr(base,"encoded",None)
            if encoded is None:
                raise RuntimeError(
                    f"current root sample lacks base.encoded: {root_id}"
                )

            legal=to_bool_matrix(
                getattr(encoded,"legal_action_mask")
            )

            packing_info=resolve_packing_mask(
                sample,
                feature_rows_by_root.get(root_id),
            )
            packing=None if packing_info is None else packing_info["mask"]

            effective=None
            shape_match=None
            if packing is not None:
                shape_match=(legal.shape==packing.shape)
                if shape_match:
                    effective=np.logical_and(legal,packing)

            sample_inventory[root_id]={
                "sample_class":type(sample).__name__,
                "sample_module":type(sample).__module__,
                "sample_fields":sample_fields(sample),
                "base_class":type(base).__name__,
                "base_module":type(base).__module__,
                "base_fields":sample_fields(base),
                "encoded_class":type(encoded).__name__,
                "encoded_module":type(encoded).__module__,
                "encoded_fields":sample_fields(encoded),
                "context_id":str(getattr(base,"context_id","")),
                "scaffold_id":str(getattr(base,"scaffold_id","")),
                "pose_id":str(getattr(base,"pose_id","")),
                "sequence_length":int(legal.shape[0]),
                "legal_shape":[int(x) for x in legal.shape],
                "legal_true_count":int(legal.sum()),
                "legal_mask_sha256":mask_digest(legal),
                "packing_mask_source":(
                    None if packing_info is None
                    else packing_info["source"]
                ),
                "packing_shape":(
                    None if packing is None
                    else [int(x) for x in packing.shape]
                ),
                "packing_true_count":(
                    None if packing is None
                    else int(packing.sum())
                ),
                "packing_mask_sha256":(
                    None if packing is None
                    else mask_digest(packing)
                ),
                "mask_shape_match":shape_match,
                "effective_true_count":(
                    None if effective is None
                    else int(effective.sum())
                ),
                "effective_mask_sha256":(
                    None if effective is None
                    else mask_digest(effective)
                ),
                "packing_action_coordinates":(
                    []
                    if packing is None
                    else [
                        [int(i),int(j)]
                        for i,j in np.argwhere(packing)[:100]
                    ]
                ),
                "effective_action_coordinates":(
                    []
                    if effective is None
                    else [
                        [int(i),int(j)]
                        for i,j in np.argwhere(effective)[:100]
                    ]
                ),
            }

    except Exception as exc:
        loader_error=f"{type(exc).__name__}: {exc}"

latest=persist.get("latest_snapshot_by_root") or {}
root_tree_state={}
for root in sorted(all_roots):
    row=latest.get(root)
    if not isinstance(row,dict) or not isinstance(row.get("path"),str):
        continue
    path=pathlib.Path(row["path"]).resolve()
    document=obj(path)
    root_record=root_node(document)
    if root_record is None:
        continue
    root_tree_state[root]={
        "group":"DEAD" if root in dead_roots else "WORKING",
        "node_count":len(node_records(document)),
        "expanded":root_record.get("expanded"),
        "child_action_count":(
            len(root_record.get("child_action_keys") or [])
            if isinstance(root_record.get("child_action_keys"),list)
            else None
        ),
        "remaining_budget":root_record.get("remaining_budget"),
        "direct_child_mutations":
            direct_child_mutations(document,root_record),
    }

reconstructed_current_roots=set(sample_inventory)
reconstruction_exact=(
    loader_error is None
    and reconstructed_current_roots==all_roots
)

dead_effective=[
    sample_inventory[root]["effective_true_count"]
    for root in sorted(dead_roots)
    if root in sample_inventory
]
working_effective=[
    sample_inventory[root]["effective_true_count"]
    for root in sorted(working_roots)
    if root in sample_inventory
]

effective_complete=(
    reconstruction_exact
    and all(x is not None for x in dead_effective+working_effective)
)
dead_effective_all_zero=(
    effective_complete
    and len(dead_effective)==4
    and all(x==0 for x in dead_effective)
)
working_effective_all_positive=(
    effective_complete
    and len(working_effective)==6
    and all(x>0 for x in working_effective)
)

decoded_actions={}
if reconstruction_exact:
    for root,row in sample_inventory.items():
        actions=[]
        effective_set={
            tuple(x) for x in row["effective_action_coordinates"]
        }
        for pos,col in row["packing_action_coordinates"]:
            target=AA_ORDER[col] if 0<=col<len(AA_ORDER) else None
            actions.append({
                "position_zero_based":pos,
                "aa_index":col,
                "target_aa":target,
                "effective":(pos,col) in effective_set,
            })
        decoded_actions[root]=actions

if not loader_inputs_ready:
    classification="PRODUCTION_SAMPLE_LOADER_INPUT_AUTHORITY_INCOMPLETE"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R5_TRACE_MISSING_LOADER_INPUT_PATH"
    )
elif loader_error is not None:
    classification="PRODUCTION_SAMPLE_RECONSTRUCTION_FAILED_READ_ONLY"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R5_TRACE_LOADER_FAILURE"
    )
elif not reconstruction_exact:
    classification="PRODUCTION_SAMPLE_RECONSTRUCTION_LACKS_CURRENT_10_ROOTS"
    next_action=(
        "R46_R14_R4_R3_R2_R1_R5_TRACE_SAMPLE_ROOT_ID_BINDING"
    )
elif dead_effective_all_zero and working_effective_all_positive:
    classification=(
        "PRODUCTION_RECONSTRUCTION_PROVES_DEAD_ROOT_EFFECTIVE_ZERO_"
        "AND_WORKING_ROOT_EFFECTIVE_POSITIVE"
    )
    next_action=(
        "R46_R14_R4_R3_R3_TRACE_EXACT_DISJOINT_POSITION_AA_ACTIONS_"
        "AND_PREPARE_PRODUCTION_MASK_REPAIR"
    )
elif effective_complete:
    classification=(
        "PRODUCTION_RECONSTRUCTION_EFFECTIVE_MASK_DOES_NOT_MATCH_"
        "EXPECTED_DEAD_VS_WORKING_SPLIT"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_TRACE_DYNAMIC_ON_DEMAND_PACKING_MASK_"
        "VERSUS_STATIC_SAMPLE_MASK"
    )
else:
    classification=(
        "PRODUCTION_SAMPLE_RECONSTRUCTED_BUT_PACKING_MASK_SOURCE_"
        "NOT_RESOLVED_FOR_ALL_ROOTS"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_TRACE_SAMPLE_PACKING_MASK_FIELD_"
        "AND_PROVIDER_OUTPUT"
    )

checks={
    "context_artifact_resolved":context_path is not None,
    "verified_context_artifact_resolved":verified_path is not None,
    "packing_root_artifact_resolved":packing_root_path is not None,
    "packing_feature_artifact_resolved":packing_feature_path is not None,
    "field_artifact_resolved":field_path is not None,
    "scaffold_root_resolved":scaffold_root is not None,
    "production_loader_inputs_ready":loader_inputs_ready,
    "production_loader_completed":
        loader_inputs_ready and loader_error is None,
    "current_10_roots_reconstructed_exact":
        reconstruction_exact,
    "effective_mask_complete_10_roots":
        effective_complete,
    "dead_effective_all_zero":
        dead_effective_all_zero,
    "working_effective_all_positive":
        working_effective_all_positive,
    "cuda_hidden_for_read_only_reconstruction":
        os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    "restore_tree_full_call_inventory_collected":
        bool(snapshot_trace.get("all_calls")),
}

report={
    "contract":"r46-r14-r4-r3-r2-r1-r4-production-sample-legal-mask-reconstruction-v1",
    "audit_mode":"READ_ONLY_PRODUCTION_SAMPLE_RECONSTRUCTION_AND_EFFECTIVE_MASK_REPLAY",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "artifact_paths":{
        "context_artifact":None if context_path is None else str(context_path),
        "verified_context_artifact":None if verified_path is None else str(verified_path),
        "packing_root_artifact":None if packing_root_path is None else str(packing_root_path),
        "packing_feature_artifact":None if packing_feature_path is None else str(packing_feature_path),
        "field_artifact":None if field_path is None else str(field_path),
        "scaffold_root":None if scaffold_root is None else str(scaffold_root),
    },
    "artifact_inventory_labels":labels,
    "missing_loader_inputs":missing,
    "scaffold_root_candidates":scaffold_root_candidates,
    "loader_signature":loader_signature,
    "loader_error":loader_error,
    "loaded_sample_count":sample_count,
    "current_root_sample_count":len(sample_inventory),
    "sample_inventory":sample_inventory,
    "decoded_packing_actions":decoded_actions,
    "dead_effective_counts":dead_effective,
    "working_effective_counts":working_effective,
    "root_tree_state":root_tree_state,
    "restore_tree_trace":snapshot_trace,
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
print("LOADER_ERROR="+str(d["loader_error"]))
print("LOADED_SAMPLE_COUNT="+str(d["loaded_sample_count"]))
print("CURRENT_ROOT_SAMPLE_COUNT="+str(d["current_root_sample_count"]))
print("DEAD_EFFECTIVE_COUNTS="+json.dumps(d["dead_effective_counts"]))
print("WORKING_EFFECTIVE_COUNTS="+json.dumps(d["working_effective_counts"]))
print(
    "ARTIFACT_PATHS="
    +json.dumps(d["artifact_paths"],sort_keys=True)
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["sample_inventory"].items()):
    tree=d["root_tree_state"].get(root,{})
    group=tree.get("group","UNKNOWN")
    print(
        "ROOT_SAMPLE "
        f"group={group} "
        f"root_id={root} "
        f"context_id={row['context_id']} "
        f"legal={row['legal_true_count']} "
        f"packing={row['packing_true_count']} "
        f"effective={row['effective_true_count']} "
        f"packing_source={row['packing_mask_source']} "
        f"children={tree.get('child_action_count')} "
        f"remaining_budget={tree.get('remaining_budget')}"
    )
    for action in d["decoded_packing_actions"].get(root,[])[:12]:
        print(
            "PACKING_ACTION "
            f"root_id={root} "
            f"pos={action['position_zero_based']} "
            f"target={action['target_aa']} "
            f"effective={str(bool(action['effective'])).lower()}"
        )

trace=d.get("restore_tree_trace") or {}
for row in (trace.get("all_calls") or [])[:30]:
    print(
        "RESTORE_CALL "
        f"line={row['line']} "
        f"name={row['call_name']} "
        f"keywords={','.join(row['keyword_names'])}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R1_R4_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_PRODUCTION_SAMPLE_RECONSTRUCTION_AND_EFFECTIVE_MASK_REPLAY"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|LOADER_ERROR|LOADED_SAMPLE_COUNT|CURRENT_ROOT_SAMPLE_COUNT|DEAD_EFFECTIVE_COUNTS|WORKING_EFFECTIVE_COUNTS|ARTIFACT_PATHS|CHECK |ROOT_SAMPLE |PACKING_ACTION |RESTORE_CALL )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    PRODUCTION_RECONSTRUCTION_PROVES_DEAD_ROOT_EFFECTIVE_ZERO_AND_WORKING_ROOT_EFFECTIVE_POSITIVE)
      echo "R46_R14_PRODUCTION_LEGAL_MASK_AUTHORITY_READY=true"
      echo "R46_R14_DYNAMIC_EFFECTIVE_SPLIT_REPRODUCED=true"
      echo "NEXT=R46_R14_R4_R3_R3_TRACE_EXACT_DISJOINT_POSITION_AA_ACTIONS_AND_PREPARE_PRODUCTION_MASK_REPAIR"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4_STATUS=PASS_ROOT_CAUSE_REPRODUCED"
      ;;
    PRODUCTION_SAMPLE_RECONSTRUCTION_EFFECTIVE_MASK_DOES_NOT_MATCH_EXPECTED_DEAD_VS_WORKING_SPLIT)
      echo "R46_R14_PRODUCTION_LEGAL_MASK_AUTHORITY_READY=true"
      echo "R46_R14_DYNAMIC_EFFECTIVE_SPLIT_REPRODUCED=false"
      echo "NEXT=R46_R14_R4_R3_R2_R2_TRACE_DYNAMIC_ON_DEMAND_PACKING_MASK_VERSUS_STATIC_SAMPLE_MASK"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4_STATUS=PASS_DYNAMIC_PROVIDER_TRACE_REQUIRED"
      ;;
    *)
      echo "R46_R14_PRODUCTION_LEGAL_MASK_AUTHORITY_READY=false"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
