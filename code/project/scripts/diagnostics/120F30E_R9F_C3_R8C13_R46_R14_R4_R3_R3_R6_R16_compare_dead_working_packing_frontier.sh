#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R16"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_compare_dead_working_packing_frontier_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r16_dead_working_frontier.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r16_details.txt"

SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
PERSISTENT_CACHE_SOURCE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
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
R15_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R15_discover_inference_evidence_and_decision_schema_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R15_DIR" ] && [ -d "$R15_DIR" ] || fail 2 "R15_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R15_REPORT="$R15_DIR/r46_r14_r4_r3_r3_r6_r15_schema_discovery.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R15_REPORT" \
         "$SEARCH" "$EXECUTOR" "$PERSISTENT_CACHE_SOURCE" \
         "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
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
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R15_REPORT" \
  "$SEARCH" "$EXECUTOR" "$PERSISTENT_CACHE_SOURCE" \
  "$CURRENT_WRAPPER" "$FORMAL_RUNNER" "$EVIDENCE_ROOT" "$DECISION_ROOT" \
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
R15_REPORT=pathlib.Path(sys.argv[4]).resolve()
SEARCH=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()
PERSISTENT_CACHE_SOURCE=pathlib.Path(sys.argv[7]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[8]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[9]).resolve()
EVIDENCE_ROOT=pathlib.Path(sys.argv[10]).resolve()
DECISION_ROOT=pathlib.Path(sys.argv[11]).resolve()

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

REASONS=(
    "REJECT_PROPOSED_ROTAMER_GEOMETRY",
    "REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS",
    "PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
)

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

def nodes_by_id(document:dict)->dict[str,dict]:
    nodes=document.get("nodes")
    if isinstance(nodes,dict):
        rows=[v for v in nodes.values() if isinstance(v,dict)]
    elif isinstance(nodes,list):
        rows=[v for v in nodes if isinstance(v,dict)]
    else:
        rows=[]
    out={}
    for row in rows:
        node_id=row.get("node_id")
        if node_id is not None:
            out[str(node_id)]=row
    return out

def proposal_blocks(value:Any,loc=""):
    rows=[]
    if isinstance(value,dict):
        props=value.get("proposals")
        if isinstance(props,list):
            rows.append({
                "location":loc,
                "root_id":None if value.get("root_id") is None else str(value.get("root_id")),
                "node_id":None if value.get("node_id") is None else str(value.get("node_id")),
                "packing_runtime_mode":value.get("packing_runtime_mode"),
                "maximum_proposals":value.get("maximum_proposals"),
                "maximum_branching":value.get("maximum_branching"),
                "proposal_count":value.get("proposal_count",len(props)),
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

def first_suffix(flat:dict,suffix:str):
    hits=[]
    for key,value in flat.items():
        tail=re.sub(r"\[\d+\]$","",key.lower().split(".")[-1])
        if tail==suffix.lower():
            hits.append((key,value))
    hits.sort(key=lambda x:(len(x[0]),x[0]))
    return hits[0][1] if hits else None

def source_reason_sites(reason:str):
    rows=[]
    for path in (P/"src"/"foldbindrl").rglob("*.py"):
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        if reason not in source:
            continue
        parent={}
        for p in ast.walk(tree):
            for child in ast.iter_child_nodes(p):
                parent[child]=p

        def seg(node):
            try:
                return ast.get_source_segment(source,node) or ast.unparse(node)
            except Exception:
                return ""

        for node in ast.walk(tree):
            if not (
                isinstance(node,ast.Constant)
                and isinstance(node.value,str)
                and node.value==reason
            ):
                continue
            fn=None
            cur=node
            conditions=[]
            while cur in parent:
                cur=parent[cur]
                if isinstance(cur,ast.If):
                    conditions.append({
                        "line":cur.lineno,
                        "test":seg(cur.test),
                    })
                if fn is None and isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    fn=cur
                if fn is not None and cur is fn:
                    break

            stmt=node
            while stmt in parent and not isinstance(
                parent[stmt],
                (ast.Return,ast.Raise,ast.Assign,ast.AnnAssign,ast.Call,ast.Expr),
            ):
                stmt=parent[stmt]
            if stmt in parent:
                stmt=parent[stmt]

            rows.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "line":getattr(stmt,"lineno",node.lineno),
                "function":None if fn is None else fn.name,
                "statement":seg(stmt)[:16000],
                "conditions":conditions,
                "function_text":None if fn is None else seg(fn)[:30000],
            })
    return rows

