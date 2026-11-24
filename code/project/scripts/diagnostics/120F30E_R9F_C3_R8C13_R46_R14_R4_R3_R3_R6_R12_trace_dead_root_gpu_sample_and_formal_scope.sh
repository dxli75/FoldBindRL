#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R12"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_dead_root_gpu_sample_and_formal_scope_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r12_dead_root_sample_trace.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r12_details.txt"

SEARCH_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
PACKING_EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"

EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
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
R11_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R11_audit_dead_root_gpu_path_and_formal_parity_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R11_DIR" ] && [ -d "$R11_DIR" ] || fail 2 "R11_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R11_REPORT="$R11_DIR/r46_r14_r4_r3_r3_r6_r11_dead_root_formal_parity.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R11_REPORT" \
         "$SEARCH_SOURCE" "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$SEARCH_SOURCE" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SOURCE_SHA_DIFFERS"
[ "$(sha256sum "$CURRENT_WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "CURRENT_WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R11_REPORT" \
  "$SEARCH_SOURCE" "$CURRENT_WRAPPER" "$FORMAL_RUNNER" \
  "$PACKING_EVIDENCE_ROOT" \
  >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[3]).resolve()
R11_REPORT=pathlib.Path(sys.argv[4]).resolve()
SEARCH_SOURCE=pathlib.Path(sys.argv[5]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[6]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[7]).resolve()
PACKING_EVIDENCE_ROOT=pathlib.Path(sys.argv[8]).resolve()

EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

DEAD_ROOTS={
    "106fb9621672568b4b1dcfff33745950deef4093769e41466a3ae1beaa201d06",
    "380919f82e12dd8fd1a2199c36f292aa0c4df0565db05f0c38a6500723caca13",
    "81c0a1a05672af5ebb7533dd76a402fd7a0b8a532dadb44c3be32776def101c4",
    "98ea52229e82545f575fd321ecf2e7d3c59c15986e27e207f3691b5d58102a39",
}

def load(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def root_node(document:dict)->dict:
    nodes=document.get("nodes")
    if isinstance(nodes,dict):
        rows=[x for x in nodes.values() if isinstance(x,dict)]
    elif isinstance(nodes,list):
        rows=[x for x in nodes if isinstance(x,dict)]
    else:
        rows=[]
    roots=[x for x in rows if x.get("parent_node_id") in (None,"","None","null")]
    if len(roots)==1:
        return roots[0]
    roots=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
    ]
    if len(roots)==1:
        return roots[0]
    raise RuntimeError("root node not uniquely resolved")

def child_count(node:dict):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

def scalar_map(value:Any,prefix="",depth=0,max_depth=8):
    out={}
    if depth>max_depth:
        return out
    if isinstance(value,dict):
        for key,child in value.items():
            loc=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(scalar_map(child,loc,depth+1,max_depth))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            loc=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(scalar_map(child,loc,depth+1,max_depth))
    return out

def find_context_ids(document:dict):
    flat=scalar_map(document)
    values=set()
    for key,value in flat.items():
        if key.lower().endswith("context_id") and isinstance(value,str):
            values.add(value)
    return sorted(values)

