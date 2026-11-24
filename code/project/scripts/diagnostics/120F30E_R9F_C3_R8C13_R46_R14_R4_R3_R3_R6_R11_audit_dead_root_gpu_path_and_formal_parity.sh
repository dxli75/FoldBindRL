#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R11"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_dead_root_gpu_path_and_formal_parity_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r11_dead_root_formal_parity.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r11_details.txt"

CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
SEARCH_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TREE_SNAPSHOT_SOURCE="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
CONTINUATION_SOURCE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"

EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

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
[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$CURRENT_WRAPPER" \
         "$FORMAL_RUNNER" "$SEARCH_SOURCE" "$TREE_SNAPSHOT_SOURCE" \
         "$CONTINUATION_SOURCE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$CURRENT_WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "CURRENT_WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH_SOURCE" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SOURCE_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" \
  "$CURRENT_WRAPPER" "$FORMAL_RUNNER" "$SEARCH_SOURCE" \
  "$TREE_SNAPSHOT_SOURCE" "$CONTINUATION_SOURCE" \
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
CURRENT_WRAPPER=pathlib.Path(sys.argv[4]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[5]).resolve()
SEARCH_SOURCE=pathlib.Path(sys.argv[6]).resolve()
TREE_SNAPSHOT_SOURCE=pathlib.Path(sys.argv[7]).resolve()
CONTINUATION_SOURCE=pathlib.Path(sys.argv[8]).resolve()

EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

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

def node_count(document:dict):
    nodes=document.get("nodes")
    if isinstance(nodes,(dict,list)):
        return len(nodes)
    return None

def flatten_scalar_fields(value:Any,prefix="",depth=0,max_depth=6):
    out={}
    if depth>max_depth:
        return out
    if isinstance(value,dict):
        for key,child in value.items():
            loc=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(flatten_scalar_fields(child,loc,depth+1,max_depth))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            loc=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                out[loc]=child
            elif isinstance(child,(dict,list)):
                out.update(flatten_scalar_fields(child,loc,depth+1,max_depth))
    return out

def interesting_fields(document:dict):
    flat=flatten_scalar_fields(document)
    tokens=(
        "fallback","retry","childless","expand","sample","encoder",
        "packing","rotamer","effective","legal","candidate",
        "backup","terminal","visit","node_count","cache_hit","cache_miss",
    )
    return {
        key:value
        for key,value in flat.items()
        if any(token in key.lower() for token in tokens)
    }

def source_analysis(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    functions={}
    for node in tree.body:
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            functions[node.name]={
                "line":node.lineno,
                "end_line":node.end_lineno,
                "text":seg(node),
            }

    helper=functions.get("_prepare_childless_expanded_retry")
    calls=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        try:
            fn=ast.unparse(node.func).split(".")[-1]
        except Exception:
            continue
        if fn=="_prepare_childless_expanded_retry":
            calls.append({
                "line":node.lineno,
                "call":seg(node),
            })

    key_rows=[]
    for node in ast.walk(tree):
        text=""
        kind=None
        if isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=seg(node); kind="ASSIGN"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        elif isinstance(node,ast.Return):
            text=seg(node); kind="RETURN"
        if not text:
            continue
        if any(token in text for token in (
            "leaf.expanded",
            "not leaf.children",
            "sample is None",
            "_prepare_childless_expanded_retry",
            "fallback",
            "encode_leaf",
            "attempted_node_ids",
        )):
            key_rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:14000],
            })
    key_rows.sort(key=lambda x:(x["line"],x["kind"],x["text"]))
    return {
        "path":str(path),
        "sha256":sha(path),
        "helper":helper,
        "helper_calls":calls,
        "key_rows":key_rows,
    }

