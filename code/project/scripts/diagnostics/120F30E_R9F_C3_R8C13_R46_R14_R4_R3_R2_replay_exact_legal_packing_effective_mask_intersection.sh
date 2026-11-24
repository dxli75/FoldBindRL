#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_replay_exact_mask_intersection_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_mask_intersection.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_details.txt"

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

[ -n "${LATEST_CHAIN:-}" ] && [ -d "$LATEST_CHAIN" ] \
  || fail 2 "R46_R14_R4_R3_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_REPAIR:-}" ] && [ -d "$LATEST_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"

CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"

for f in "$CHAIN_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
         "$PERSIST_REPORT" "$EXECUTOR"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$CHAIN_REPORT" "$RUNTIME_REPORT" "$REPAIR_REPORT" \
  "$PERSIST_REPORT" "$EXECUTOR" \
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
CHAIN_REPORT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[3]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[4]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()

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

def choose_root_row(rows,required_keys):
    scored=[]
    for item in rows:
        row=item["document"]
        score=sum(20 for key in required_keys if key in row)
        score += min(len(row),120)*0.01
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

def stable_json(value):
    return json.dumps(value,sort_keys=True,separators=(",",":"),default=str)

def dedup_hits(hits):
    unique={}
    for hit in hits:
        marker=stable_json(hit["value"])
        unique.setdefault(marker,hit)
    return list(unique.values())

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

def mask_hits_from_sources(source_rows,key):
    hits=[]
    for source_name,row in source_rows:
        for hit in recursive_hits(row,key):
            matrix=bool_matrix(hit["value"])
            if matrix is None:
                continue
            hits.append({
                "source":source_name,
                "path":hit["path"],
                "value":matrix,
            })
    unique={}
    for hit in hits:
        marker=stable_json(hit["value"])
        unique.setdefault(marker,hit)
    return list(unique.values()),hits

def list_hits_from_sources(source_rows,key):
    hits=[]
    for source_name,row in source_rows:
        for hit in recursive_hits(row,key):
            if isinstance(hit["value"],list):
                hits.append({
                    "source":source_name,
                    "path":hit["path"],
                    "value":hit["value"],
                })
    unique={}
    for hit in hits:
        marker=stable_json(hit["value"])
        unique.setdefault(marker,hit)
    return list(unique.values()),hits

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

def resolve_constant_from_module(
    module_path:pathlib.Path,
    name:str,
    seen:set[pathlib.Path]|None=None,
):
    if seen is None:
        seen=set()
    module_path=module_path.resolve()
    if module_path in seen:
        return None
    seen.add(module_path)
    source=module_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)

    for node in tree.body:
        if isinstance(node,ast.Assign):
            for target in node.targets:
                if isinstance(target,ast.Name) and target.id==name:
                    try:
                        return ast.literal_eval(node.value)
                    except Exception:
                        pass
        elif isinstance(node,ast.AnnAssign):
            if isinstance(node.target,ast.Name) and node.target.id==name:
                try:
                    return ast.literal_eval(node.value)
                except Exception:
                    pass

    for node in tree.body:
        if not isinstance(node,ast.ImportFrom) or not node.module:
            continue
        for alias in node.names:
            local=alias.asname or alias.name
            if local!=name:
                continue
            base=P/"src"/pathlib.Path(*node.module.split("."))
            candidates=(base.with_suffix(".py"),base/"__init__.py")
            for candidate in candidates:
                if candidate.exists():
                    return resolve_constant_from_module(
                        candidate,alias.name,seen
                    )
    return None

def mask_true_coords(mask):
    return [
        (i,j)
        for i,row in enumerate(mask)
        for j,value in enumerate(row)
        if value
    ]

def flatten_and(a,b):
    if len(a)!=len(b) or any(len(x)!=len(y) for x,y in zip(a,b)):
        return None
    return [
        [bool(x and y) for x,y in zip(row_a,row_b)]
        for row_a,row_b in zip(a,b)
    ]