def source_trace(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    # Function containing encode_leaf/infer_batch is the search function.
    candidate_functions=[]
    for fn in ast.walk(tree):
        if not isinstance(fn,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        text=seg(fn)
        if "encode_leaf(" in text and "infer_batch(" in text:
            candidate_functions.append(fn)

    if len(candidate_functions)!=1:
        raise RuntimeError(
            f"search function candidate count={len(candidate_functions)}"
        )
    fn=candidate_functions[0]

    rows=[]
    sample_none_if=[]
    expanded_true_assignments=[]
    infer_calls=[]
    encode_calls=[]
    expansion_like_calls=[]
    counter_mutations=[]

    for node in ast.walk(fn):
        text=""
        kind=None
        if isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
            if "sample is None" in text:
                sample_none_if.append({
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "test":text,
                    "body":seg(node),
                })
        elif isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
            text=seg(node); kind=type(node).__name__
            if "leaf.expanded = True" in text:
                expanded_true_assignments.append({
                    "line":node.lineno,
                    "text":text,
                })
            if any(token in text for token in (
                "neural_forward_backup_count",
                "total_leaf_backup_count",
                "fallback",
                "retry",
            )):
                counter_mutations.append({
                    "line":node.lineno,
                    "text":text,
                })
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
            try:
                called=ast.unparse(node.func)
            except Exception:
                called=""
            tail=called.split(".")[-1]
            if tail=="encode_leaf":
                encode_calls.append({"line":node.lineno,"call":text})
            if tail=="infer_batch":
                infer_calls.append({"line":node.lineno,"call":text})
            if any(token in tail.lower() for token in (
                "expand","child","action","sample","backup"
            )):
                expansion_like_calls.append({
                    "line":node.lineno,
                    "function":tail,
                    "call":text,
                })

        if text and any(token in text for token in (
            "sample is None",
            "leaf.expanded",
            "leaf.children",
            "_prepare_childless_expanded_retry",
            "encode_leaf",
            "infer_batch",
            "neural_forward_backup_count",
            "total_leaf_backup_count",
            "cached_value",
            "policy",
            "prior",
            "action",
            "child",
        )):
            rows.append({
                "line":node.lineno,
                "end_line":getattr(node,"end_lineno",node.lineno),
                "kind":kind,
                "text":text[:18000],
            })

    rows.sort(key=lambda x:(x["line"],x["kind"] or "",x["text"]))
    infer_calls.sort(key=lambda x:x["line"])
    encode_calls.sort(key=lambda x:x["line"])
    expansion_like_calls.sort(key=lambda x:(x["line"],x["function"]))
    counter_mutations.sort(key=lambda x:x["line"])

    # Counter writer locations project-wide, to infer semantics.
    counter_sites=defaultdict(list)
    for py in (P/"src"/"foldbindrl").rglob("*.py"):
        try:
            s=py.read_text(encoding="utf-8",errors="ignore")
            t=ast.parse(s)
        except Exception:
            continue
        if "neural_forward_backup_count" not in s and "total_leaf_backup_count" not in s:
            continue
        for node in ast.walk(t):
            tx=""
            if isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign,ast.Call)):
                try:
                    tx=ast.get_source_segment(s,node) or ast.unparse(node)
                except Exception:
                    tx=""
            for counter in ("neural_forward_backup_count","total_leaf_backup_count"):
                if counter in tx:
                    counter_sites[counter].append({
                        "path":str(py.resolve()),
                        "line":node.lineno,
                        "kind":type(node).__name__,
                        "text":tx[:10000],
                    })

    sample_none_repoison_source_proven=False
    for branch in sample_none_if:
        body=branch["body"]
        if "leaf.expanded = True" in body:
            sample_none_repoison_source_proven=True

    return {
        "path":str(path),
        "sha256":sha(path),
        "function":{
            "name":fn.name,
            "line":fn.lineno,
            "end_line":fn.end_lineno,
        },
        "sample_none_if":sample_none_if,
        "expanded_true_assignments":expanded_true_assignments,
        "sample_none_repoison_source_proven":
            sample_none_repoison_source_proven,
        "encode_calls":encode_calls,
        "infer_calls":infer_calls,
        "expansion_like_calls":expansion_like_calls,
        "counter_mutations":counter_mutations,
        "counter_sites":dict(counter_sites),
        "rows":rows,
    }

