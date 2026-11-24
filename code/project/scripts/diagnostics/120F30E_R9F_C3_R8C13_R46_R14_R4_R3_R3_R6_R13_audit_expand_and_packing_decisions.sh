#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R13"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_expand_and_packing_decisions_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r13_expand_packing.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r13_details.txt"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"
DECISION_ROOT="$PROJECT/cache/on_demand_packing_decisions"

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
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
R12_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R12_trace_dead_root_gpu_sample_and_formal_scope_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R12_DIR" ] && [ -d "$R12_DIR" ] || fail 2 "R12_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R12_REPORT="$R12_DIR/r46_r14_r4_r3_r3_r6_r12_dead_root_sample_trace.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R12_REPORT" \
         "$EXECUTOR" "$SEARCH" "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$SEARCH" | awk '{print $1}')" = "$EXPECTED_SEARCH_SHA" ] \
  || fail 2 "SEARCH_SHA_DIFFERS"
[ "$(sha256sum "$CURRENT_WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] \
  || fail 2 "FORMAL_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R12_REPORT" \
  "$EXECUTOR" "$SEARCH" "$CURRENT_WRAPPER" "$FORMAL_RUNNER" \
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
R12_REPORT=pathlib.Path(sys.argv[4]).resolve()
EXECUTOR=pathlib.Path(sys.argv[5]).resolve()
SEARCH=pathlib.Path(sys.argv[6]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[7]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[8]).resolve()
EVIDENCE_ROOT=pathlib.Path(sys.argv[9]).resolve()
DECISION_ROOT=pathlib.Path(sys.argv[10]).resolve()

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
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

def flatten(value:Any,prefix="",depth=0,max_depth=10):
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

def root_node(document:dict):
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

def source_method(path:pathlib.Path, method_name:str):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    hits=[]
    for node in ast.walk(tree):
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)) and node.name==method_name:
            hits.append(node)
    return source,tree,seg,hits

def analyze_expand(path:pathlib.Path):
    source,tree,seg,hits=source_method(path,"expand")
    # Prefer an expand method mentioning inference_sample or packing provider.
    candidates=[
        node for node in hits
        if "inference_sample" in seg(node)
        or "packing" in seg(node).lower()
        or "children" in seg(node)
    ]
    if len(candidates)!=1:
        raise RuntimeError(
            f"packing PUCT expand candidate count={len(candidates)}"
        )
    fn=candidates[0]
    rows=[]
    child_writes=[]
    continue_rows=[]
    return_rows=[]
    provider_calls=[]
    mask_rows=[]
    rejection_rows=[]
    expanded_writes=[]

    for node in ast.walk(fn):
        text=""
        kind=None
        if isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
            text=seg(node); kind=type(node).__name__
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        elif isinstance(node,ast.Continue):
            text="continue"; kind="CONTINUE"
        elif isinstance(node,ast.Return):
            text=seg(node); kind="RETURN"

        if not text:
            continue
        low=text.lower()

        if isinstance(node,ast.Continue):
            continue_rows.append({"line":node.lineno,"text":text})
        if isinstance(node,ast.Return):
            return_rows.append({"line":node.lineno,"text":text})
        if "children" in low and isinstance(node,(ast.Assign,ast.AnnAssign,ast.Call)):
            child_writes.append({
                "line":node.lineno,"kind":kind,"text":text[:16000]
            })
        if "expanded" in low and isinstance(node,(ast.Assign,ast.AnnAssign)):
            expanded_writes.append({
                "line":node.lineno,"text":text[:10000]
            })
        if any(tok in low for tok in (
            "packing_provider","request","on_demand","packing_decision",
            "resolve_action","evaluate_action",
        )) and isinstance(node,ast.Call):
            provider_calls.append({
                "line":node.lineno,"text":text[:16000]
            })
        if any(tok in low for tok in (
            "mask","effective","legal","proposal","policy",
        )):
            mask_rows.append({
                "line":node.lineno,"kind":kind,"text":text[:16000]
            })
        if any(tok in low for tok in (
            "reject","feasible","accepted","continue","not ",
            "empty","zero","<= 0","== 0",
        )):
            rejection_rows.append({
                "line":node.lineno,"kind":kind,"text":text[:16000]
            })

        if any(tok in low for tok in (
            "packing","children","child","effective","legal","proposal",
            "policy","action","reject","feasible","accepted","expanded",
        )):
            rows.append({
                "line":node.lineno,
                "end_line":getattr(node,"end_lineno",node.lineno),
                "kind":kind,
                "text":text[:18000],
            })

    rows.sort(key=lambda x:(x["line"],x["kind"] or "",x["text"]))
    child_writes.sort(key=lambda x:x["line"])
    provider_calls.sort(key=lambda x:x["line"])
    mask_rows.sort(key=lambda x:(x["line"],x["kind"] or ""))
    rejection_rows.sort(key=lambda x:(x["line"],x["kind"] or ""))
    expanded_writes.sort(key=lambda x:x["line"])

    return {
        "path":str(path),
        "sha256":sha(path),
        "function":{
            "line":fn.lineno,
            "end_line":fn.end_lineno,
            "signature":seg(fn).splitlines()[0],
        },
        "rows":rows,
        "child_writes":child_writes,
        "provider_calls":provider_calls,
        "mask_rows":mask_rows,
        "rejection_rows":rejection_rows,
        "expanded_writes":expanded_writes,
        "continue_count":len(continue_rows),
        "return_count":len(return_rows),
    }