def child_mutation(parent_seq,child_seq):
    if not (
        isinstance(parent_seq,str)
        and isinstance(child_seq,str)
        and len(parent_seq)==len(child_seq)
    ):
        return None
    diffs=[
        (i,a,b)
        for i,(a,b) in enumerate(zip(parent_seq,child_seq))
        if a!=b
    ]
    return diffs[0] if len(diffs)==1 else None

chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
persist=obj(PERSIST_REPORT)

expected_class=(
    "STATIC_ACTIONS_POSITIVE_DYNAMIC_EFFECTIVE_EMPTY_TO_"
    "PERMANENT_CHILDLESS_EXPANDED_FALLBACK_CHAIN_PROVEN"
)
if chain.get("classification")!=expected_class:
    raise RuntimeError(
        "R4_R3_R1_R2 classification differs: "
        +str(chain.get("classification"))
    )
if chain.get("checks",{}).get("workplan_8_plus_2_binding_exact") is not True:
    raise RuntimeError("8+2 workplan binding not exact")
if chain.get("checks",{}).get("static_zero_action_cause_rejected") is not True:
    raise RuntimeError("static zero-action cause not rejected")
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
def artifact(label):
    row=inventory.get(label)
    if not isinstance(row,dict) or not isinstance(row.get("path"),str):
        raise RuntimeError(f"artifact missing: {label}")
    path=pathlib.Path(row["path"]).resolve()
    if not path.exists() or sha(path)!=str(row["sha256"]):
        raise RuntimeError(f"artifact invalid: {label}:{path}")
    return path,obj(path)

feature_path,feature_doc=artifact("packing_feature_artifact")
packing_root_path,packing_root_doc=artifact("packing_root_artifact")
primary_path,primary_doc=artifact("search_workplan")
historical_path,historical_doc=artifact("historical_task_workplan")

historical_roots={
    str(x) for x in repair.get("historical_root_ids",[])
}
primary_roots={
    str(x) for x in repair.get("primary_root_ids",[])
}
if historical_roots|primary_roots!=all_roots:
    raise RuntimeError("8+2 root authority differs")