def class_trace(class_name:str):
    hits=[]
    for py in (P/"src"/"foldbindrl").rglob("*.py"):
        try:
            source=py.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        for node in tree.body:
            if isinstance(node,ast.ClassDef) and node.name==class_name:
                def seg(n):
                    try:
                        return ast.get_source_segment(source,n) or ast.unparse(n)
                    except Exception:
                        return ""
                methods=[]
                for child in node.body:
                    if isinstance(child,(ast.FunctionDef,ast.AsyncFunctionDef)):
                        text=seg(child)
                        methods.append({
                            "name":child.name,
                            "line":child.lineno,
                            "end_line":child.end_lineno,
                            "return_none_lines":[
                                n.lineno for n in ast.walk(child)
                                if isinstance(n,ast.Return)
                                and (
                                    n.value is None
                                    or (
                                        isinstance(n.value,ast.Constant)
                                        and n.value.value is None
                                    )
                                )
                            ],
                            "interesting_lines":[
                                {
                                    "line":n.lineno,
                                    "kind":type(n).__name__,
                                    "text":seg(n)[:12000],
                                }
                                for n in ast.walk(child)
                                if (
                                    isinstance(n,(ast.If,ast.Return,ast.Assign,ast.AnnAssign,ast.Call))
                                    and any(
                                        token in seg(n).lower()
                                        for token in (
                                            "return none",
                                            "effective",
                                            "packing",
                                            "candidate",
                                            "legal",
                                            "action",
                                            "rotamer",
                                            "sample",
                                            "mask",
                                            "child",
                                        )
                                    )
                                )
                            ][:120],
                        })
                hits.append({
                    "path":str(py.resolve()),
                    "sha256":sha(py),
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "methods":methods,
                })
    return hits