def executor_frontier_semantics():
    source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(EXECUTOR),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    funcs=[
        n for n in ast.walk(tree)
        if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
        and n.name=="expand"
        and "maximum_on_demand_proposals" in seg(n)
    ]
    if len(funcs)!=1:
        raise RuntimeError(f"expand frontier function count={len(funcs)}")
    fn=funcs[0]
    rows=[]
    for node in ast.walk(fn):
        text=""
        kind=None
        if isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
            text=seg(node); kind=type(node).__name__
        elif isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        if not text:
            continue
        if any(token in text for token in (
            "candidates.sort",
            "proposal_limit",
            "candidates = candidates[:proposal_limit]",
            "accepted = []",
            "if not decision.feasible",
            "accepted.append",
            "maximum_branching",
            "node.expanded = True",
        )):
            rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:16000],
            })
    rows.sort(key=lambda r:(r["line"],r["kind"] or "",r["text"]))
    return {
        "path":str(EXECUTOR),
        "sha256":sha(EXECUTOR),
        "line":fn.lineno,
        "end_line":fn.end_lineno,
        "rows":rows,
    }

def retry_semantics():
    source=SEARCH.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(SEARCH),"exec")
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
            text=seg(node); kind=type(node).__name__
        elif isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        if text and any(token in text for token in (
            "_prepare_childless_expanded_retry",
            "childless_retry_attempted",
            "leaf.expanded and not leaf.children",
            "encode_leaf(tree, leaf)",
        )):
            rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:16000],
            })
    rows.sort(key=lambda r:(r["line"],r["kind"] or "",r["text"]))
    return {
        "path":str(SEARCH),
        "sha256":sha(SEARCH),
        "rows":rows,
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
r15=load(R15_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if r15.get("classification") != \
   "DEAD_ROOT_PROVIDER_REJECTION_PROVEN_DIRECTLY_FROM_PACKING_EVIDENCE_FORMAL_MIGRATION_FROZEN":
    raise RuntimeError("R15 classification differs")
if r15.get("dead_root_classification") != \
   "ALL_FOUR_DEAD_ROOTS_HAVE_EIGHT_EXPLICIT_INFEASIBLE_PACKING_EVIDENCE_RECORDS":
    raise RuntimeError("R15 dead-root classification differs")

for key in (
    "all_dead_roots_have_eight_evidence_records",
    "evidence_contains_explicit_rejection_for_all_dead_roots",
    "followed_json_refs_present",
    "proposal_blocks_found_in_followed_refs",
    "terminal_and_exactly_once_invariants_preserved",
    "formal_runner_migration_still_required",
):
    if (r15.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R15 prerequisite false: {key}")

for path,expected,label in (
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

all_roots=set(pre["roots"])
if len(all_roots)!=10:
    raise RuntimeError("R10 root inventory differs")
WORKING_ROOTS=all_roots-DEAD_ROOTS
if len(WORKING_ROOTS)!=6:
    raise RuntimeError("working root count differs")

# Resolve the exact R10 internal-node evidence collection.
wave_path=pathlib.Path(
    (post["continuation"]["document"]["wave_artifact"])["cache_path"]
).resolve()
wave_doc=load(wave_path)
internal_path_raw=wave_doc.get("internal_node_evidence_cache_path")
if not isinstance(internal_path_raw,str):
    raise RuntimeError("internal_node_evidence_cache_path absent")
internal_path=pathlib.Path(internal_path_raw).resolve()
if not internal_path.is_file():
    raise RuntimeError("internal node evidence artifact missing")
internal_doc=load(internal_path)
blocks=proposal_blocks(internal_doc)
if len(blocks)!=10:
    raise RuntimeError(f"internal proposal block count={len(blocks)}")

# Root task inventory. The actual expanded node may be a pre-existing child,
# so its sequence must be resolved from the block node_id after block matching.
root_node_id={}
root_snapshot_doc={}
for root in sorted(all_roots):
    snap=pathlib.Path(pre["roots"][root]["path"]).resolve()
    doc=load(snap)
    node=root_node(doc)
    root_snapshot_doc[root]=doc
    root_node_id[root]=str(node.get("node_id"))

blocks_by_root={}
for block in blocks:
    matched=None
    if block.get("root_id") in all_roots:
        matched=block["root_id"]
    else:
        for root,node_id in root_node_id.items():
            if block.get("node_id")==node_id:
                matched=root
                break
    if matched is None:
        raise RuntimeError(
            f"unmatched internal evidence block root={block.get('root_id')} "
            f"node={block.get('node_id')}"
        )
    if matched in blocks_by_root:
        raise RuntimeError(f"duplicate internal evidence block: {matched}")
    blocks_by_root[matched]=block

if set(blocks_by_root)!=all_roots:
    raise RuntimeError("internal evidence block root inventory differs")

# Resolve the exact node expanded in this wave for every task root.
selected_node_id={}
selected_context={}
selected_sequence={}
selected_remaining_budget={}
for root,block in sorted(blocks_by_root.items()):
    node_id=str(block.get("node_id"))
    nodes=nodes_by_id(root_snapshot_doc[root])
    node=nodes.get(node_id)
    if node is None:
        raise RuntimeError(
            f"selected expansion node missing from wave-2 snapshot: "
            f"root={root} node_id={node_id}"
        )
    selected_node_id[root]=node_id
    selected_context[root]=str(node.get("context_id"))
    selected_sequence[root]=str(node.get("sequence"))
    selected_remaining_budget[root]=int(node.get("remaining_budget"))

# Index exact provider evidence by evidence fingerprint.
evidence_index={}
if EVIDENCE_ROOT.is_dir():
    for path in EVIDENCE_ROOT.rglob("*.json"):
        try:
            doc=load(path)
        except Exception:
            continue
        fp=doc.get("evidence_fingerprint")
        if isinstance(fp,str):
            evidence_index[fp]={
                "path":str(path.resolve()),
                "sha256":sha(path),
                "document":doc,
            }

# Parse each root's exact R10 proposal outcomes and validate provider evidence.
root_summary={}
for root,block in sorted(blocks_by_root.items()):
    proposals=[]
    evidence_validation=[]
    for row in block["proposals"]:
        rec={
            "rank":int(row["rank"]),
            "position":int(row["position"]),
            "amino_acid":str(row["amino_acid"]),
            "policy_probability":float(row["policy_probability"]),
            "provider_evaluated":bool(row.get("provider_evaluated",False)),
            "provider_evidence_fingerprint":row.get("provider_evidence_fingerprint"),
            "feasible":row.get("feasible"),
            "decision_reason":row.get("decision_reason"),
            "evaluated_candidate_count":row.get("evaluated_candidate_count"),
            "packing_fingerprints":list(row.get("packing_fingerprints") or []),
            "accepted_into_tree":bool(row.get("accepted_into_tree",False)),
            "child_node_id":row.get("child_node_id"),
            "tree_outcome":str(row.get("tree_outcome")),
        }
        proposals.append(rec)

        fp=rec["provider_evidence_fingerprint"]
        if fp is None:
            continue
        ev=evidence_index.get(str(fp))
        if ev is None:
            evidence_validation.append({
                "rank":rec["rank"],
                "found":False,
                "fingerprint":fp,
            })
            continue
        doc=ev["document"]
        req=doc.get("request_action_identity") or {}
        dec=doc.get("decision_evidence") or {}
        exact=(
            str(req.get("context_id"))==selected_context[root]
            and str(req.get("current_sequence"))==selected_sequence[root]
            and int(req.get("position"))==rec["position"]
            and str(req.get("target_amino_acid"))==rec["amino_acid"]
            and bool(dec.get("feasible"))==bool(rec["feasible"])
            and str(dec.get("reason"))==str(rec["decision_reason"])
            and int(dec.get("evaluated_candidate_count"))==
                int(rec["evaluated_candidate_count"])
        )
        evidence_validation.append({
            "rank":rec["rank"],
            "found":True,
            "fingerprint":fp,
            "path":ev["path"],
            "exact_match":exact,
            "evidence_feasible":dec.get("feasible"),
            "evidence_reason":dec.get("reason"),
            "evidence_evaluated_candidate_count":
                dec.get("evaluated_candidate_count"),
        })

    outcome_counts=Counter(row["tree_outcome"] for row in proposals)
    reason_counts=Counter(
        str(row["decision_reason"])
        for row in proposals
        if row["provider_evaluated"]
    )
    feasible=[row for row in proposals if row["feasible"] is True]
    rejected=[
        row for row in proposals
        if row["tree_outcome"]=="PROVIDER_REJECTED"
    ]
    created=[
        row for row in proposals
        if row["tree_outcome"]=="CHILD_CREATED"
    ]
    duplicate=[
        row for row in proposals
        if row["tree_outcome"]=="DUPLICATE_NODE"
    ]

    root_summary[root]={
        "group":"DEAD" if root in DEAD_ROOTS else "WORKING",
        "context_id":selected_context[root],
        "sequence":selected_sequence[root],
        "node_id":selected_node_id[root],
        "selected_remaining_budget":selected_remaining_budget[root],
        "task_root_node_id":root_node_id[root],
        "packing_runtime_mode":block.get("packing_runtime_mode"),
        "maximum_proposals":block.get("maximum_proposals"),
        "maximum_branching":block.get("maximum_branching"),
        "proposal_count":len(proposals),
        "provider_evaluated_count":
            sum(row["provider_evaluated"] for row in proposals),
        "feasible_count":len(feasible),
        "provider_rejected_count":len(rejected),
        "child_created_count":len(created),
        "duplicate_node_count":len(duplicate),
        "accepted_into_tree_count":
            sum(row["accepted_into_tree"] for row in proposals),
        "packing_fingerprint_count":
            sum(len(row["packing_fingerprints"]) for row in proposals),
        "outcome_counts":dict(sorted(outcome_counts.items())),
        "reason_counts":dict(sorted(reason_counts.items())),
        "evaluated_candidate_counts":sorted(set(
            int(row["evaluated_candidate_count"])
            for row in proposals
            if isinstance(row["evaluated_candidate_count"],int)
        )),
        "all_provider_evidence_exact":
            bool(evidence_validation)
            and all(
                row.get("found") is True
                and row.get("exact_match") is True
                for row in evidence_validation
            ),
        "evidence_validation":evidence_validation,
        "proposals":proposals,
    }

dead_rows=[root_summary[root] for root in sorted(DEAD_ROOTS)]
working_rows=[root_summary[root] for root in sorted(WORKING_ROOTS)]

dead_all_top_frontier_rejected=all(
    row["proposal_count"]>0
    and row["provider_evaluated_count"]==row["proposal_count"]
    and row["feasible_count"]==0
    and row["provider_rejected_count"]==row["proposal_count"]
    and row["child_created_count"]==0
    for row in dead_rows
)
working_any_feasible=any(
    row["feasible_count"]>0 for row in working_rows
)
working_any_child_created=any(
    row["child_created_count"]>0 for row in working_rows
)
working_all_have_child_created=all(
    row["child_created_count"]>0 for row in working_rows
)

# Build exact persistent-decision inventory for the ten R10 root states.
decision_by_root=defaultdict(list)
decision_total=0
if DECISION_ROOT.is_dir():
    for path in DECISION_ROOT.rglob("*.json"):
        decision_total+=1
        try:
            doc=load(path)
        except Exception:
            continue
        q=doc.get("query_identity")
        if not isinstance(q,dict):
            continue
        context=str(q.get("context_id"))
        sequence=str(q.get("current_sequence"))
        matched=None
        for root in all_roots:
            if (
                context==selected_context[root]
                and sequence==selected_sequence[root]
            ):
                matched=root
                break
        if matched is None:
            continue
        decision_by_root[matched].append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "query_key":doc.get("query_key"),
            "position":q.get("position"),
            "target_amino_acid":q.get("target_amino_acid"),
            "feasible":doc.get("feasible"),
            "reason":doc.get("reason"),
            "evaluated_candidate_count":
                doc.get("evaluated_candidate_count"),
            "packing_fingerprints":
                list(doc.get("packing_fingerprints") or []),
            "source_decision_fingerprint":
                doc.get("source_decision_fingerprint"),
        })

decision_state_summary={}
for root in sorted(all_roots):
    records=decision_by_root.get(root,[])
    feasible=[row for row in records if row["feasible"] is True]
    reasons=Counter(str(row["reason"]) for row in records)
    action_keys={
        (int(row["position"]),str(row["target_amino_acid"]))
        for row in records
        if isinstance(row.get("position"),int)
        and isinstance(row.get("target_amino_acid"),str)
    }
    proposal_actions={
        (row["position"],row["amino_acid"])
        for row in root_summary[root]["proposals"]
    }
    feasible_outside=[
        row for row in feasible
        if (
            isinstance(row.get("position"),int)
            and isinstance(row.get("target_amino_acid"),str)
            and (int(row["position"]),str(row["target_amino_acid"]))
                not in proposal_actions
        )
    ]
    decision_state_summary[root]={
        "group":"DEAD" if root in DEAD_ROOTS else "WORKING",
        "decision_count":len(records),
        "unique_action_count":len(action_keys),
        "feasible_count":len(feasible),
        "rejected_count":len(records)-len(feasible),
        "reason_counts":dict(sorted(reasons.items())),
        "proposal_action_overlap_count":
            len(action_keys & proposal_actions),
        "proposal_action_count":len(proposal_actions),
        "feasible_outside_current_wave_proposals_count":
            len(feasible_outside),
        "feasible_outside_current_wave_proposals":
            feasible_outside,
        "records":records,
    }

dead_any_known_feasible_outside_top_frontier=any(
    decision_state_summary[root][
        "feasible_outside_current_wave_proposals_count"
    ]>0
    for root in DEAD_ROOTS
)
dead_all_decision_inventory_only_current_frontier=all(
    decision_state_summary[root]["unique_action_count"]
    <= root_summary[root]["proposal_count"]
    for root in DEAD_ROOTS
)

# Provider/source reason semantics.
reason_sites={
    reason:source_reason_sites(reason)
    for reason in REASONS
}
frontier_semantics=executor_frontier_semantics()
retry=retry_semantics()

# Does retry source maintain persistent rejected-action memory? This is a
# static audit of names/contracts, not a behavioral assumption.
search_source=SEARCH.read_text(encoding="utf-8",errors="ignore")
executor_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
persistent_rejected_memory_tokens=(
    "rejected_action",
    "evaluated_action",
    "attempted_action",
    "provider_rejected_actions",
    "proposal_cursor",
    "proposal_offset",
)
persistent_rejected_action_memory_present=any(
    token in search_source or token in executor_source
    for token in persistent_rejected_memory_tokens
)

# The current expand path truncates policy candidates before provider filtering.
truncate_before_provider=(
    "candidates = candidates[:proposal_limit]" in executor_source
    and executor_source.index("candidates = candidates[:proposal_limit]")
        < executor_source.index("self.packing_provider.evaluate")
)
node_marked_expanded_after_bounded_frontier=(
    "node.expanded = True" in executor_source
    and executor_source.index("node.expanded = True")
        > executor_source.index("candidates = candidates[:proposal_limit]")
)

# Compare groups.
def aggregate(rows):
    return {
        "root_count":len(rows),
        "proposal_count":sum(row["proposal_count"] for row in rows),
        "provider_evaluated_count":
            sum(row["provider_evaluated_count"] for row in rows),
        "feasible_count":sum(row["feasible_count"] for row in rows),
        "provider_rejected_count":
            sum(row["provider_rejected_count"] for row in rows),
        "child_created_count":
            sum(row["child_created_count"] for row in rows),
        "accepted_into_tree_count":
            sum(row["accepted_into_tree_count"] for row in rows),
        "reason_counts":dict(sorted(sum(
            (Counter(row["reason_counts"]) for row in rows),
            Counter(),
        ).items())),
    }

dead_aggregate=aggregate(dead_rows)
working_aggregate=aggregate(working_rows)

provider_discriminative_on_same_wave=(
    dead_all_top_frontier_rejected
    and working_any_feasible
    and working_any_child_created
)

formal_missing=(r15.get("formal_missing_canary_authority_features") or [])
terminal_safe=(
    (r15.get("checks") or {}).get(
        "terminal_and_exactly_once_invariants_preserved"
    ) is True
)

if not terminal_safe:
    classification="TERMINAL_EXACTLY_ONCE_SAFETY_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R17_AUDIT_TERMINAL_SAFETY"
elif dead_any_known_feasible_outside_top_frontier:
    classification=(
        "DEAD_ROOT_SEARCH_STARVATION_PROVEN_FEASIBLE_PACKING_EXISTS_"
        "OUTSIDE_CURRENT_TOP_PROPOSAL_FRONTIER"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R17_PATCH_ON_DEMAND_PROPOSAL_FRONTIER_ADVANCEMENT"
    )
elif (
    provider_discriminative_on_same_wave
    and truncate_before_provider
    and node_marked_expanded_after_bounded_frontier
    and not persistent_rejected_action_memory_present
):
    classification=(
        "DEAD_ROOT_TOP_PROPOSAL_FRONTIER_EXHAUSTED_PROVIDER_IS_DISCRIMINATIVE_"
        "LOWER_RANKED_FEASIBILITY_UNRESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R17_AUDIT_PROPOSAL_FRONTIER_COMPLETENESS_"
        "AND_DESIGN_NONREPEATING_RETRY"
    )
elif dead_all_top_frontier_rejected and not working_any_feasible:
    classification=(
        "PACKING_GATE_REJECTION_BROAD_ACROSS_DEAD_AND_WORKING_ROOTS_"
        "STRICTNESS_AUDIT_REQUIRED"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R17_AUDIT_PROVIDER_GATE_THRESHOLDS_AND_POSITIVE_CONTROLS"
    )
else:
    classification=(
        "DEAD_VS_WORKING_PACKING_FRONTIER_COMPARISON_REQUIRES_FOCUSED_FOLLOWUP"
    )
    next_action="R46_R14_R4_R3_R3_R6_R17_TRACE_FRONTIER_AND_PROVIDER_OUTCOMES"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r16-dead-working-packing-frontier-v1",
    "audit_mode":"READ_ONLY_R10_DEAD_WORKING_INTERNAL_EVIDENCE_PERSISTENT_DECISION_AND_GATE_SOURCE_COMPARISON",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "internal_node_evidence_collection_present":
            internal_path.is_file(),
        "internal_node_evidence_block_count_10":
            len(blocks)==10,
        "dead_root_count_4":len(DEAD_ROOTS)==4,
        "working_root_count_6":len(WORKING_ROOTS)==6,
        "selected_expand_node_resolved_all_10":
            len(selected_node_id)==10
            and all(selected_sequence[root] for root in all_roots),
        "dead_all_top_frontier_provider_rejected":
            dead_all_top_frontier_rejected,
        "working_any_feasible_proposal":
            working_any_feasible,
        "working_any_child_created":
            working_any_child_created,
        "working_all_have_child_created":
            working_all_have_child_created,
        "provider_discriminative_on_same_wave":
            provider_discriminative_on_same_wave,
        "all_root_provider_evidence_exact":
            all(
                row["all_provider_evidence_exact"]
                for row in root_summary.values()
                if row["provider_evaluated_count"]>0
            ),
        "persistent_decision_records_found_for_all_10_roots":
            all(
                len(decision_by_root.get(root,[]))>0
                for root in all_roots
            ),
        "dead_known_feasible_action_outside_current_frontier":
            dead_any_known_feasible_outside_top_frontier,
        "dead_decision_inventory_only_current_frontier":
            dead_all_decision_inventory_only_current_frontier,
        "policy_candidates_truncated_before_provider":
            truncate_before_provider,
        "node_marked_expanded_after_bounded_frontier":
            node_marked_expanded_after_bounded_frontier,
        "persistent_rejected_action_memory_present":
            persistent_rejected_action_memory_present,
        "reject_rotamer_geometry_source_site_found":
            bool(reason_sites["REJECT_PROPOSED_ROTAMER_GEOMETRY"]),
        "reject_insufficient_positions_source_site_found":
            bool(reason_sites["REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS"]),
        "pass_simultaneous_packing_source_site_found":
            bool(reason_sites["PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"]),
        "terminal_and_exactly_once_invariants_preserved":
            terminal_safe,
        "formal_runner_migration_still_required":
            bool(formal_missing),
        "source_snapshots_unchanged_all_10":
            (post.get("checks") or {}).get(
                "source_snapshots_unchanged_all_10"
            ) is True,
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "r10_wave_artifact":{
        "path":str(wave_path),
        "sha256":sha(wave_path),
    },
    "internal_node_evidence":{
        "path":str(internal_path),
        "sha256":sha(internal_path),
        "contract":internal_doc.get("contract"),
        "block_count":len(blocks),
    },
    "dead_root_ids":sorted(DEAD_ROOTS),
    "working_root_ids":sorted(WORKING_ROOTS),
    "root_summary":root_summary,
    "dead_aggregate":dead_aggregate,
    "working_aggregate":working_aggregate,
    "persistent_decision_state_summary":decision_state_summary,
    "persistent_decision_total_json_count":decision_total,
    "reason_source_sites":reason_sites,
    "expand_frontier_semantics":frontier_semantics,
    "retry_semantics":retry,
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
print("NEXT_ACTION="+d["next_action"])

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

ie=d["internal_node_evidence"]
print("INTERNAL_NODE_EVIDENCE="+ie["path"])
print("INTERNAL_NODE_EVIDENCE_SHA256="+ie["sha256"])
print("INTERNAL_NODE_EVIDENCE_CONTRACT="+str(ie["contract"]))
print("INTERNAL_NODE_EVIDENCE_BLOCK_COUNT="+str(ie["block_count"]))
print("DEAD_ROOT_IDS="+json.dumps(d["dead_root_ids"]))
print("WORKING_ROOT_IDS="+json.dumps(d["working_root_ids"]))
print("DEAD_AGGREGATE="+json.dumps(d["dead_aggregate"],sort_keys=True))
print("WORKING_AGGREGATE="+json.dumps(d["working_aggregate"],sort_keys=True))
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))

