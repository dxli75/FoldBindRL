#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R15"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_discover_inference_evidence_and_decision_schema_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r15_schema_discovery.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r15_details.txt"

SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"
DECISION_ROOT="$PROJECT/cache/on_demand_packing_decisions"

EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

R10_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_execute_visit_authority_gpu3_canary_*')"
R14_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R14_resolve_wave_proposal_and_packing_semantics_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R14_DIR" ] && [ -d "$R14_DIR" ] || fail 2 "R14_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R14_REPORT="$R14_DIR/r46_r14_r4_r3_r3_r6_r14_wave_proposal_packing_semantics.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R14_REPORT" \
         "$SEARCH" "$EXECUTOR" "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$CURRENT_WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] \
  || fail 2 "FORMAL_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R14_REPORT" \
  "$SEARCH" "$EXECUTOR" "$CURRENT_WRAPPER" "$FORMAL_RUNNER" \
  "$EVIDENCE_ROOT" "$DECISION_ROOT" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import Counter, defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[3]).resolve()
R14_REPORT=pathlib.Path(sys.argv[4]).resolve()
SEARCH=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[7]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[8]).resolve()
EVIDENCE_ROOT=pathlib.Path(sys.argv[9]).resolve()
DECISION_ROOT=pathlib.Path(sys.argv[10]).resolve()

EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

DEAD_ROOTS={
    "106fb9621672568b4b1dcfff33745950deef4093769e41466a3ae1beaa201d06",
    "380919f82e12dd8fd1a2199c36f292aa0c4df0565db05f0c38a6500723caca13",
    "81c0a1a05672af5ebb7533dd76a402fd7a0b8a532dadb44c3be32776def101c4",
    "98ea52229e82545f575fd321ecf2e7d3c59c15986e27e207f3691b5d58102a39",
}

HEX64=re.compile(r"^[0-9a-f]{64}$")

def load(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def flatten(value:Any,prefix="",depth=0,max_depth=14):
    out={}
    if depth>max_depth:
        return out
    if isinstance(value,dict):
        for key,child in value.items():
            loc=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(flatten(child,loc,depth+1,max_depth))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            loc=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(flatten(child,loc,depth+1,max_depth))
    return out

def schema_paths(value:Any,prefix="",depth=0,max_depth=10):
    rows=[]
    if depth>max_depth:
        return rows
    if isinstance(value,dict):
        for key,child in value.items():
            loc=f"{prefix}.{key}" if prefix else str(key)
            rows.append({
                "path":loc,
                "type":type(child).__name__,
                "size":len(child) if isinstance(child,(dict,list,str)) else None,
            })
            if isinstance(child,(dict,list)):
                rows.extend(schema_paths(child,loc,depth+1,max_depth))
    elif isinstance(value,list):
        for idx,child in enumerate(value[:100]):
            loc=f"{prefix}[{idx}]"
            rows.append({
                "path":loc,
                "type":type(child).__name__,
                "size":len(child) if isinstance(child,(dict,list,str)) else None,
            })
            if isinstance(child,(dict,list)):
                rows.extend(schema_paths(child,loc,depth+1,max_depth))
    return rows

def root_node(document:dict)->dict:
    nodes=document.get("nodes")
    if isinstance(nodes,dict):
        rows=[v for v in nodes.values() if isinstance(v,dict)]
    elif isinstance(nodes,list):
        rows=[v for v in nodes if isinstance(v,dict)]
    else:
        rows=[]
    roots=[r for r in rows if r.get("parent_node_id") in (None,"","None","null")]
    if len(roots)==1:
        return roots[0]
    roots=[
        r for r in rows
        if isinstance(r.get("mutation_history"),list)
        and len(r["mutation_history"])==0
    ]
    if len(roots)==1:
        return roots[0]
    raise RuntimeError("root node not uniquely resolved")

def first_suffix(flat:dict,suffix:str):
    hits=[]
    for key,value in flat.items():
        tail=re.sub(r"\[\d+\]$","",key.lower().split(".")[-1])
        if tail==suffix.lower():
            hits.append((key,value))
    hits.sort(key=lambda x:(len(x[0]),x[0]))
    return hits[0][1] if hits else None

def project_source_sites(tokens:tuple[str,...]):
    rows=[]
    for path in (P/"src"/"foldbindrl").rglob("*.py"):
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        if not any(token in source for token in tokens):
            continue
        for node in ast.walk(tree):
            text=""
            kind=None
            if isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
                try:
                    text=ast.get_source_segment(source,node) or ast.unparse(node)
                except Exception:
                    text=""
                kind=type(node).__name__
            elif isinstance(node,ast.Call):
                try:
                    text=ast.get_source_segment(source,node) or ast.unparse(node)
                except Exception:
                    text=""
                kind="CALL"
            elif isinstance(node,ast.Return):
                try:
                    text=ast.get_source_segment(source,node) or ast.unparse(node)
                except Exception:
                    text=""
                kind="RETURN"
            elif isinstance(node,ast.FunctionDef):
                try:
                    text=ast.get_source_segment(source,node) or ast.unparse(node)
                except Exception:
                    text=""
                kind="FUNCTION"
            if text and any(token in text for token in tokens):
                rows.append({
                    "path":str(path.resolve()),
                    "sha256":sha(path),
                    "line":node.lineno,
                    "kind":kind,
                    "text":text[:20000],
                })
    rows.sort(key=lambda r:(r["path"],r["line"],r["kind"]))
    return rows

def search_expand_return_contract():
    source=SEARCH.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(SEARCH),"exec")
    rows=[]
    ignored=0
    assigned=0
    appended=0
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        try:
            tail=ast.unparse(node.func).split(".")[-1]
        except Exception:
            continue
        if tail!="expand":
            continue
        text=ast.get_source_segment(source,node) or ast.unparse(node)
        parent_map={}
        for p in ast.walk(tree):
            for c in ast.iter_child_nodes(p):
                parent_map[c]=p
        parent=parent_map.get(node)
        usage=type(parent).__name__ if parent is not None else None
        if isinstance(parent,ast.Expr):
            ignored+=1
        elif isinstance(parent,(ast.Assign,ast.AnnAssign)):
            assigned+=1
        elif isinstance(parent,ast.Call):
            appended+=1
        rows.append({
            "line":node.lineno,
            "usage_parent_kind":usage,
            "call":text[:12000],
        })
    return {
        "calls":rows,
        "ignored_return_count":ignored,
        "assigned_return_count":assigned,
        "nested_call_count":appended,
    }