def runner_flags(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    return {
        "path":str(path),
        "sha256":sha(path),
        "flags":{
            "has_latest_snapshot_manifest":
                "latest-snapshot-manifest" in source
                or "latest_snapshot_manifest" in source,
            "has_snapshot_document_workplan_binding":
                'document["search_workplan_sha256"]' in source
                or "document['search_workplan_sha256']" in source,
            "has_snapshot_document_checkpoint_binding":
                'document["checkpoint_sha256"]' in source
                or "document['checkpoint_sha256']' " in source
                or "document['checkpoint_sha256']" in source,
            "has_snapshot_start_visit_authority":
                "_r46_snapshot_root_visits" in source
                and "restored_start_visit_counts" in source,
            "audit_wave_reuse_uses_wave_start_snapshots":
                "committed_snapshots=wave_start_snapshots" in source,
            "continuation_input_visits_use_wave_start_snapshots":
                "input_root_visit_counts" in source
                and "for row in wave_start_snapshots" in source,
        },
    }

pre=load(PRESTATE)
post=load(POSTAUDIT)
r11=load(R11_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if r11.get("dead_root_classification") != \
   "DEAD_ROOTS_REMAIN_REPOISONED_EXPANDED_CHILDLESS_AFTER_REAL_GPU_SIMULATION":
    raise RuntimeError("R11 dead-root classification differs")

for key in (
    "r10_core_search_pass",
    "dead_root_count_4",
    "working_root_count_6",
    "dead_all_visit_delta_plus_one",
    "dead_all_children_still_zero",
    "dead_all_node_count_unchanged",
    "childless_retry_helper_present",
    "childless_retry_helper_call_present",
    "childless_retry_once_per_wave_contract_present",
    "fresh_terminal_request_count_zero",
    "candidate_ledger_count_preserved",
    "native_backup_count_preserved",
    "terminal_event_count_preserved",
    "canary_authority_contract_complete",
):
    if (r11.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R11 prerequisite false: {key}")

if sha(SEARCH_SOURCE)!=EXPECTED_SEARCH_SHA:
    raise RuntimeError("search source SHA differs")
if sha(CURRENT_WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs")
if sha(FORMAL_RUNNER)!=EXPECTED_FORMAL_SHA:
    raise RuntimeError("formal runner SHA differs")

tree_results=post.get("tree_results") or {}
if len(tree_results)!=10:
    raise RuntimeError("R10 tree result inventory differs")

# Exact dead-root before/after documents.
dead_details={}
dead_context_ids=set()
for root in sorted(DEAD_ROOTS):
    before_path=pathlib.Path(pre["roots"][root]["path"]).resolve()
    after_path=pathlib.Path(tree_results[root]["path"]).resolve()
    before_doc=load(before_path)
    after_doc=load(after_path)
    before_root=root_node(before_doc)
    after_root=root_node(after_doc)
    context_ids=sorted(set(
        find_context_ids(before_doc)+find_context_ids(after_doc)
    ))
    dead_context_ids.update(context_ids)

    before_flat=scalar_map(before_doc)
    after_flat=scalar_map(after_doc)
    shared=set(before_flat)&set(after_flat)
    selected_deltas={}
    for key in sorted(shared):
        low=key.lower()
        if not any(token in low for token in (
            "neural_forward_backup",
            "total_leaf_backup",
            "fallback",
            "retry",
            "sample",
            "packing",
            "effective",
            "legal",
            "candidate",
            "cache_hit",
            "cache_miss",
        )):
            continue
        bv=before_flat[key]; av=after_flat[key]
        if bv!=av:
            change={"before":bv,"after":av}
            if isinstance(bv,(int,float)) and isinstance(av,(int,float)):
                change["delta"]=av-bv
            selected_deltas[key]=change

    dead_details[root]={
        "context_ids":context_ids,
        "before":{
            "path":str(before_path),
            "sha256":sha(before_path),
            "visits":int(before_root["visits"]),
            "children":child_count(before_root),
            "expanded":bool(before_root.get("expanded",False)),
            "node_count":len(before_doc.get("nodes") or []),
            "counters":before_doc.get("counters"),
        },
        "after":{
            "path":str(after_path),
            "sha256":sha(after_path),
            "visits":int(after_root["visits"]),
            "children":child_count(after_root),
            "expanded":bool(after_root.get("expanded",False)),
            "node_count":len(after_doc.get("nodes") or []),
            "counters":after_doc.get("counters"),
        },
        "selected_counter_deltas":selected_deltas,
    }

search_trace=source_trace(SEARCH_SOURCE)
encoder_hits=class_trace("DynamicPackingSampleEncoder")

# Extract all provider/cache/sample/packing/effective statistics from R10
# continuation and stdout.
stat_tokens=(
    "provider","packing","cache","sample","effective",
    "candidate","legal","rotamer","encoder","inference",
)
stats={}
for label,value in (
    ("continuation",(post.get("continuation") or {}).get("document") or {}),
    ("stdout",(post.get("wrapper_stdout") or {}).get("payload") or {}),
):
    flat=scalar_map(value)
    stats[label]={
        key:val for key,val in sorted(flat.items())
        if any(token in key.lower() for token in stat_tokens)
    }

# Inspect packing evidence by dead-root context ID and by direct root ID text.
packing_matches=defaultdict(list)
packing_total=0
if PACKING_EVIDENCE_ROOT.is_dir():
    for path in PACKING_EVIDENCE_ROOT.rglob("*.json"):
        packing_total+=1
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        matched_roots=set()
        for root in DEAD_ROOTS:
            if root in text:
                matched_roots.add(root)
        matched_contexts={
            context for context in dead_context_ids
            if context and context in text
        }
        if not matched_roots and not matched_contexts:
            continue
        try:
            doc=load(path)
            flat=scalar_map(doc)
        except Exception:
            doc={}
            flat={}
        interesting={
            key:value
            for key,value in flat.items()
            if any(token in key.lower() for token in (
                "context","root","position","residue","action",
                "candidate","accepted","rejected","effective",
                "legal","packing","rotamer","clash","score",
            ))
        }
        record={
            "path":str(path.resolve()),
            "sha256":sha(path),
            "matched_roots":sorted(matched_roots),
            "matched_contexts":sorted(matched_contexts),
            "interesting":interesting,
        }
        for root in matched_roots:
            packing_matches[root].append(record)
        if matched_contexts and not matched_roots:
            # Attribute context-only evidence to roots sharing that context.
            for root,row in dead_details.items():
                if set(row["context_ids"]) & matched_contexts:
                    packing_matches[root].append(record)

# Source-level inference semantics: if neural_forward_backup_count writers are
# strictly downstream of infer_batch, an observed +1 is evidence sample was not
# None and the inference/backup path ran.
infer_line=min(
    (row["line"] for row in search_trace["infer_calls"]),
    default=None,
)
neural_sites=search_trace["counter_sites"].get(
    "neural_forward_backup_count",[]
)
neural_local_sites=[
    row for row in neural_sites
    if pathlib.Path(row["path"]).resolve()==SEARCH_SOURCE
]
neural_after_infer=(
    infer_line is not None
    and bool(neural_local_sites)
    and all(int(row["line"])>infer_line for row in neural_local_sites)
)

dead_neural_plus_one=all(
    any(
        key.endswith("counters.neural_forward_backup_count")
        and change.get("delta")==1
        for key,change in row["selected_counter_deltas"].items()
    )
    for row in dead_details.values()
)
dead_total_leaf_plus_one=all(
    any(
        key.endswith("counters.total_leaf_backup_count")
        and change.get("delta")==1
        for key,change in row["selected_counter_deltas"].items()
    )
    for row in dead_details.values()
)

sample_non_none_inference_path_proven=(
    dead_neural_plus_one
    and neural_after_infer
)

# Does source still contain actual sample-none repoison path?
sample_none_repoison=search_trace["sample_none_repoison_source_proven"]

# Dynamic packing evidence summary.
packing_match_counts={
    root:len(records)
    for root,records in packing_matches.items()
}
all_dead_have_packing_evidence=all(
    packing_match_counts.get(root,0)>0
    for root in DEAD_ROOTS
)

# If sample was non-none and neural inference path ran, sample=None is not the
# explanation for this R10 wave. Remaining childlessness is downstream of
# inference: expansion/action construction or all candidate actions rejected.
if sample_non_none_inference_path_proven:
    if all_dead_have_packing_evidence:
        dead_classification=(
            "DEAD_ROOT_SAMPLE_NON_NONE_NEURAL_INFERENCE_RAN_CHILD_CREATION_FAILED_DOWNSTREAM_WITH_PACKING_EVIDENCE"
        )
        next_dead_action=(
            "TRACE_INFERENCE_TO_CHILD_EXPANSION_AND_EFFECTIVE_ACTION_REJECTION_FOR_FOUR_DEAD_ROOTS"
        )
    else:
        dead_classification=(
            "DEAD_ROOT_SAMPLE_NON_NONE_NEURAL_INFERENCE_RAN_CHILD_CREATION_FAILED_DOWNSTREAM"
        )
        next_dead_action=(
            "TRACE_INFERENCE_TO_CHILD_EXPANSION_ACTION_FILTERS_FOR_FOUR_DEAD_ROOTS"
        )
elif sample_none_repoison:
    dead_classification=(
        "SAMPLE_NONE_REPOISON_PATH_EXISTS_BUT_R10_DYNAMIC_SAMPLE_OUTCOME_NOT_PROVEN"
    )
    next_dead_action="INSTRUMENT_CANARY_ENCODER_SAMPLE_OUTCOME_WITHOUT_FORMAL_EXECUTION"
else:
    dead_classification=(
        "DEAD_ROOT_DYNAMIC_SAMPLE_AND_EXPANSION_CAUSE_UNRESOLVED"
    )
    next_dead_action="TRACE_DYNAMIC_SAMPLE_ENCODER_AND_CHILD_EXPANSION"

canary_flags=runner_flags(CURRENT_WRAPPER)
formal_flags=runner_flags(FORMAL_RUNNER)
required_features=[
    key for key,value in canary_flags["flags"].items()
    if value is True
]
formal_missing=[
    key for key in required_features
    if formal_flags["flags"].get(key) is not True
]

terminal_safe=all(
    (r11.get("checks") or {}).get(key) is True
    for key in (
        "fresh_terminal_request_count_zero",
        "candidate_ledger_count_preserved",
        "native_backup_count_preserved",
        "terminal_event_count_preserved",
    )
)

if not terminal_safe:
    classification="R10_TERMINAL_OR_BACKUP_SAFETY_NOT_PRESERVED"
    next_action="R46_R14_R4_R3_R3_R6_R13_AUDIT_TERMINAL_BACKUP_FAILURE"
elif formal_missing:
    classification="DEAD_ROOT_DOWNSTREAM_CHILD_CREATION_FAILURE_PROVEN_FORMAL_RUNNER_MIGRATION_STILL_REQUIRED"
    next_action="R46_R14_R4_R3_R3_R6_R13_TRACE_DEAD_ROOT_EXPANSION_FILTERS_AND_PREPARE_FORMAL_AUTHORITY_MIGRATION"
else:
    classification="DEAD_ROOT_DOWNSTREAM_CHILD_CREATION_FAILURE_PROVEN_FORMAL_RUNNER_PARITY_READY"
    next_action="R46_R14_R4_R3_R3_R6_R13_TRACE_DEAD_ROOT_EXPANSION_FILTERS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r12-dead-root-gpu-sample-formal-scope-v1",
    "audit_mode":"READ_ONLY_R10_DYNAMIC_SAMPLE_SOURCE_PACKING_EVIDENCE_AND_FORMAL_SCOPE_AUDIT",
    "classification":classification,
    "dead_root_classification":dead_classification,
    "next_dead_action":next_dead_action,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "dead_root_count_4":len(dead_details)==4,
        "dead_neural_forward_backup_plus_one_all_4":dead_neural_plus_one,
        "dead_total_leaf_backup_plus_one_all_4":dead_total_leaf_plus_one,
        "infer_batch_source_found":infer_line is not None,
        "neural_forward_counter_writer_found_in_search_source":
            bool(neural_local_sites),
        "neural_forward_counter_writer_after_infer_batch":
            neural_after_infer,
        "sample_non_none_inference_path_proven":
            sample_non_none_inference_path_proven,
        "sample_none_repoison_source_path_present":
            sample_none_repoison,
        "dynamic_packing_sample_encoder_class_found":
            bool(encoder_hits),
        "all_dead_roots_have_matching_packing_evidence":
            all_dead_have_packing_evidence,
        "terminal_and_exactly_once_invariants_preserved":
            terminal_safe,
        "canary_authority_contract_complete":
            all(canary_flags["flags"].values()),
        "formal_runner_authority_contract_complete":
            all(formal_flags["flags"].values()),
        "formal_runner_missing_canary_authority_features":
            bool(formal_missing),
        "source_snapshots_unchanged_all_10":
            (r11.get("checks") or {}).get(
                "source_snapshots_unchanged_all_10"
            ) is True,
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "dead_details":dead_details,
    "dead_context_ids":sorted(dead_context_ids),
    "search_trace":search_trace,
    "dynamic_packing_sample_encoder_hits":encoder_hits,
    "runtime_statistics":stats,
    "packing_evidence":{
        "root":str(PACKING_EVIDENCE_ROOT),
        "total_json_count":packing_total,
        "match_counts_by_dead_root":packing_match_counts,
        "matches_by_dead_root":dict(packing_matches),
    },
    "canary_contract":canary_flags,
    "formal_contract":formal_flags,
    "formal_missing_canary_authority_features":formal_missing,
    "terminal_safety":{
        key:(r11.get("checks") or {}).get(key)
        for key in (
            "fresh_terminal_request_count_zero",
            "candidate_ledger_count_preserved",
            "native_backup_count_preserved",
            "terminal_event_count_preserved",
        )
    },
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
print("NEXT_DEAD_ACTION="+d["next_dead_action"])
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

print("DEAD_CONTEXT_IDS="+json.dumps(d["dead_context_ids"]))
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))
print("PACKING_EVIDENCE_TOTAL_JSON_COUNT="+str(d["packing_evidence"]["total_json_count"]))
print("PACKING_EVIDENCE_MATCH_COUNTS="+json.dumps(d["packing_evidence"]["match_counts_by_dead_root"],sort_keys=True))

for root,row in sorted(d["dead_details"].items()):
    b=row["before"]; a=row["after"]
    print(
        "DEAD_ROOT_DYNAMIC "
        f"root_id={root} "
        f"context_ids={json.dumps(row['context_ids'])} "
        f"before_visits={b['visits']} after_visits={a['visits']} "
        f"before_children={b['children']} after_children={a['children']} "
        f"before_expanded={str(bool(b['expanded'])).lower()} "
        f"after_expanded={str(bool(a['expanded'])).lower()} "
        f"before_nodes={b['node_count']} after_nodes={a['node_count']}"
    )
    for key,change in sorted(row["selected_counter_deltas"].items()):
        print(
            "DEAD_DYNAMIC_DELTA "
            f"root_id={root} field={key} "
            f"before={change.get('before')} after={change.get('after')} "
            f"delta={change.get('delta')}"
        )

st=d["search_trace"]
print("SEARCH_FUNCTION="+st["function"]["name"])
print("SEARCH_FUNCTION_LINE="+str(st["function"]["line"]))
print("SAMPLE_NONE_REPOISON_SOURCE_PROVEN="+str(bool(st["sample_none_repoison_source_proven"])).lower())

for row in st["encode_calls"]:
    print(
        "ENCODE_CALL "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:7000]}"
    )