def runner_contract(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    rows=[]
    for node in ast.walk(tree):
        text=""
        kind=None
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=seg(node); kind="ASSIGN"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        elif isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        if not text:
            continue
        low=text.lower()
        if any(token in low for token in (
            "latest_snapshot",
            "restore_tree(",
            "expected_restore_workplan_sha256",
            "expected_restore_checkpoint_sha256",
            "wave_start_snapshots",
            "restored_start_visit_counts",
            "audit_wave_reuse(",
            "input_root_visit_counts",
            "historical_root_ids",
            "_resolve_task_authority",
        )):
            rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:16000],
            })
    rows.sort(key=lambda x:(x["line"],x["kind"],x["text"]))

    source_flags={
        "has_latest_snapshot_manifest":
            "latest-snapshot-manifest" in source
            or "latest_snapshot_manifest" in source,
        "has_snapshot_document_workplan_binding":
            'document["search_workplan_sha256"]' in source
            or "document['search_workplan_sha256']" in source,
        "has_snapshot_document_checkpoint_binding":
            'document["checkpoint_sha256"]' in source
            or "document['checkpoint_sha256']" in source,
        "has_snapshot_start_visit_authority":
            "_r46_snapshot_root_visits" in source
            and "restored_start_visit_counts" in source,
        "audit_wave_reuse_uses_wave_start_snapshots":
            "committed_snapshots=wave_start_snapshots" in source,
        "continuation_input_visits_use_wave_start_snapshots":
            "for row in wave_start_snapshots" in source
            and "input_root_visit_counts" in source,
    }

    return {
        "path":str(path),
        "sha256":sha(path),
        "flags":source_flags,
        "rows":rows,
    }

pre=load(PRESTATE)
post=load(POSTAUDIT)

if post.get("classification")!="VISIT_AUTHORITY_GPU3_CANARY_CORE_PASS_TREE_DECODE_PARTIAL":
    raise RuntimeError(
        "R10 classification differs: "+repr(post.get("classification"))
    )
if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core_search_pass is not true")
if post.get("full_tree_pass") is not False:
    raise RuntimeError("R10 full_tree_pass unexpectedly true")

r10_checks=post.get("checks") or {}
for key in (
    "continuation_cache_exists",
    "continuation_cache_sha_exact",
    "gpu_binding_verified",
    "input_root_visit_counts_equal_r9_frozen_all_10",
    "root_visit_delta_exactly_one_all_10",
    "source_snapshots_unchanged_all_10",
    "tree_snapshot_decoded_exact_10",
    "tree_visit_counts_match_continuation",
    "working_children_preserved",
    "preserved_native_terminal_backup_count_matches_prestate",
    "preserved_terminal_event_count_matches_prestate",
):
    if r10_checks.get(key) is not True:
        raise RuntimeError(f"R10 prerequisite false: {key}")
if r10_checks.get("dead_roots_children_recovered_exact_4") is not False:
    raise RuntimeError("R10 dead-root recovery unexpectedly true")