for root,row in sorted(d["root_summary"].items()):
    print(
        "ROOT_FRONTIER "
        f"root_id={root} group={row['group']} "
        f"selected_node_id={row['node_id']} "
        f"selected_remaining_budget={row['selected_remaining_budget']} "
        f"max_proposals={row['maximum_proposals']} "
        f"max_branching={row['maximum_branching']} "
        f"proposals={row['proposal_count']} "
        f"evaluated={row['provider_evaluated_count']} "
        f"feasible={row['feasible_count']} "
        f"rejected={row['provider_rejected_count']} "
        f"child_created={row['child_created_count']} "
        f"accepted={row['accepted_into_tree_count']} "
        f"outcomes={json.dumps(row['outcome_counts'],sort_keys=True)} "
        f"reasons={json.dumps(row['reason_counts'],sort_keys=True)} "
        f"candidate_counts={json.dumps(row['evaluated_candidate_counts'])} "
        f"evidence_exact={str(bool(row['all_provider_evidence_exact'])).lower()}"
    )
    for proposal in row["proposals"]:
        print(
            "ROOT_PROPOSAL "
            f"root_id={root} group={row['group']} "
            f"rank={proposal['rank']} position={proposal['position']} "
            f"aa={proposal['amino_acid']} prob={proposal['policy_probability']} "
            f"evaluated={str(bool(proposal['provider_evaluated'])).lower()} "
            f"feasible={proposal['feasible']} "
            f"reason={proposal['decision_reason']} "
            f"candidate_count={proposal['evaluated_candidate_count']} "
            f"packing_count={len(proposal['packing_fingerprints'])} "
            f"accepted={str(bool(proposal['accepted_into_tree'])).lower()} "
            f"child={proposal['child_node_id']} "
            f"outcome={proposal['tree_outcome']}"
        )