def json_refs_from_doc(document:dict,base_path:pathlib.Path):
    flat=flatten(document)
    refs=[]
    for key,value in flat.items():
        if not isinstance(value,str):
            continue
        candidate=None
        if value.startswith("/"):
            p=pathlib.Path(value)
            if p.is_file() and p.suffix.lower()==".json":
                candidate=p.resolve()
        elif HEX64.fullmatch(value):
            # Try common content-addressed roots.
            for root in (
                P/"cache"/"interleaved_mcts_tree_snapshots",
                P/"cache"/"interleaved_mcts_wave_runs",
                P/"cache"/"interleaved_mcts_continuations",
                P/"cache"/"internal_node_inference_evidence",
                P/"cache"/"mcts_internal_node_inference_evidence",
                P/"cache"/"on_demand_packing_evidence",
                P/"cache"/"on_demand_packing_decisions",
            ):
                p=root/f"{value}.json"
                if p.is_file():
                    candidate=p.resolve()
                    break
        if candidate is not None:
            refs.append({
                "field":key,
                "value":value,
                "path":str(candidate),
                "sha256":sha(candidate),
            })
    return refs

def proposal_blocks(value:Any,loc=""):
    rows=[]
    if isinstance(value,dict):
        props=value.get("proposals")
        if isinstance(props,list):
            rows.append({
                "location":loc,
                "root_id":value.get("root_id"),
                "node_id":value.get("node_id"),
                "contract":value.get("contract"),
                "proposal_count":len(props),
                "proposals":props,
            })
        for key,child in value.items():
            if isinstance(child,(dict,list)):
                rows.extend(
                    proposal_blocks(
                        child,
                        f"{loc}.{key}" if loc else str(key)
                    )
                )
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(proposal_blocks(child,f"{loc}[{idx}]"))
    return rows