def analyze_search_sample_contract(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    functions=[
        fn for fn in ast.walk(tree)
        if isinstance(fn,(ast.FunctionDef,ast.AsyncFunctionDef))
        and "encode_leaf(" in seg(fn)
        and "infer_batch(" in seg(fn)
    ]
    if len(functions)!=1:
        raise RuntimeError(f"search function count={len(functions)}")
    fn=functions[0]

    pending_append=[]
    infer_calls=[]
    sample_none=[]
    expand_calls=[]
    loops=[]
    for node in ast.walk(fn):
        text=seg(node)
        if isinstance(node,ast.If) and "sample is None" in seg(node.test):
            sample_none.append({
                "line":node.lineno,
                "body":text[:12000],
            })
        if isinstance(node,ast.Call):
            try:
                tail=ast.unparse(node.func).split(".")[-1]
            except Exception:
                tail=""
            if tail=="append" and "pending.append" in text:
                pending_append.append({
                    "line":node.lineno,"call":text[:12000]
                })
            if tail=="infer_batch":
                infer_calls.append({
                    "line":node.lineno,"call":text[:12000]
                })
            if tail=="expand":
                expand_calls.append({
                    "line":node.lineno,"call":text[:12000]
                })
        if isinstance(node,(ast.For,ast.While)):
            tx=text
            if "simulations_per_root" in tx or "range(" in tx and "simulations" in tx:
                loops.append({
                    "line":node.lineno,
                    "kind":type(node).__name__,
                    "text":tx[:12000],
                })

    return {
        "path":str(path),
        "sha256":sha(path),
        "function":{
            "name":fn.name,"line":fn.lineno,"end_line":fn.end_lineno
        },
        "pending_append":pending_append,
        "sample_none":sample_none,
        "infer_calls":infer_calls,
        "expand_calls":expand_calls,
        "simulation_loops":loops,
    }

def runner_flags(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    return {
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
            "input_root_visit_counts" in source
            and "for row in wave_start_snapshots" in source,
    }

pre=load(PRESTATE)
post=load(POSTAUDIT)
r12=load(R12_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if int(
    ((post.get("continuation") or {}).get("document") or {}).get(
        "wave_inference_sample_count",-1
    )
)!=10:
    raise RuntimeError("R10 inference sample count differs")
if int(
    ((post.get("continuation") or {}).get("document") or {}).get(
        "wave_inference_batch_count",-1
    )
)!=1:
    raise RuntimeError("R10 inference batch count differs")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("R10 root count differs")
if int(pre.get("simulations_per_root",-1))!=1:
    raise RuntimeError("R10 simulations/root differs")

for key in (
    "all_dead_roots_have_matching_packing_evidence",
    "dead_neural_forward_backup_plus_one_all_4",
    "dead_total_leaf_backup_plus_one_all_4",
    "dynamic_packing_sample_encoder_class_found",
    "sample_none_repoison_source_path_present",
    "terminal_and_exactly_once_invariants_preserved",
    "canary_authority_contract_complete",
):
    if (r12.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R12 prerequisite false: {key}")

for path,expected,label in (
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

search_contract=analyze_search_sample_contract(SEARCH)
expand_contract=analyze_expand(EXECUTOR)

# In this wave there is one selected leaf per root and one simulation/root.
# `pending` receives only the non-None sample branch, and infer_batch receives
# exactly pending samples. The runtime count is exactly 10 for 10 roots.
pending_branch_proven=(
    len(search_contract["pending_append"])>=1
    and len(search_contract["sample_none"])>=1
    and len(search_contract["infer_calls"])==1
)
expand_called_for_pending=(
    len(search_contract["expand_calls"])>=1
)
all_10_samples_non_none_proven=(
    pending_branch_proven
    and expand_called_for_pending
    and int(pre["root_count"])==10
    and int(pre["simulations_per_root"])==1
    and int(
        ((post["continuation"]["document"]).get(
            "wave_inference_sample_count"
        ))
    )==10
)

# Exact dead-root identity / context / current sequence.
dead_identity={}
for root in sorted(DEAD_ROOTS):
    before_path=pathlib.Path(pre["roots"][root]["path"]).resolve()
    before_doc=load(before_path)
    node=root_node(before_doc)
    flat=flatten(before_doc)
    contexts=sorted(set(
        str(v) for k,v in flat.items()
        if k.lower().endswith("context_id") and isinstance(v,str)
    ))
    if len(contexts)!=1:
        raise RuntimeError(
            f"dead root context count differs for {root}: {contexts}"
        )
    dead_identity[root]={
        "context_id":contexts[0],
        "sequence":str(node["sequence"]),
        "remaining_budget":int(node["remaining_budget"]),
        "scaffold_ids":sorted(set(
            str(v) for k,v in flat.items()
            if k.lower().endswith("scaffold_id") and isinstance(v,str)
        )),
        "pose_ids":sorted(set(
            str(v) for k,v in flat.items()
            if k.lower().endswith("pose_id") and isinstance(v,str)
        )),
    }

# Collect exact evidence records for each dead root by context + current seq.
evidence_by_root=defaultdict(list)
evidence_request_fingerprints=defaultdict(set)
evidence_total=0
if EVIDENCE_ROOT.is_dir():
    for path in EVIDENCE_ROOT.rglob("*.json"):
        evidence_total+=1
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        context=next(
            (
                str(v) for k,v in flat.items()
                if k.lower().endswith("context_id") and isinstance(v,str)
            ),
            None,
        )
        sequence=next(
            (
                str(v) for k,v in flat.items()
                if k.lower().endswith("current_sequence") and isinstance(v,str)
            ),
            None,
        )
        root=None
        for rid,identity in dead_identity.items():
            if (
                context==identity["context_id"]
                and sequence==identity["sequence"]
            ):
                root=rid
                break
        if root is None:
            continue
        request_fps=sorted(set(
            str(v) for k,v in flat.items()
            if "request_fingerprint" in k.lower() and isinstance(v,str)
        ))
        for fp in request_fps:
            evidence_request_fingerprints[root].add(fp)

        evidence_by_root[root].append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "request_fingerprints":request_fps,
            "all_scalars":flat,
        })

# Index decision records by request fingerprint and by context+sequence.
decision_records=[]
decision_by_request=defaultdict(list)
decision_total=0
if DECISION_ROOT.is_dir():
    for path in DECISION_ROOT.rglob("*.json"):
        decision_total+=1
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        request_fps=sorted(set(
            str(v) for k,v in flat.items()
            if "request_fingerprint" in k.lower() and isinstance(v,str)
        ))
        record={
            "path":str(path.resolve()),
            "sha256":sha(path),
            "all_scalars":flat,
            "request_fingerprints":request_fps,
        }
        decision_records.append(record)
        for fp in request_fps:
            decision_by_request[fp].append(record)

# Join exact evidence->decision by request fingerprint.
joined_by_root=defaultdict(list)
for root,records in evidence_by_root.items():
    seen=set()
    for evidence in records:
        fps=evidence["request_fingerprints"]
        linked=[]
        for fp in fps:
            for decision in decision_by_request.get(fp,[]):
                marker=decision["sha256"]
                if marker in seen:
                    continue
                seen.add(marker)
                linked.append(decision)
        joined_by_root[root].append({
            "evidence":evidence,
            "decisions":linked,
        })

def decision_semantics(flat:dict):
    bools={}
    statuses={}
    reasons={}
    counts={}
    for key,value in flat.items():
        low=key.lower()
        if isinstance(value,bool) and any(tok in low for tok in (
            "feasible","accepted","allowed","pass","valid",
            "compatible","reject","success",
        )):
            bools[key]=value
        if isinstance(value,str) and any(tok in low for tok in (
            "status","reason","decision","outcome","result",
            "rejection","failure",
        )):
            statuses[key]=value
        if isinstance(value,str) and "reason" in low:
            reasons[key]=value
        if isinstance(value,(int,float)) and any(tok in low for tok in (
            "candidate","feasible","accepted","rejected",
            "compatible","rotamer","clash","count",
        )):
            counts[key]=value
    return {
        "booleans":bools,
        "statuses":statuses,
        "reasons":reasons,
        "counts":counts,
    }

root_decision_summary={}
for root,joins in joined_by_root.items():
    semantics=[]
    unique_decisions={}
    for join in joins:
        for decision in join["decisions"]:
            unique_decisions[decision["sha256"]]=decision
    for decision in unique_decisions.values():
        semantics.append({
            "path":decision["path"],
            "sha256":decision["sha256"],
            "semantics":decision_semantics(decision["all_scalars"]),
            "all_scalars":decision["all_scalars"],
        })

    explicit_feasible_true=0
    explicit_feasible_false=0
    explicit_accept_true=0
    explicit_accept_false=0
    rejection_status_count=0

    for row in semantics:
        sem=row["semantics"]
        for key,value in sem["booleans"].items():
            low=key.lower()
            if "feasible" in low or "compatible" in low or "valid" in low:
                if value:
                    explicit_feasible_true+=1
                else:
                    explicit_feasible_false+=1
            if "accepted" in low or "allowed" in low or "success" in low:
                if value:
                    explicit_accept_true+=1
                else:
                    explicit_accept_false+=1
            if "reject" in low:
                if value:
                    rejection_status_count+=1
        for value in sem["statuses"].values():
            lowv=str(value).lower()
            if any(tok in lowv for tok in (
                "reject","fail","infeasible","blocked","invalid"
            )):
                rejection_status_count+=1

    root_decision_summary[root]={
        "evidence_count":len(evidence_by_root.get(root,[])),
        "request_fingerprint_count":
            len(evidence_request_fingerprints.get(root,set())),
        "linked_decision_count":len(semantics),
        "explicit_feasible_true_count":explicit_feasible_true,
        "explicit_feasible_false_count":explicit_feasible_false,
        "explicit_accept_true_count":explicit_accept_true,
        "explicit_accept_false_count":explicit_accept_false,
        "rejection_status_count":rejection_status_count,
        "decision_records":semantics,
    }

all_dead_have_8_evidence=all(
    len(evidence_by_root.get(root,[]))==8
    for root in DEAD_ROOTS
)
all_dead_have_decision_links=all(
    root_decision_summary.get(root,{}).get(
        "linked_decision_count",0
    )>0
    for root in DEAD_ROOTS
)

# Determine source semantics for why expand can leave children empty.
expand_has_provider_calls=bool(expand_contract["provider_calls"])
expand_has_child_writes=bool(expand_contract["child_writes"])
expand_has_rejection_paths=bool(expand_contract["rejection_rows"])

# Packing decision classification only when explicit contract fields support it.
all_dead_all_explicit_rejected=True
any_dead_feasible_or_accepted=False
decision_contract_insufficient=False

for root in DEAD_ROOTS:
    summary=root_decision_summary.get(root)
    if summary is None or summary["linked_decision_count"]==0:
        decision_contract_insufficient=True
        all_dead_all_explicit_rejected=False
        continue
    if (
        summary["explicit_feasible_true_count"]>0
        or summary["explicit_accept_true_count"]>0
    ):
        any_dead_feasible_or_accepted=True
        all_dead_all_explicit_rejected=False
    # To assert "all rejected", require at least one explicit negative/reject
    # signal for every linked decision.
    explicit_negative=(
        summary["explicit_feasible_false_count"]
        + summary["explicit_accept_false_count"]
        + summary["rejection_status_count"]
    )
    if explicit_negative < summary["linked_decision_count"]:
        all_dead_all_explicit_rejected=False
        decision_contract_insufficient=True

# R10 had exactly 10 inference samples for 10 roots and one simulation/root.
# Therefore all four dead roots reached infer_batch and tree.expand.
dead_samples_non_none=all_10_samples_non_none_proven

if dead_samples_non_none and all_dead_all_explicit_rejected:
    dead_classification=(
        "DEAD_ROOTS_SAMPLE_NON_NONE_ALL_EXPANSION_CANDIDATES_EXPLICITLY_REJECTED_BY_PACKING"
    )
    next_dead_action=(
        "AUDIT_WHETHER_ALL_PACKING_REJECTIONS_ARE_PHYSICALLY_EXPECTED_OR_OVERSTRICT"
    )
elif dead_samples_non_none and any_dead_feasible_or_accepted:
    dead_classification=(
        "DEAD_ROOTS_SAMPLE_NON_NONE_FEASIBLE_PACKING_EXISTS_BUT_EXPAND_CREATED_NO_CHILD"
    )
    next_dead_action=(
        "TRACE_PACKING_PUCT_TREE_EXPAND_CHILD_CONSTRUCTION_BUG"
    )
elif dead_samples_non_none and all_dead_have_8_evidence:
    dead_classification=(
        "DEAD_ROOTS_SAMPLE_NON_NONE_EXPAND_REACHED_PACKING_DECISIONS_BUT_DECISION_SCHEMA_NEEDS_EXACT_REJECTION_INTERPRETATION"
    )
    next_dead_action=(
        "AUDIT_PACKING_DECISION_CONTRACT_FIELDS_AND_EXPAND_REJECTION_BRANCH"
    )
else:
    dead_classification=(
        "DEAD_ROOT_EXPANSION_OUTCOME_REQUIRES_FURTHER_EVIDENCE"
    )
    next_dead_action="TRACE_DEAD_ROOT_EXPAND_RUNTIME"

canary_flags=runner_flags(CURRENT_WRAPPER)
formal_flags=runner_flags(FORMAL_RUNNER)
formal_missing=[
    key for key,value in canary_flags.items()
    if value is True and formal_flags.get(key) is not True
]

terminal_safe=(
    (r12.get("checks") or {}).get(
        "terminal_and_exactly_once_invariants_preserved"
    ) is True
)

if not terminal_safe:
    classification="TERMINAL_EXACTLY_ONCE_SAFETY_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R14_AUDIT_TERMINAL_SAFETY"
elif formal_missing:
    classification=(
        "DEAD_ROOT_EXPAND_PACKING_DECISION_PATH_LOCALIZED_"
        "FORMAL_AUTHORITY_MIGRATION_SCOPE_FROZEN"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R14_RESOLVE_PACKING_DECISION_SEMANTICS_"
        "THEN_PATCH_FORMAL_RUNNER_AUTHORITY"
    )
else:
    classification=(
        "DEAD_ROOT_EXPAND_PACKING_DECISION_PATH_LOCALIZED_"
        "FORMAL_RUNNER_PARITY_READY"
    )
    next_action="R46_R14_R4_R3_R3_R6_R14_RESOLVE_PACKING_DECISION_SEMANTICS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r13-expand-packing-decision-audit-v1",
    "audit_mode":"READ_ONLY_SAMPLE_PROOF_EXPAND_SOURCE_PACKING_DECISION_AND_FORMAL_SCOPE_AUDIT",
    "classification":classification,
    "dead_root_classification":dead_classification,
    "next_dead_action":next_dead_action,
    "next_action":next_action,
    "checks":{
        "r10_root_count_10":int(pre["root_count"])==10,
        "r10_simulations_per_root_1":
            int(pre["simulations_per_root"])==1,
        "r10_inference_sample_count_10":
            int(post["continuation"]["document"][
                "wave_inference_sample_count"
            ])==10,
        "r10_inference_batch_count_1":
            int(post["continuation"]["document"][
                "wave_inference_batch_count"
            ])==1,
        "pending_only_receives_non_none_sample":
            pending_branch_proven,
        "tree_expand_called_for_pending_sample":
            expand_called_for_pending,
        "all_10_root_samples_non_none_proven":
            all_10_samples_non_none_proven,
        "all_4_dead_root_samples_non_none_proven":
            dead_samples_non_none,
        "expand_method_found":True,
        "expand_provider_calls_present":expand_has_provider_calls,
        "expand_child_write_present":expand_has_child_writes,
        "expand_rejection_paths_present":expand_has_rejection_paths,
        "all_dead_roots_have_exact_8_evidence_records":
            all_dead_have_8_evidence,
        "all_dead_roots_have_linked_decision_records":
            all_dead_have_decision_links,
        "all_dead_explicitly_rejected_by_packing":
            all_dead_all_explicit_rejected,
        "any_dead_feasible_or_accepted_decision":
            any_dead_feasible_or_accepted,
        "packing_decision_contract_interpretation_incomplete":
            decision_contract_insufficient,
        "terminal_and_exactly_once_invariants_preserved":
            terminal_safe,
        "formal_runner_missing_canary_authority_features":
            bool(formal_missing),
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "dead_identity":dead_identity,
    "search_sample_contract":search_contract,
    "expand_contract":expand_contract,
    "packing_evidence":{
        "root":str(EVIDENCE_ROOT),
        "total_json_count":evidence_total,
        "evidence_count_by_root":{
            root:len(evidence_by_root.get(root,[]))
            for root in sorted(DEAD_ROOTS)
        },
        "request_fingerprint_count_by_root":{
            root:len(evidence_request_fingerprints.get(root,set()))
            for root in sorted(DEAD_ROOTS)
        },
        "records_by_root":dict(evidence_by_root),
    },
    "packing_decisions":{
        "root":str(DECISION_ROOT),
        "total_json_count":decision_total,
        "summary_by_root":root_decision_summary,
    },
    "canary_authority_flags":canary_flags,
    "formal_authority_flags":formal_flags,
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
print("NEXT_DEAD_ACTION="+d["next_dead_action"])
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))
print("EVIDENCE_TOTAL_JSON_COUNT="+str(d["packing_evidence"]["total_json_count"]))
print("DECISION_TOTAL_JSON_COUNT="+str(d["packing_decisions"]["total_json_count"]))
print("EVIDENCE_COUNT_BY_ROOT="+json.dumps(d["packing_evidence"]["evidence_count_by_root"],sort_keys=True))
print("REQUEST_FINGERPRINT_COUNT_BY_ROOT="+json.dumps(d["packing_evidence"]["request_fingerprint_count_by_root"],sort_keys=True))

sc=d["search_sample_contract"]
print("SEARCH_FUNCTION="+sc["function"]["name"])
for row in sc["sample_none"]:
    print(
        "SAMPLE_NONE_BRANCH "
        f"line={row['line']} body={row['body'].replace(chr(10),' ')[:8000]}"
    )
for row in sc["pending_append"]:
    print(
        "PENDING_APPEND "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:8000]}"
    )