if sha(CURRENT_WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("current wrapper SHA differs")
if sha(FORMAL_RUNNER)!=EXPECTED_FORMAL_SHA:
    raise RuntimeError("formal runner SHA differs")
if sha(SEARCH_SOURCE)!=EXPECTED_SEARCH_SHA:
    raise RuntimeError("search source SHA differs")

tree_results=post.get("tree_results") or {}
if len(tree_results)!=10:
    raise RuntimeError("R10 decoded tree result count differs")

per_root={}
for root in sorted(pre["roots"]):
    before_meta=pre["roots"][root]
    after_meta=tree_results[root]

    before_path=pathlib.Path(before_meta["path"]).resolve()
    after_path=pathlib.Path(after_meta["path"]).resolve()
    before_doc=load(before_path)
    after_doc=load(after_path)
    before_root=root_node(before_doc)
    after_root=root_node(after_doc)

    before_children=child_count(before_root)
    after_children=child_count(after_root)
    before_visits=int(before_root["visits"])
    after_visits=int(after_root["visits"])

    per_root[root]={
        "is_dead_target":root in DEAD_ROOTS,
        "before":{
            "path":str(before_path),
            "sha256":sha(before_path),
            "wave_index":before_doc.get("wave_index"),
            "visits":before_visits,
            "children":before_children,
            "expanded":bool(before_root.get("expanded",False)),
            "remaining_budget":before_root.get("remaining_budget"),
            "node_count":node_count(before_doc),
            "value_sum":before_root.get("value_sum"),
            "cached_value":before_root.get("cached_value"),
            "interesting":interesting_fields(before_doc),
        },
        "after":{
            "path":str(after_path),
            "sha256":sha(after_path),
            "wave_index":after_doc.get("wave_index"),
            "visits":after_visits,
            "children":after_children,
            "expanded":bool(after_root.get("expanded",False)),
            "remaining_budget":after_root.get("remaining_budget"),
            "node_count":node_count(after_doc),
            "value_sum":after_root.get("value_sum"),
            "cached_value":after_root.get("cached_value"),
            "interesting":interesting_fields(after_doc),
        },
        "delta":{
            "visits":after_visits-before_visits,
            "children":(
                None
                if before_children is None or after_children is None
                else after_children-before_children
            ),
            "node_count":(
                None
                if node_count(before_doc) is None or node_count(after_doc) is None
                else node_count(after_doc)-node_count(before_doc)
            ),
        },
    }

dead_rows={root:row for root,row in per_root.items() if root in DEAD_ROOTS}
working_rows={root:row for root,row in per_root.items() if root not in DEAD_ROOTS}

dead_all_visit_plus_one=all(row["delta"]["visits"]==1 for row in dead_rows.values())
dead_all_children_zero=all(row["after"]["children"]==0 for row in dead_rows.values())
dead_all_node_count_unchanged=all(
    row["delta"]["node_count"] in (0,None)
    for row in dead_rows.values()
)
dead_after_expanded_values=sorted(set(
    row["after"]["expanded"] for row in dead_rows.values()
))
dead_before_expanded_values=sorted(set(
    row["before"]["expanded"] for row in dead_rows.values()
))

# Compare scalar counter-like fields before/after for dead roots.
counter_deltas={}
for root,row in dead_rows.items():
    b=row["before"]["interesting"]
    a=row["after"]["interesting"]
    shared=set(b)&set(a)
    diffs={}
    for key in sorted(shared):
        bv=b[key]; av=a[key]
        if isinstance(bv,(int,float)) and isinstance(av,(int,float)) and av!=bv:
            diffs[key]={"before":bv,"after":av,"delta":av-bv}
        elif av!=bv and any(tok in key.lower() for tok in ("fallback","retry","sample","expand","packing")):
            diffs[key]={"before":bv,"after":av}
    counter_deltas[root]=diffs

# Candidate dynamic signatures.
fallback_increment_roots=set()
retry_increment_roots=set()
sample_none_signal_roots=set()
packing_change_roots=set()

for root,diffs in counter_deltas.items():
    for key,change in diffs.items():
        low=key.lower()
        delta=change.get("delta")
        if "fallback" in low and isinstance(delta,(int,float)) and delta>0:
            fallback_increment_roots.add(root)
        if "retry" in low and isinstance(delta,(int,float)) and delta>0:
            retry_increment_roots.add(root)
        if "sample" in low and (
            "none" in low
            or change.get("after") in (None,True,"NONE","None")
        ):
            sample_none_signal_roots.add(root)
        if "packing" in low and change.get("before")!=change.get("after"):
            packing_change_roots.add(root)

search_analysis=source_analysis(SEARCH_SOURCE)
wrapper_contract=runner_contract(CURRENT_WRAPPER)
formal_contract=runner_contract(FORMAL_RUNNER)

helper_present=search_analysis["helper"] is not None
helper_call_present=len(search_analysis["helper_calls"])>=1
helper_text="" if search_analysis["helper"] is None else search_analysis["helper"]["text"]
helper_is_once_per_wave=(
    "attempted_node_ids" in helper_text
    and "node_id" in helper_text
    and "expanded" in helper_text
)
source_has_sample_none_poison=any(
    "sample is None" in row["text"] and "expanded" in row["text"]
    for row in search_analysis["key_rows"]
)

# Terminal / ledger / exactly-once invariants from R10 continuation.
cont=post.get("continuation") or {}
cont_doc=cont.get("document") or {}
fresh_terminal=cont_doc.get(
    "fresh_terminal_request_count",
    (post.get("wrapper_stdout") or {}).get("payload",{}).get(
        "fresh_terminal_request_count"
    ),
)
ledger_before=cont_doc.get("candidate_ledger_issued_count_before")
ledger_after=cont_doc.get("candidate_ledger_issued_count_after")
preserved_backup=post.get("preserved_native_terminal_backup_count")
preserved_events=post.get("preserved_terminal_event_count")
pre_backup=post.get("pre_native_terminal_backup_count")
pre_events=post.get("pre_terminal_event_count")

terminal_invariants={
    "fresh_terminal_request_count_zero":fresh_terminal==0,
    "ledger_count_preserved":(
        isinstance(ledger_before,int)
        and isinstance(ledger_after,int)
        and ledger_after==ledger_before
    ),
    "native_backup_count_preserved":(
        isinstance(pre_backup,int)
        and isinstance(preserved_backup,int)
        and preserved_backup==pre_backup
    ),
    "terminal_event_count_preserved":(
        isinstance(pre_events,int)
        and isinstance(preserved_events,int)
        and preserved_events==pre_events
    ),
}

# Formal-runner parity status.
formal_flags=formal_contract["flags"]
wrapper_flags=wrapper_contract["flags"]

required_canary_features=(
    "has_latest_snapshot_manifest",
    "has_snapshot_document_workplan_binding",
    "has_snapshot_document_checkpoint_binding",
    "has_snapshot_start_visit_authority",
    "audit_wave_reuse_uses_wave_start_snapshots",
    "continuation_input_visits_use_wave_start_snapshots",
)
canary_all_features=all(wrapper_flags.get(k) is True for k in required_canary_features)
formal_all_features=all(formal_flags.get(k) is True for k in required_canary_features)
formal_missing_features=[
    k for k in required_canary_features
    if wrapper_flags.get(k) is True and formal_flags.get(k) is not True
]

# Diagnose dead-root behavior conservatively.
if (
    dead_all_visit_plus_one
    and dead_all_children_zero
    and dead_all_node_count_unchanged
    and helper_present
    and helper_call_present
):
    if dead_after_expanded_values==[True] and len(fallback_increment_roots)==4:
        dead_classification=(
            "DEAD_ROOT_RETRY_PATH_RAN_BUT_CHILDLESS_FALLBACK_RECURRED_ON_REAL_GPU"
        )
    elif dead_after_expanded_values==[True]:
        dead_classification=(
            "DEAD_ROOTS_REMAIN_REPOISONED_EXPANDED_CHILDLESS_AFTER_REAL_GPU_SIMULATION"
        )
    elif dead_after_expanded_values==[False]:
        dead_classification=(
            "DEAD_ROOTS_LEFT_REOPENED_BUT_UNEXPANDED_AFTER_REAL_GPU_SIMULATION"
        )
    else:
        dead_classification=(
            "DEAD_ROOTS_VISITED_BUT_REMAIN_CHILDLESS_DYNAMIC_CAUSE_REQUIRES_PROVIDER_TRACE"
        )
else:
    dead_classification=(
        "DEAD_ROOT_STATE_DELTA_DOES_NOT_MATCH_EXPECTED_SINGLE_SIMULATION_RETRY_SHAPE"
    )

# Determine next action.
if not all(terminal_invariants.values()):
    classification="TERMINAL_OR_EXACTLY_ONCE_INVARIANT_FAILED_AFTER_R10"
    next_action="R46_R14_R4_R3_R3_R6_R12_AUDIT_TERMINAL_LEDGER_OR_BACKUP_FAILURE"
elif dead_all_children_zero:
    if formal_all_features:
        classification="R10_CORE_PASS_BUT_DEAD_ROOTS_STILL_CHILDLESS_FORMAL_PARITY_READY_DYNAMIC_PROVIDER_TRACE_REQUIRED"
        next_action="R46_R14_R4_R3_R3_R6_R12_TRACE_DEAD_ROOT_REAL_GPU_ENCODER_PACKING_SAMPLE_OUTCOME"
    else:
        classification="R10_CORE_PASS_DEAD_ROOTS_STILL_CHILDLESS_AND_FORMAL_RUNNER_LACKS_CANARY_AUTHORITY_FIXES"
        next_action="R46_R14_R4_R3_R3_R6_R12_TRACE_DEAD_ROOT_GPU_SAMPLE_AND_AUDIT_FORMAL_MIGRATION_SCOPE"
else:
    classification="R10_CORE_PASS_DEAD_ROOT_STATE_REQUIRES_FOCUSED_INTERPRETATION"
    next_action="R46_R14_R4_R3_R3_R6_R12_TRACE_DEAD_ROOT_STATE"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r11-dead-root-gpu-path-and-formal-parity-v1",
    "audit_mode":"READ_ONLY_R10_TREE_DELTA_TERMINAL_INVARIANT_AND_FORMAL_PARITY_AUDIT",
    "classification":classification,
    "dead_root_classification":dead_classification,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "r10_full_tree_pass_false":post.get("full_tree_pass") is False,
        "dead_root_count_4":len(dead_rows)==4,
        "working_root_count_6":len(working_rows)==6,
        "dead_all_visit_delta_plus_one":dead_all_visit_plus_one,
        "dead_all_children_still_zero":dead_all_children_zero,
        "dead_all_node_count_unchanged":dead_all_node_count_unchanged,
        "childless_retry_helper_present":helper_present,
        "childless_retry_helper_call_present":helper_call_present,
        "childless_retry_once_per_wave_contract_present":helper_is_once_per_wave,
        "legacy_sample_none_expanded_writer_present":source_has_sample_none_poison,
        "fallback_increment_all_dead_roots":
            fallback_increment_roots==DEAD_ROOTS,
        "retry_counter_increment_all_dead_roots":
            retry_increment_roots==DEAD_ROOTS,
        "packing_change_signal_all_dead_roots":
            packing_change_roots==DEAD_ROOTS,
        "fresh_terminal_request_count_zero":
            terminal_invariants["fresh_terminal_request_count_zero"],
        "candidate_ledger_count_preserved":
            terminal_invariants["ledger_count_preserved"],
        "native_backup_count_preserved":
            terminal_invariants["native_backup_count_preserved"],
        "terminal_event_count_preserved":
            terminal_invariants["terminal_event_count_preserved"],
        "canary_authority_contract_complete":canary_all_features,
        "formal_runner_authority_contract_complete":formal_all_features,
        "formal_runner_parity_exact":
            formal_flags==wrapper_flags,
        "source_snapshots_unchanged_all_10":
            r10_checks.get("source_snapshots_unchanged_all_10") is True,
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "dead_root_before_expanded_values":dead_before_expanded_values,
    "dead_root_after_expanded_values":dead_after_expanded_values,
    "fallback_increment_root_ids":sorted(fallback_increment_roots),
    "retry_increment_root_ids":sorted(retry_increment_roots),
    "sample_none_signal_root_ids":sorted(sample_none_signal_roots),
    "packing_change_root_ids":sorted(packing_change_roots),
    "per_root":per_root,
    "dead_root_counter_deltas":counter_deltas,
    "terminal_invariants":{
        "fresh_terminal_request_count":fresh_terminal,
        "candidate_ledger_issued_count_before":ledger_before,
        "candidate_ledger_issued_count_after":ledger_after,
        "pre_native_terminal_backup_count":pre_backup,
        "preserved_native_terminal_backup_count":preserved_backup,
        "pre_terminal_event_count":pre_events,
        "preserved_terminal_event_count":preserved_events,
        **terminal_invariants,
    },
    "search_source_analysis":search_analysis,
    "canary_wrapper_contract":wrapper_contract,
    "formal_runner_contract":formal_contract,
    "formal_missing_canary_authority_features":formal_missing_features,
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

ti=d["terminal_invariants"]
print("FRESH_TERMINAL_REQUEST_COUNT="+str(ti["fresh_terminal_request_count"]))
print("LEDGER_ISSUED_COUNT_BEFORE="+str(ti["candidate_ledger_issued_count_before"]))
print("LEDGER_ISSUED_COUNT_AFTER="+str(ti["candidate_ledger_issued_count_after"]))
print("PRE_NATIVE_TERMINAL_BACKUP_COUNT="+str(ti["pre_native_terminal_backup_count"]))
print("PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT="+str(ti["preserved_native_terminal_backup_count"]))
print("PRE_TERMINAL_EVENT_COUNT="+str(ti["pre_terminal_event_count"]))
print("PRESERVED_TERMINAL_EVENT_COUNT="+str(ti["preserved_terminal_event_count"]))

print("DEAD_ROOT_BEFORE_EXPANDED_VALUES="+json.dumps(d["dead_root_before_expanded_values"]))
print("DEAD_ROOT_AFTER_EXPANDED_VALUES="+json.dumps(d["dead_root_after_expanded_values"]))
print("FALLBACK_INCREMENT_ROOT_IDS="+json.dumps(d["fallback_increment_root_ids"]))
print("RETRY_INCREMENT_ROOT_IDS="+json.dumps(d["retry_increment_root_ids"]))
print("SAMPLE_NONE_SIGNAL_ROOT_IDS="+json.dumps(d["sample_none_signal_root_ids"]))
print("PACKING_CHANGE_ROOT_IDS="+json.dumps(d["packing_change_root_ids"]))
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))