pre=load(PRESTATE)
post=load(POSTAUDIT)
r14=load(R14_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if (r14.get("checks") or {}).get("r10_wave_artifact_present") is not True:
    raise RuntimeError("R14 did not resolve R10 wave artifact")
if int((r14.get("r10_wave_artifact") or {}).get("proposal_block_count",-1))!=0:
    raise RuntimeError("R14 proposal block count no longer zero")
if int((r14.get("decision_cache") or {}).get("canonical_index_key_count",-1))!=0:
    raise RuntimeError("R14 decision canonical index count no longer zero")

for path,expected,label in (
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

wave_path=pathlib.Path(
    (r14.get("r10_wave_artifact") or {})["path"]
).resolve()
if not wave_path.is_file():
    raise RuntimeError("R10 wave artifact missing")
wave_doc=load(wave_path)

# 1) Discover actual wave artifact schema and recursively follow JSON refs.
wave_schema=schema_paths(wave_doc)
wave_interesting=[
    row for row in wave_schema
    if any(tok in row["path"].lower() for tok in (
        "inference","evidence","proposal","provider","artifact","tree",
        "snapshot","packing","expand","child"
    ))
]
wave_refs=json_refs_from_doc(wave_doc,wave_path)

followed={}
queue=[pathlib.Path(row["path"]) for row in wave_refs]
seen={wave_path}
for depth in range(4):
    next_queue=[]
    for path in queue:
        path=path.resolve()
        if path in seen or not path.is_file():
            continue
        seen.add(path)
        try:
            doc=load(path)
        except Exception:
            continue
        blocks=proposal_blocks(doc)
        refs=json_refs_from_doc(doc,path)
        followed[str(path)]={
            "sha256":sha(path),
            "contract":doc.get("contract"),
            "schema_interesting":[
                row for row in schema_paths(doc)
                if any(tok in row["path"].lower() for tok in (
                    "inference","evidence","proposal","provider","artifact",
                    "tree","snapshot","packing","expand","child"
                ))
            ][:500],
            "proposal_blocks":blocks,
            "refs":refs,
        }
        next_queue.extend(pathlib.Path(row["path"]) for row in refs)
    queue=next_queue

all_followed_blocks=[]
for path,row in followed.items():
    for block in row["proposal_blocks"]:
        all_followed_blocks.append({"source_path":path,**block})

# 2) Prove whether tree.expand() return is discarded.
expand_return_contract=search_expand_return_contract()

# 3) Project-wide source sites for inference-evidence persistence.
inference_source_sites=project_source_sites((
    "build_internal_node_inference_evidence",
    "internal_node_inference_evidence",
    "inference_evidence",
))
decision_source_sites=project_source_sites((
    "on_demand_packing_decisions",
    "persistent_packing_cache_root",
    "request_fingerprint",
    "packing_decision",
))

# 4) Dead-root evidence schema: use exact context+sequence matching, and
# report the full decision_evidence subtree / semantic keys.
dead_identity={}
for root in sorted(DEAD_ROOTS):
    path=pathlib.Path(pre["roots"][root]["path"]).resolve()
    doc=load(path)
    node=root_node(doc)
    flat=flatten(doc)
    dead_identity[root]={
        "context_id":first_suffix(flat,"context_id"),
        "current_sequence":str(node["sequence"]),
        "remaining_budget":int(node["remaining_budget"]),
    }

evidence_records=defaultdict(list)
if EVIDENCE_ROOT.is_dir():
    for path in EVIDENCE_ROOT.rglob("*.json"):
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        context=first_suffix(flat,"context_id")
        sequence=first_suffix(flat,"current_sequence")
        matched=None
        for root,ident in dead_identity.items():
            if (
                str(context)==str(ident["context_id"])
                and str(sequence)==str(ident["current_sequence"])
            ):
                matched=root
                break
        if matched is None:
            continue

        decision_fields={
            key:value for key,value in flat.items()
            if (
                key.lower().startswith("decision_evidence.")
                or any(tok in key.lower() for tok in (
                    "feasible","decision_reason","packing_fingerprints",
                    "evaluated_candidate_count","request_fingerprint",
                    "evidence_fingerprint","tree_outcome","accepted"
                ))
            )
        }
        evidence_records[matched].append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "top_level_keys":sorted(doc.keys()),
            "schema_paths":schema_paths(doc)[:500],
            "decision_fields":decision_fields,
            "full_scalars":flat,
        })