for row in st["infer_calls"]:
    print(
        "INFER_CALL "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:7000]}"
    )
for row in st["counter_sites"].get("neural_forward_backup_count",[])[:30]:
    print(
        "NEURAL_COUNTER_SITE "
        f"path={row['path']} line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:7000]}"
    )
for row in st["sample_none_if"]:
    print(
        "SAMPLE_NONE_SOURCE "
        f"line={row['line']} body={row['body'].replace(chr(10),' ')[:8000]}"
    )
for row in st["expansion_like_calls"][:80]:
    print(
        "EXPANSION_CALL "
        f"line={row['line']} function={row['function']} "
        f"call={row['call'].replace(chr(10),' ')[:8000]}"
    )
for row in st["rows"][:120]:
    print(
        "SEARCH_FLOW "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

for hit in d["dynamic_packing_sample_encoder_hits"]:
    print(
        "ENCODER_CLASS "
        f"path={hit['path']} line={hit['line']} sha={hit['sha256']}"
    )
    for method in hit["methods"]:
        print(
            "ENCODER_METHOD "
            f"name={method['name']} line={method['line']} "
            f"return_none_lines={json.dumps(method['return_none_lines'])}"
        )
        for row in method["interesting_lines"][:80]:
            print(
                "ENCODER_SOURCE "
                f"method={method['name']} line={row['line']} kind={row['kind']} "
                f"text={row['text'].replace(chr(10),' ')[:8000]}"
            )

for label,stats in d["runtime_statistics"].items():
    for key,value in list(stats.items())[:120]:
        print(
            "RUNTIME_STAT "
            f"origin={label} field={key} value={value}"
        )

for root,records in sorted(d["packing_evidence"]["matches_by_dead_root"].items()):
    for record in records[:40]:
        print(
            "PACKING_EVIDENCE "
            f"root_id={root} path={record['path']} sha={record['sha256']} "
            f"matched_contexts={json.dumps(record['matched_contexts'])}"
        )
        for key,value in list(record["interesting"].items())[:40]:
            print(
                "PACKING_FIELD "
                f"root_id={root} field={key} value={value}"
            )

for label,contract in (
    ("CANARY",d["canary_contract"]),
    ("FORMAL",d["formal_contract"]),
):
    for key,value in sorted(contract["flags"].items()):
        print(
            f"{label}_CONTRACT {key}={str(bool(value)).lower()}"
        )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R12_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_R10_DYNAMIC_SAMPLE_SOURCE_PACKING_EVIDENCE_AND_FORMAL_SCOPE_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(DEAD_ROOT_CLASSIFICATION|NEXT_DEAD_ACTION|NEXT_ACTION|CHECK |DEAD_CONTEXT_IDS|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|PACKING_EVIDENCE_TOTAL_JSON_COUNT|PACKING_EVIDENCE_MATCH_COUNTS|DEAD_ROOT_DYNAMIC |DEAD_DYNAMIC_DELTA |SEARCH_FUNCTION|SEARCH_FUNCTION_LINE|SAMPLE_NONE_REPOISON_SOURCE_PROVEN|ENCODE_CALL |INFER_CALL |NEURAL_COUNTER_SITE |SAMPLE_NONE_SOURCE |EXPANSION_CALL |SEARCH_FLOW |ENCODER_CLASS |ENCODER_METHOD |ENCODER_SOURCE |RUNTIME_STAT |PACKING_EVIDENCE |PACKING_FIELD |CANARY_CONTRACT |FORMAL_CONTRACT )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