for root,row in sorted(d["per_root"].items()):
    b=row["before"]; a=row["after"]; delta=row["delta"]
    print(
        "ROOT_DELTA "
        f"root_id={root} dead={str(bool(row['is_dead_target'])).lower()} "
        f"before_wave={b['wave_index']} after_wave={a['wave_index']} "
        f"before_visits={b['visits']} after_visits={a['visits']} "
        f"visit_delta={delta['visits']} "
        f"before_children={b['children']} after_children={a['children']} "
        f"child_delta={delta['children']} "
        f"before_expanded={str(bool(b['expanded'])).lower()} "
        f"after_expanded={str(bool(a['expanded'])).lower()} "
        f"before_nodes={b['node_count']} after_nodes={a['node_count']} "
        f"node_delta={delta['node_count']} "
        f"remaining_budget_before={b['remaining_budget']} "
        f"remaining_budget_after={a['remaining_budget']}"
    )

for root,diffs in sorted(d["dead_root_counter_deltas"].items()):
    for key,change in sorted(diffs.items()):
        print(
            "DEAD_COUNTER_DELTA "
            f"root_id={root} field={key} "
            f"before={change.get('before')} after={change.get('after')} "
            f"delta={change.get('delta')}"
        )

sa=d["search_source_analysis"]
print("SEARCH_SOURCE_SHA256="+sa["sha256"])
if sa["helper"] is not None:
    print(
        "CHILDLESS_RETRY_HELPER "
        f"line={sa['helper']['line']} end_line={sa['helper']['end_line']}"
    )