for row in sc["infer_calls"]:
    print(
        "INFER_BATCH_CALL "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:8000]}"
    )
for row in sc["expand_calls"]:
    print(
        "TREE_EXPAND_CALL "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:8000]}"
    )

ec=d["expand_contract"]
print(
    "EXPAND_FUNCTION "
    f"line={ec['function']['line']} end_line={ec['function']['end_line']} "
    f"signature={ec['function']['signature']}"
)
for row in ec["provider_calls"][:80]:
    print(
        "EXPAND_PROVIDER_CALL "
        f"line={row['line']} text={row['text'].replace(chr(10),' ')[:9000]}"
    )
for row in ec["mask_rows"][:100]:
    print(
        "EXPAND_MASK "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )
for row in ec["rejection_rows"][:120]:
    print(
        "EXPAND_REJECTION "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )
for row in ec["child_writes"][:80]:
    print(
        "EXPAND_CHILD_WRITE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )
for row in ec["expanded_writes"][:40]:
    print(
        "EXPAND_EXPANDED_WRITE "
        f"line={row['line']} text={row['text'].replace(chr(10),' ')[:9000]}"
    )

for root,identity in sorted(d["dead_identity"].items()):
    print(
        "DEAD_IDENTITY "
        f"root_id={root} context_id={identity['context_id']} "
        f"remaining_budget={identity['remaining_budget']} "
        f"sequence={identity['sequence']}"
    )

for root,summary in sorted(d["packing_decisions"]["summary_by_root"].items()):
    print(
        "DECISION_SUMMARY "
        f"root_id={root} evidence={summary['evidence_count']} "
        f"request_fps={summary['request_fingerprint_count']} "
        f"linked_decisions={summary['linked_decision_count']} "
        f"feasible_true={summary['explicit_feasible_true_count']} "
        f"feasible_false={summary['explicit_feasible_false_count']} "
        f"accept_true={summary['explicit_accept_true_count']} "
        f"accept_false={summary['explicit_accept_false_count']} "
        f"reject_status={summary['rejection_status_count']}"
    )
    for record in summary["decision_records"][:16]:
        sem=record["semantics"]
        print(
            "PACKING_DECISION "
            f"root_id={root} path={record['path']} sha={record['sha256']} "
            f"booleans={json.dumps(sem['booleans'],sort_keys=True)} "
            f"statuses={json.dumps(sem['statuses'],sort_keys=True)} "
            f"reasons={json.dumps(sem['reasons'],sort_keys=True)} "
            f"counts={json.dumps(sem['counts'],sort_keys=True)}"
        )
        # Full scalar schema for exact contract discovery, bounded per record.
        for key,value in list(record["all_scalars"].items())[:120]:
            print(
                "PACKING_DECISION_FIELD "
                f"root_id={root} field={key} value={value}"
            )

for label,flags in (
    ("CANARY",d["canary_authority_flags"]),
    ("FORMAL",d["formal_authority_flags"]),
):
    for key,value in sorted(flags.items()):
        print(f"{label}_AUTHORITY {key}={str(bool(value)).lower()}")
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R13_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_SAMPLE_PROOF_EXPAND_SOURCE_PACKING_DECISION_AND_FORMAL_SCOPE_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(DEAD_ROOT_CLASSIFICATION|NEXT_DEAD_ACTION|NEXT_ACTION|CHECK |FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|EVIDENCE_TOTAL_JSON_COUNT|DECISION_TOTAL_JSON_COUNT|EVIDENCE_COUNT_BY_ROOT|REQUEST_FINGERPRINT_COUNT_BY_ROOT|SEARCH_FUNCTION|SAMPLE_NONE_BRANCH |PENDING_APPEND |INFER_BATCH_CALL |TREE_EXPAND_CALL |EXPAND_FUNCTION |EXPAND_PROVIDER_CALL |EXPAND_MASK |EXPAND_REJECTION |EXPAND_CHILD_WRITE |EXPAND_EXPANDED_WRITE |DEAD_IDENTITY |DECISION_SUMMARY |PACKING_DECISION |PACKING_DECISION_FIELD |CANARY_AUTHORITY |FORMAL_AUTHORITY )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