for root,row in sorted(d["persistent_decision_state_summary"].items()):
    print(
        "STATE_DECISION_SUMMARY "
        f"root_id={root} group={row['group']} "
        f"decision_count={row['decision_count']} "
        f"unique_actions={row['unique_action_count']} "
        f"feasible={row['feasible_count']} "
        f"rejected={row['rejected_count']} "
        f"proposal_overlap={row['proposal_action_overlap_count']}/"
        f"{row['proposal_action_count']} "
        f"feasible_outside_frontier={row['feasible_outside_current_wave_proposals_count']} "
        f"reasons={json.dumps(row['reason_counts'],sort_keys=True)}"
    )
    for record in row["feasible_outside_current_wave_proposals"]:
        print(
            "FEASIBLE_OUTSIDE_FRONTIER "
            f"root_id={root} position={record['position']} "
            f"aa={record['target_amino_acid']} reason={record['reason']} "
            f"packing_count={len(record['packing_fingerprints'])} "
            f"path={record['path']}"
        )

for reason,sites in d["reason_source_sites"].items():
    for site in sites:
        print(
            "GATE_REASON_SOURCE "
            f"reason={reason} path={site['path']} line={site['line']} "
            f"function={site['function']} "
            f"statement={site['statement'].replace(chr(10),' ')[:9000]}"
        )
        for cond in site["conditions"]:
            print(
                "GATE_REASON_CONDITION "
                f"reason={reason} path={site['path']} line={cond['line']} "
                f"test={cond['test'].replace(chr(10),' ')[:9000]}"
            )