for row in sa["helper_calls"]:
    print(
        "CHILDLESS_RETRY_CALL "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:8000]}"
    )
for row in sa["key_rows"]:
    print(
        "SEARCH_KEY_SOURCE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

for label,contract in (
    ("CANARY",d["canary_wrapper_contract"]),
    ("FORMAL",d["formal_runner_contract"]),
):
    for key,value in sorted(contract["flags"].items()):
        print(f"{label}_CONTRACT {key}={str(bool(value)).lower()}")
    for row in contract["rows"][:80]:
        print(
            f"{label}_SOURCE line={row['line']} kind={row['kind']} "
            f"text={row['text'].replace(chr(10),' ')[:9000]}"
        )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R11_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_R10_TREE_DELTA_TERMINAL_INVARIANT_AND_FORMAL_PARITY_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(DEAD_ROOT_CLASSIFICATION|NEXT_ACTION|CHECK |FRESH_TERMINAL_REQUEST_COUNT|LEDGER_ISSUED_COUNT_BEFORE|LEDGER_ISSUED_COUNT_AFTER|PRE_NATIVE_TERMINAL_BACKUP_COUNT|PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT|PRE_TERMINAL_EVENT_COUNT|PRESERVED_TERMINAL_EVENT_COUNT|DEAD_ROOT_BEFORE_EXPANDED_VALUES|DEAD_ROOT_AFTER_EXPANDED_VALUES|FALLBACK_INCREMENT_ROOT_IDS|RETRY_INCREMENT_ROOT_IDS|SAMPLE_NONE_SIGNAL_ROOT_IDS|PACKING_CHANGE_ROOT_IDS|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|ROOT_DELTA |DEAD_COUNTER_DELTA |SEARCH_SOURCE_SHA256|CHILDLESS_RETRY_HELPER |CHILDLESS_RETRY_CALL |SEARCH_KEY_SOURCE |CANARY_CONTRACT |FORMAL_CONTRACT |CANARY_SOURCE |FORMAL_SOURCE )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