# 5) Decision cache schema discovery: inspect a bounded but representative
# set and identify actual identity/cache-key fields.
decision_samples=[]
decision_key_counter=Counter()
decision_semantic_counter=Counter()
decision_contracts=Counter()
decision_total=0
if DECISION_ROOT.is_dir():
    paths=sorted(DECISION_ROOT.rglob("*.json"))
    decision_total=len(paths)
    # Up to 48 files across beginning/middle/end for schema diversity.
    indices=[]
    if paths:
        n=len(paths)
        for i in range(min(16,n)):
            indices.append(i)
        for i in range(max(0,n//2-8),min(n,n//2+8)):
            indices.append(i)
        for i in range(max(0,n-16),n):
            indices.append(i)
    for i in sorted(set(indices)):
        path=paths[i]
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        decision_contracts[str(doc.get("contract"))]+=1
        for key in flat:
            low=key.lower()
            if any(tok in low for tok in (
                "request","identity","fingerprint","context","sequence",
                "position","amino","scaffold","pose"
            )):
                decision_key_counter[key]+=1
            if any(tok in low for tok in (
                "feasible","reason","status","packing","candidate",
                "accepted","rejected","outcome","rotamer","clash"
            )):
                decision_semantic_counter[key]+=1
        decision_samples.append({
            "path":str(path.resolve()),
            "filename":path.name,
            "sha256":sha(path),
            "contract":doc.get("contract"),
            "top_level_keys":sorted(doc.keys()),
            "key_fields":{
                key:value for key,value in flat.items()
                if any(tok in key.lower() for tok in (
                    "request","identity","fingerprint","context","sequence",
                    "position","amino","scaffold","pose"
                ))
            },
            "semantic_fields":{
                key:value for key,value in flat.items()
                if any(tok in key.lower() for tok in (
                    "feasible","reason","status","packing","candidate",
                    "accepted","rejected","outcome","rotamer","clash"
                ))
            },
        })

# 6) Try filename/fingerprint joins from dead evidence to decision cache.
decision_by_stem={}
if DECISION_ROOT.is_dir():
    for path in DECISION_ROOT.rglob("*.json"):
        decision_by_stem[path.stem]=path.resolve()

filename_joins=defaultdict(list)
for root,records in evidence_records.items():
    for record in records:
        flat=record["full_scalars"]
        fps=sorted(set(
            str(v) for k,v in flat.items()
            if "fingerprint" in k.lower()
            and isinstance(v,str)
            and HEX64.fullmatch(v)
        ))
        matches=[]
        for fp in fps:
            path=decision_by_stem.get(fp)
            if path is not None:
                try:
                    doc=load(path)
                    f=flatten(doc)
                except Exception:
                    continue
                matches.append({
                    "fingerprint":fp,
                    "path":str(path),
                    "sha256":sha(path),
                    "contract":doc.get("contract"),
                    "top_level_keys":sorted(doc.keys()),
                    "semantic_fields":{
                        key:value for key,value in f.items()
                        if any(tok in key.lower() for tok in (
                            "feasible","reason","status","packing","candidate",
                            "accepted","rejected","outcome","rotamer","clash"
                        ))
                    },
                    "key_fields":{
                        key:value for key,value in f.items()
                        if any(tok in key.lower() for tok in (
                            "request","identity","fingerprint","context","sequence",
                            "position","amino","scaffold","pose"
                        ))
                    },
                })
        filename_joins[root].append({
            "evidence_path":record["path"],
            "fingerprints":fps,
            "matches":matches,
        })

filename_join_count_by_root={
    root:sum(len(row["matches"]) for row in rows)
    for root,rows in filename_joins.items()
}
all_dead_have_filename_join=all(
    filename_join_count_by_root.get(root,0)>0
    for root in DEAD_ROOTS
)

# 7) Check whether evidence itself already contains decisive feasibility/reason.
evidence_semantic_summary={}
for root,records in evidence_records.items():
    feasible_true=0
    feasible_false=0
    reasons=Counter()
    statuses=Counter()
    for record in records:
        for key,value in record["decision_fields"].items():
            low=key.lower()
            if "feasible" in low and isinstance(value,bool):
                if value: feasible_true+=1
                else: feasible_false+=1
            if "reason" in low and value is not None:
                reasons[str(value)]+=1
            if any(tok in low for tok in ("status","outcome")) and value is not None:
                statuses[str(value)]+=1
    evidence_semantic_summary[root]={
        "record_count":len(records),
        "feasible_true_count":feasible_true,
        "feasible_false_count":feasible_false,
        "reasons":dict(sorted(reasons.items())),
        "statuses":dict(sorted(statuses.items())),
    }

all_dead_evidence_explicitly_rejected=all(
    evidence_semantic_summary.get(root,{}).get("record_count")==8
    and evidence_semantic_summary[root]["feasible_false_count"]>=8
    and evidence_semantic_summary[root]["feasible_true_count"]==0
    for root in DEAD_ROOTS
)

expand_return_ignored=(
    expand_return_contract["ignored_return_count"]>=1
    and expand_return_contract["assigned_return_count"]==0
)

# Formal migration remains frozen.
formal_missing=(r14.get("formal_missing_canary_authority_features") or [])

if all_dead_evidence_explicitly_rejected:
    classification="DEAD_ROOT_PROVIDER_REJECTION_PROVEN_DIRECTLY_FROM_PACKING_EVIDENCE_FORMAL_MIGRATION_FROZEN"
    dead_classification="ALL_FOUR_DEAD_ROOTS_HAVE_EIGHT_EXPLICIT_INFEASIBLE_PACKING_EVIDENCE_RECORDS"
    next_action="R46_R14_R4_R3_R3_R6_R16_COMPARE_DEAD_VS_WORKING_PACKING_REJECTION_REASONS_AND_GATE_STRICTNESS"
elif all_dead_have_filename_join:
    classification="DECISION_CACHE_FILENAME_JOIN_RECOVERED_PACKING_SEMANTICS_FORMAL_MIGRATION_FROZEN"
    dead_classification="PACKING_DECISION_CACHE_IDENTITY_IS_CONTENT_ADDRESS_FILENAME_NOT_EMBEDDED_CANONICAL_FIELDS"
    next_action="R46_R14_R4_R3_R3_R6_R16_INTERPRET_JOINED_DECISIONS_DEAD_VS_WORKING"
elif expand_return_ignored:
    classification="INTERNAL_NODE_INFERENCE_EVIDENCE_RETURN_DISCARDED_DECISION_SCHEMA_STILL_REQUIRES_SOURCE_KEY_TRACE"
    dead_classification="R10_WAVE_ARTIFACT_HAS_NO_PROPOSALS_BECAUSE_TREE_EXPAND_RETURN_IS_DISCARDED"
    next_action="R46_R14_R4_R3_R3_R6_R16_TRACE_PERSISTENT_PACKING_CACHE_KEY_CONSTRUCTION_AND_EVIDENCE_DECISION_FIELDS"
else:
    classification="INFERENCE_EVIDENCE_AND_DECISION_SCHEMA_REQUIRE_FURTHER_TRACE"
    dead_classification="R14_ZERO_PROPOSAL_BLOCKS_EXPLAINED_ONLY_PARTIALLY"
    next_action="R46_R14_R4_R3_R3_R6_R16_TRACE_EVIDENCE_PERSISTENCE_AND_DECISION_CACHE_SCHEMA"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r15-schema-discovery-v1",
    "audit_mode":"READ_ONLY_WAVE_SCHEMA_EXPAND_RETURN_EVIDENCE_AND_DECISION_CACHE_DISCOVERY",
    "classification":classification,
    "dead_root_classification":dead_classification,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "r14_wave_proposal_block_count_zero":
            int((r14.get("r10_wave_artifact") or {}).get(
                "proposal_block_count",-1
            ))==0,
        "r14_decision_canonical_index_zero":
            int((r14.get("decision_cache") or {}).get(
                "canonical_index_key_count",-1
            ))==0,
        "wave_artifact_schema_discovered":bool(wave_schema),
        "wave_artifact_json_refs_found":bool(wave_refs),
        "followed_json_refs_present":bool(followed),
        "proposal_blocks_found_in_followed_refs":
            bool(all_followed_blocks),
        "tree_expand_return_discarded_by_search":
            expand_return_ignored,
        "internal_node_inference_evidence_source_sites_found":
            bool(inference_source_sites),
        "packing_decision_cache_source_sites_found":
            bool(decision_source_sites),
        "all_dead_roots_have_eight_evidence_records":
            all(
                len(evidence_records.get(root,[]))==8
                for root in DEAD_ROOTS
            ),
        "evidence_contains_explicit_rejection_for_all_dead_roots":
            all_dead_evidence_explicitly_rejected,
        "decision_cache_schema_samples_present":
            bool(decision_samples),
        "all_dead_roots_have_filename_fingerprint_decision_join":
            all_dead_have_filename_join,
        "terminal_and_exactly_once_invariants_preserved":
            (r14.get("checks") or {}).get(
                "terminal_and_exactly_once_invariants_preserved"
            ) is True,
        "formal_runner_migration_still_required":
            bool(formal_missing),
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "r10_wave_artifact":{
        "path":str(wave_path),
        "sha256":sha(wave_path),
        "top_level_keys":sorted(wave_doc.keys()),
        "schema_interesting":wave_interesting[:1000],
        "json_refs":wave_refs,
    },
    "followed_json_documents":followed,
    "followed_proposal_blocks":all_followed_blocks,
    "search_expand_return_contract":expand_return_contract,
    "inference_evidence_source_sites":inference_source_sites,
    "decision_cache_source_sites":decision_source_sites,
    "dead_identity":dead_identity,
    "packing_evidence_by_dead_root":dict(evidence_records),
    "packing_evidence_semantic_summary":evidence_semantic_summary,
    "decision_cache_schema":{
        "root":str(DECISION_ROOT),
        "total_json_count":decision_total,
        "contracts":dict(decision_contracts),
        "key_field_frequency":dict(decision_key_counter.most_common(200)),
        "semantic_field_frequency":
            dict(decision_semantic_counter.most_common(200)),
        "samples":decision_samples,
    },
    "filename_fingerprint_joins_by_root":dict(filename_joins),
    "filename_fingerprint_join_count_by_root":
        filename_join_count_by_root,
    "formal_missing_canary_authority_features":formal_missing,
    "source_modified":False,
    "formal_runner_modified":False,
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
print("DEAD_ROOT_CLASSIFICATION="+d["dead_root_classification"])
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

wa=d["r10_wave_artifact"]
print("R10_WAVE_ARTIFACT="+wa["path"])
print("R10_WAVE_ARTIFACT_SHA256="+wa["sha256"])
print("R10_WAVE_TOP_LEVEL_KEYS="+json.dumps(wa["top_level_keys"]))
print("R10_WAVE_JSON_REF_COUNT="+str(len(wa["json_refs"])))
print("FOLLOWED_JSON_DOCUMENT_COUNT="+str(len(d["followed_json_documents"])))
print("FOLLOWED_PROPOSAL_BLOCK_COUNT="+str(len(d["followed_proposal_blocks"])))

erc=d["search_expand_return_contract"]
print("EXPAND_CALL_COUNT="+str(len(erc["calls"])))
print("EXPAND_RETURN_IGNORED_COUNT="+str(erc["ignored_return_count"]))
print("EXPAND_RETURN_ASSIGNED_COUNT="+str(erc["assigned_return_count"]))
for row in erc["calls"]:
    print(
        "EXPAND_CALL_USAGE "
        f"line={row['line']} parent={row['usage_parent_kind']} "
        f"call={row['call'].replace(chr(10),' ')[:8000]}"
    )

for row in wa["schema_interesting"][:300]:
    print(
        "WAVE_SCHEMA "
        f"path={row['path']} type={row['type']} size={row['size']}"
    )
for row in wa["json_refs"][:100]:
    print(
        "WAVE_JSON_REF "
        f"field={row['field']} path={row['path']} sha={row['sha256']}"
    )

for path,row in list(d["followed_json_documents"].items())[:120]:
    print(
        "FOLLOWED_JSON "
        f"path={path} sha={row['sha256']} contract={row['contract']} "
        f"proposal_blocks={len(row['proposal_blocks'])} refs={len(row['refs'])}"
    )

for row in d["inference_evidence_source_sites"][:120]:
    print(
        "INFERENCE_EVIDENCE_SOURCE "
        f"path={row['path']} line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

for row in d["decision_cache_source_sites"][:160]:
    print(
        "DECISION_CACHE_SOURCE "
        f"path={row['path']} line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

for root,summary in sorted(d["packing_evidence_semantic_summary"].items()):
    print(
        "EVIDENCE_SEMANTIC_SUMMARY "
        f"root_id={root} records={summary['record_count']} "
        f"feasible_true={summary['feasible_true_count']} "
        f"feasible_false={summary['feasible_false_count']} "
        f"reasons={json.dumps(summary['reasons'],sort_keys=True)} "
        f"statuses={json.dumps(summary['statuses'],sort_keys=True)}"
    )

for root,records in sorted(d["packing_evidence_by_dead_root"].items()):
    for record in records:
        print(
            "DEAD_PACKING_EVIDENCE "
            f"root_id={root} path={record['path']} sha={record['sha256']} "
            f"top_keys={json.dumps(record['top_level_keys'])}"
        )
        for key,value in sorted(record["decision_fields"].items()):
            print(
                "DEAD_EVIDENCE_FIELD "
                f"root_id={root} field={key} value={value}"
            )

dc=d["decision_cache_schema"]
print("DECISION_CACHE_TOTAL_JSON_COUNT="+str(dc["total_json_count"]))
print("DECISION_CACHE_CONTRACTS="+json.dumps(dc["contracts"],sort_keys=True))
print("DECISION_KEY_FIELD_FREQUENCY="+json.dumps(dc["key_field_frequency"],sort_keys=True))
print("DECISION_SEMANTIC_FIELD_FREQUENCY="+json.dumps(dc["semantic_field_frequency"],sort_keys=True))

for sample in dc["samples"][:24]:
    print(
        "DECISION_SCHEMA_SAMPLE "
        f"path={sample['path']} filename={sample['filename']} "
        f"contract={sample['contract']} "
        f"top_keys={json.dumps(sample['top_level_keys'])} "
        f"key_fields={json.dumps(sample['key_fields'],sort_keys=True)} "
        f"semantic_fields={json.dumps(sample['semantic_fields'],sort_keys=True)}"
    )

print(
    "FILENAME_FINGERPRINT_JOIN_COUNT_BY_ROOT="
    +json.dumps(d["filename_fingerprint_join_count_by_root"],sort_keys=True)
)
for root,joins in sorted(d["filename_fingerprint_joins_by_root"].items()):
    for row in joins:
        if not row["matches"]:
            continue
        print(
            "FILENAME_JOIN "
            f"root_id={root} evidence_path={row['evidence_path']} "
            f"fingerprints={json.dumps(row['fingerprints'])} "
            f"match_count={len(row['matches'])}"
        )
        for match in row["matches"]:
            print(
                "FILENAME_JOIN_DECISION "
                f"root_id={root} fp={match['fingerprint']} "
                f"path={match['path']} contract={match['contract']} "
                f"key_fields={json.dumps(match['key_fields'],sort_keys=True)} "
                f"semantic_fields={json.dumps(match['semantic_fields'],sort_keys=True)}"
            )

print(
    "FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="
    +json.dumps(d["formal_missing_canary_authority_features"])
)
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R15_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_WAVE_SCHEMA_EXPAND_RETURN_EVIDENCE_AND_DECISION_CACHE_DISCOVERY"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(DEAD_ROOT_CLASSIFICATION|NEXT_ACTION|CHECK |R10_WAVE_ARTIFACT|R10_WAVE_ARTIFACT_SHA256|R10_WAVE_TOP_LEVEL_KEYS|R10_WAVE_JSON_REF_COUNT|FOLLOWED_JSON_DOCUMENT_COUNT|FOLLOWED_PROPOSAL_BLOCK_COUNT|EXPAND_CALL_COUNT|EXPAND_RETURN_IGNORED_COUNT|EXPAND_RETURN_ASSIGNED_COUNT|EXPAND_CALL_USAGE |WAVE_SCHEMA |WAVE_JSON_REF |FOLLOWED_JSON |INFERENCE_EVIDENCE_SOURCE |DECISION_CACHE_SOURCE |EVIDENCE_SEMANTIC_SUMMARY |DEAD_PACKING_EVIDENCE |DEAD_EVIDENCE_FIELD |DECISION_CACHE_TOTAL_JSON_COUNT|DECISION_CACHE_CONTRACTS|DECISION_KEY_FIELD_FREQUENCY|DECISION_SEMANTIC_FIELD_FREQUENCY|DECISION_SCHEMA_SAMPLE |FILENAME_FINGERPRINT_JOIN_COUNT_BY_ROOT|FILENAME_JOIN |FILENAME_JOIN_DECISION |FORMAL_MISSING_CANARY_AUTHORITY_FEATURES)' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