ef=d["expand_frontier_semantics"]
print(
    "EXPAND_FRONTIER_SOURCE "
    f"path={ef['path']} sha={ef['sha256']} "
    f"line={ef['line']} end_line={ef['end_line']}"
)
for row in ef["rows"]:
    print(
        "EXPAND_FRONTIER_SEMANTIC "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

rs=d["retry_semantics"]
for row in rs["rows"]:
    print(
        "RETRY_SEMANTIC "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R16_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_R10_DEAD_WORKING_INTERNAL_EVIDENCE_PERSISTENT_DECISION_AND_GATE_SOURCE_COMPARISON"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |INTERNAL_NODE_EVIDENCE|INTERNAL_NODE_EVIDENCE_SHA256|INTERNAL_NODE_EVIDENCE_CONTRACT|INTERNAL_NODE_EVIDENCE_BLOCK_COUNT|DEAD_ROOT_IDS|WORKING_ROOT_IDS|DEAD_AGGREGATE|WORKING_AGGREGATE|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|ROOT_FRONTIER |ROOT_PROPOSAL |STATE_DECISION_SUMMARY |FEASIBLE_OUTSIDE_FRONTIER |GATE_REASON_SOURCE |GATE_REASON_CONDITION |EXPAND_FRONTIER_SOURCE |EXPAND_FRONTIER_SEMANTIC |RETRY_SEMANTIC )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