# Exact root records.
bindings={}
binding_errors={}
for root in sorted(all_roots):
    selected,meta=choose_root_row(
        root_rows(feature_doc,root),
        (
            "packing_action_mask",
            "packing_supported_action_count",
            "root_id",
        ),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["feature"]=meta
    else:
        bindings.setdefault(root,{})["feature"]=selected

    selected,meta=choose_root_row(
        root_rows(packing_root_doc,root),
        (
            "seed_mutation_positions_zero_based",
            "compatible_packing_count",
            "root_id",
        ),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["packing_root"]=meta
    else:
        bindings.setdefault(root,{})["packing_root"]=selected

    wdoc=historical_doc if root in historical_roots else primary_doc
    selected,meta=choose_root_row(
        root_rows(wdoc,root),
        ("task_id","context_id","root_id"),
    )
    if selected is None:
        binding_errors.setdefault(root,{})["workplan"]=meta
    else:
        bindings.setdefault(root,{})["workplan"]=selected

binding_exact=(len(bindings)==10 and not binding_errors)

# Exact amino-acid ordering from production source/import chain.
aa_order=resolve_constant_from_module(EXECUTOR,"AMINO_ACID_ORDER")
if isinstance(aa_order,str):
    aa_order=list(aa_order)
elif isinstance(aa_order,tuple):
    aa_order=list(aa_order)
if not (
    isinstance(aa_order,list)
    and len(aa_order)>=2
    and all(isinstance(x,str) and len(x)==1 for x in aa_order)
):
    aa_order=None

latest=persist.get("latest_snapshot_by_root") or {}
root_replay={}
replay_errors={}
dead_effective_counts=[]
working_effective_counts=[]

for root in sorted(all_roots):
    if root not in bindings:
        replay_errors[root]={
            "reason":"ROOT_BINDING_INCOMPLETE"
        }
        continue

    feature=bindings[root]["feature"]["document"]
    proot=bindings[root]["packing_root"]["document"]
    work=bindings[root]["workplan"]["document"]

    snapshot_path=pathlib.Path(latest[root]["path"]).resolve()
    snapshot=obj(snapshot_path)
    node=root_node(snapshot)
    if node is None:
        replay_errors[root]={
            "reason":"ROOT_NODE_NOT_RESOLVED"
        }
        continue
    sequence=node.get("sequence")
    if not isinstance(sequence,str):
        replay_errors[root]={
            "reason":"ROOT_SEQUENCE_NOT_RESOLVED"
        }
        continue

    source_rows=(
        ("WORKPLAN",work),
        ("PACKING_FEATURE",feature),
        ("PACKING_ROOT",proot),
    )

    legal_unique,legal_all=mask_hits_from_sources(
        source_rows,"legal_action_mask"
    )
    packing_unique,packing_all=mask_hits_from_sources(
        source_rows,"packing_action_mask"
    )
    seed_unique,seed_all=list_hits_from_sources(
        source_rows,"seed_mutation_positions_zero_based"
    )

    if len(legal_unique)!=1:
        replay_errors[root]={
            "reason":"LEGAL_ACTION_MASK_NOT_UNIQUE",
            "unique_count":len(legal_unique),
            "all_hits":[
                {
                    "source":x["source"],
                    "path":x["path"],
                    "shape":[len(x["value"]),len(x["value"][0])],
                }
                for x in legal_all
            ],
        }
        continue
    if len(packing_unique)!=1:
        replay_errors[root]={
            "reason":"PACKING_ACTION_MASK_NOT_UNIQUE",
            "unique_count":len(packing_unique),
            "all_hits":[
                {
                    "source":x["source"],
                    "path":x["path"],
                    "shape":[len(x["value"]),len(x["value"][0])],
                }
                for x in packing_all
            ],
        }
        continue

    legal=legal_unique[0]["value"]
    packing=packing_unique[0]["value"]
    effective=flatten_and(legal,packing)
    if effective is None:
        replay_errors[root]={
            "reason":"MASK_SHAPE_MISMATCH",
            "legal_shape":[len(legal),len(legal[0])],
            "packing_shape":[len(packing),len(packing[0])],
        }
        continue

    if len(legal)!=len(sequence):
        replay_errors[root]={
            "reason":"MASK_SEQUENCE_LENGTH_MISMATCH",
            "sequence_length":len(sequence),
            "mask_length":len(legal),
        }
        continue

    if aa_order is not None and len(legal[0])!=len(aa_order):
        replay_errors[root]={
            "reason":"MASK_AA_ORDER_WIDTH_MISMATCH",
            "mask_width":len(legal[0]),
            "aa_order_width":len(aa_order),
        }
        continue

    seed_positions=set()
    if len(seed_unique)==1:
        seed_value=seed_unique[0]["value"]
        if all(
            isinstance(x,int) and not isinstance(x,bool)
            for x in seed_value
        ):
            seed_positions=set(int(x) for x in seed_value)

    legal_coords=mask_true_coords(legal)
    packing_coords=mask_true_coords(packing)
    effective_coords=mask_true_coords(effective)

    action_rows=[]
    for position,aa_index in packing_coords:
        current_aa=sequence[position]
        target_aa=(
            aa_order[aa_index]
            if aa_order is not None
            else None
        )
        action_rows.append({
            "position_zero_based":position,
            "aa_index":aa_index,
            "current_aa":current_aa,
            "target_aa":target_aa,
            "identity_action":
                target_aa==current_aa
                if target_aa is not None
                else None,
            "legal_action":bool(legal[position][aa_index]),
            "packing_action":True,
            "effective_action":
                bool(effective[position][aa_index]),
            "seed_mutation_position":
                position in seed_positions,
        })

    child_actions=[]
    for child in node_records(snapshot):
        if child is node:
            continue
        if child.get("parent_node_id")!=node.get("node_id"):
            continue
        mutation=child_mutation(
            sequence,child.get("sequence")
        )
        child_actions.append({
            "child_node_id":child.get("node_id"),
            "mutation":mutation,
        })

    legal_count=len(legal_coords)
    packing_count=len(packing_coords)
    effective_count=len(effective_coords)

    if root in dead_roots:
        dead_effective_counts.append(effective_count)
    else:
        working_effective_counts.append(effective_count)

    all_packing_illegal=(
        packing_count>0
        and all(not row["legal_action"] for row in action_rows)
    )
    all_packing_identity=(
        packing_count>0
        and all(
            row["identity_action"] is True
            for row in action_rows
        )
    )
    all_packing_seed_positions=(
        packing_count>0
        and all(
            row["seed_mutation_position"]
            for row in action_rows
        )
    )
    illegal_packing_actions=[
        row for row in action_rows
        if not row["legal_action"]
    ]

    root_replay[root]={
        "group":"DEAD" if root in dead_roots else "WORKING",
        "sequence_length":len(sequence),
        "sequence":sequence,
        "legal_mask_source":{
            "source":legal_unique[0]["source"],
            "path":legal_unique[0]["path"],
        },
        "packing_mask_source":{
            "source":packing_unique[0]["source"],
            "path":packing_unique[0]["path"],
        },
        "mask_shape":[len(legal),len(legal[0])],
        "legal_action_true_count":legal_count,
        "packing_action_true_count":packing_count,
        "effective_action_true_count":effective_count,
        "seed_mutation_positions_zero_based":
            sorted(seed_positions),
        "packing_action_rows":action_rows,
        "illegal_packing_action_count":
            len(illegal_packing_actions),
        "all_packing_actions_illegal":
            all_packing_illegal,
        "all_packing_actions_identity":
            all_packing_identity,
        "all_packing_actions_on_seed_positions":
            all_packing_seed_positions,
        "snapshot_child_action_count":
            len(node.get("child_action_keys") or [])
            if isinstance(node.get("child_action_keys"),list)
            else None,
        "direct_child_mutations":child_actions,
        "remaining_budget":node.get("remaining_budget"),
        "expanded":node.get("expanded"),
    }

replay_exact=(len(root_replay)==10 and not replay_errors)
dead_effective_all_zero=(
    replay_exact
    and len(dead_effective_counts)==4
    and all(x==0 for x in dead_effective_counts)
)
working_effective_all_positive=(
    replay_exact
    and len(working_effective_counts)==6
    and all(x>0 for x in working_effective_counts)
)

# Cause pattern across dead roots.
dead_rows=[
    root_replay[root]
    for root in sorted(dead_roots)
    if root in root_replay
]
dead_all_packing_illegal=(
    len(dead_rows)==4
    and all(row["all_packing_actions_illegal"] for row in dead_rows)
)
dead_all_packing_identity=(
    len(dead_rows)==4
    and all(row["all_packing_actions_identity"] for row in dead_rows)
)
dead_all_packing_seed_positions=(
    len(dead_rows)==4
    and all(
        row["all_packing_actions_on_seed_positions"]
        for row in dead_rows
    )
)

# Source proof: persisted masks correspond to exact production field names.
exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
encode_fn=next(
    (
        node for node in ast.walk(exe_tree)
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="encode"
    ),
    None,
)
if encode_fn is None:
    raise RuntimeError("encode() not found")
encode_text=src(exe_source,encode_fn)
source_contract={
    "state_action_from_legal_action_mask":
        "source.legal_action_mask.copy()" in encode_text,
    "proposal_from_packing_mask":
        "proposal_action_mask = packing_mask.copy()" in encode_text,
    "effective_is_intersection":
        "effective = state_action & proposal_action_mask" in encode_text,
    "effective_empty_returns_none":
        (
            "not bool(effective.any())" in encode_text
            and "return None" in encode_text
        ),
}

if not binding_exact:
    classification="ROOT_BINDING_INCOMPLETE"
    next_action=(
        "R46_R14_R4_R3_R2_R1_TRACE_MASK_SOURCE_BINDING"
    )
elif not replay_exact:
    classification="PERSISTED_DYNAMIC_MASK_REPLAY_NOT_EXACT_FOR_ALL_ROOTS"
    next_action=(
        "R46_R14_R4_R3_R2_R1_TRACE_LEGAL_ACTION_MASK_PERSISTENCE_SOURCE"
    )
elif not all(source_contract.values()):
    classification="ENCODE_SOURCE_CONTRACT_DIFFERS_FROM_REPLAY_ASSUMPTION"
    next_action=(
        "R46_R14_R4_R3_R2_R1_TRACE_ENCODE_PACKING_MASK_ASSIGNMENT"
    )
elif dead_effective_all_zero and working_effective_all_positive:
    if dead_all_packing_identity:
        classification=(
            "DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_PROPOSALS_"
            "ARE_IDENTITY_ONLY"
        )
        next_action=(
            "R46_R14_R4_R3_R3_REPAIR_PACKING_ACTION_PROPOSAL_"
            "IDENTITY_FILTER_OR_INDEX_ALIGNMENT"
        )
    elif dead_all_packing_seed_positions:
        classification=(
            "DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_PROPOSALS_"
            "ARE_CONFINED_TO_SEED_MUTATION_POSITIONS_EXCLUDED_BY_LEGAL_MASK"
        )
        next_action=(
            "R46_R14_R4_R3_R3_REPAIR_PACKING_ACTION_POSITION_"
            "PROPOSAL_VS_LEGAL_MASK_CONTRACT"
        )
    elif dead_all_packing_illegal:
        classification=(
            "DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_MASK_AND_"
            "LEGAL_ACTION_MASK_ARE_DISJOINT"
        )
        next_action=(
            "R46_R14_R4_R3_R3_TRACE_ACTION_INDEX_POSITION_AA_"
            "CONVENTION_AND_REPAIR_MASK_ALIGNMENT"
        )
    else:
        classification=(
            "DEAD_ROOT_EFFECTIVE_MASK_ZERO_WITH_ROOT_SPECIFIC_"
            "DISJOINT_ACTION_PATTERN"
        )
        next_action=(
            "R46_R14_R4_R3_R3_TRACE_PER_ROOT_PACKING_PROPOSAL_"
            "CONSTRUCTION_AND_REPAIR"
        )
else:
    classification=(
        "PERSISTED_MASK_INTERSECTION_DOES_NOT_MATCH_DEAD_VS_WORKING_"
        "CHILD_PATTERN_DYNAMIC_PROVIDER_REPLAY_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R1_RECONSTRUCT_DYNAMIC_PACKING_PROVIDER_"
        "MASK_FOR_EXACT_ROOTS"
    )

checks={
    "root_binding_exact_10_roots":binding_exact,
    "amino_acid_order_resolved":
        aa_order is not None,
    "persisted_mask_replay_exact_10_roots":replay_exact,
    "encode_source_contract_exact":
        all(source_contract.values()),
    "dead_effective_action_count_all_zero":
        dead_effective_all_zero,
    "working_effective_action_count_all_positive":
        working_effective_all_positive,
    "dead_packing_actions_all_illegal":
        dead_all_packing_illegal,
    "dead_packing_actions_all_identity":
        dead_all_packing_identity,
    "dead_packing_actions_all_on_seed_positions":
        dead_all_packing_seed_positions,
}

report={
    "contract":"r46-r14-r4-r3-r2-exact-mask-intersection-replay-v1",
    "audit_mode":"READ_ONLY_PERSISTED_LEGAL_PACKING_EFFECTIVE_MASK_REPLAY",
    "classification":classification,
    "next_action":next_action,
    "dead_root_ids":sorted(dead_roots),
    "working_root_ids":sorted(working_roots),
    "amino_acid_order":aa_order,
    "artifact_paths":{
        "packing_feature_artifact":str(feature_path),
        "packing_root_artifact":str(packing_root_path),
        "primary_workplan":str(primary_path),
        "historical_workplan":str(historical_path),
    },
    "root_binding_errors":binding_errors,
    "root_replay":root_replay,
    "replay_errors":replay_errors,
    "dead_effective_counts":dead_effective_counts,
    "working_effective_counts":working_effective_counts,
    "source_contract":source_contract,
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

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print(
    "AMINO_ACID_ORDER="
    +("".join(d["amino_acid_order"]) if d["amino_acid_order"] else "UNRESOLVED")
)
print(
    "DEAD_EFFECTIVE_COUNTS="
    +json.dumps(d["dead_effective_counts"])
)
print(
    "WORKING_EFFECTIVE_COUNTS="
    +json.dumps(d["working_effective_counts"])
)

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_replay"].items()):
    print(
        "ROOT_MASK "
        f"group={row['group']} "
        f"root_id={root} "
        f"len={row['sequence_length']} "
        f"legal={row['legal_action_true_count']} "
        f"packing={row['packing_action_true_count']} "
        f"effective={row['effective_action_true_count']} "
        f"children={row['snapshot_child_action_count']} "
        f"seed_positions={row['seed_mutation_positions_zero_based']}"
    )
    for action in row["packing_action_rows"][:12]:
        print(
            "PACKING_ACTION "
            f"root_id={root} "
            f"pos={action['position_zero_based']} "
            f"current={action['current_aa']} "
            f"target={action['target_aa']} "
            f"legal={str(bool(action['legal_action'])).lower()} "
            f"effective={str(bool(action['effective_action'])).lower()} "
            f"identity={action['identity_action']} "
            f"seed_position={str(bool(action['seed_mutation_position'])).lower()}"
        )

for root,error in sorted(d["replay_errors"].items()):
    print(
        "REPLAY_ERROR "
        f"root_id={root} "
        f"reason={error['reason']}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_PERSISTED_LEGAL_PACKING_EFFECTIVE_MASK_REPLAY"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|AMINO_ACID_ORDER|DEAD_EFFECTIVE_COUNTS|WORKING_EFFECTIVE_COUNTS|CHECK |ROOT_MASK |PACKING_ACTION |REPLAY_ERROR )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_PROPOSALS_ARE_IDENTITY_ONLY)
      echo "R46_R14_DYNAMIC_MASK_ROOT_CAUSE=IDENTITY_ONLY_PACKING_PROPOSALS"
      echo "NEXT=R46_R14_R4_R3_R3_REPAIR_PACKING_ACTION_PROPOSAL_IDENTITY_FILTER_OR_INDEX_ALIGNMENT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_STATUS=PASS_ROOT_CAUSE"
      ;;
    DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_PROPOSALS_ARE_CONFINED_TO_SEED_MUTATION_POSITIONS_EXCLUDED_BY_LEGAL_MASK)
      echo "R46_R14_DYNAMIC_MASK_ROOT_CAUSE=SEED_POSITION_LEGAL_MASK_DISJOINT"
      echo "NEXT=R46_R14_R4_R3_R3_REPAIR_PACKING_ACTION_POSITION_PROPOSAL_VS_LEGAL_MASK_CONTRACT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_STATUS=PASS_ROOT_CAUSE"
      ;;
    DEAD_ROOT_EFFECTIVE_MASK_ZERO_BECAUSE_PACKING_MASK_AND_LEGAL_ACTION_MASK_ARE_DISJOINT)
      echo "R46_R14_DYNAMIC_MASK_ROOT_CAUSE=LEGAL_PACKING_MASK_DISJOINT"
      echo "NEXT=R46_R14_R4_R3_R3_TRACE_ACTION_INDEX_POSITION_AA_CONVENTION_AND_REPAIR_MASK_ALIGNMENT"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_STATUS=PASS_ROOT_CAUSE"
      ;;
    DEAD_ROOT_EFFECTIVE_MASK_ZERO_WITH_ROOT_SPECIFIC_DISJOINT_ACTION_PATTERN)
      echo "R46_R14_DYNAMIC_MASK_ROOT_CAUSE=ROOT_SPECIFIC_DISJOINT_PATTERN"
      echo "NEXT=R46_R14_R4_R3_R3_TRACE_PER_ROOT_PACKING_PROPOSAL_CONSTRUCTION_AND_REPAIR"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_STATUS=PASS_ROOT_CAUSE"
      ;;
    *)
      echo "R46_R14_DYNAMIC_MASK_ROOT_CAUSE=UNRESOLVED"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
