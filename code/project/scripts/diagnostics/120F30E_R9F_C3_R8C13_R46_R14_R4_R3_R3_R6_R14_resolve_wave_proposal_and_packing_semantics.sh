#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R14"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_wave_proposal_and_packing_semantics_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r14_wave_proposal_packing_semantics.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r14_details.txt"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"
DECISION_ROOT="$PROJECT/cache/on_demand_packing_decisions"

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
R13_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R13_audit_expand_and_packing_decisions_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R13_DIR" ] && [ -d "$R13_DIR" ] || fail 2 "R13_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R13_REPORT="$R13_DIR/r46_r14_r4_r3_r3_r6_r13_expand_packing.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R13_REPORT" \
         "$EXECUTOR" "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$EXECUTOR" | awk '{print $1}')" = "$EXPECTED_EXECUTOR_SHA" ] \
  || fail 2 "EXECUTOR_SHA_DIFFERS"
[ "$(sha256sum "$CURRENT_WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] \
  || fail 2 "FORMAL_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R13_REPORT" \
  "$EXECUTOR" "$CURRENT_WRAPPER" "$FORMAL_RUNNER" \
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
R13_REPORT=pathlib.Path(sys.argv[4]).resolve()
EXECUTOR=pathlib.Path(sys.argv[5]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[6]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[7]).resolve()
EVIDENCE_ROOT=pathlib.Path(sys.argv[8]).resolve()
DECISION_ROOT=pathlib.Path(sys.argv[9]).resolve()

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

DEAD_ROOTS={
    "106fb9621672568b4b1dcfff33745950deef4093769e41466a3ae1beaa201d06",
    "380919f82e12dd8fd1a2199c36f292aa0c4df0565db05f0c38a6500723caca13",
    "81c0a1a05672af5ebb7533dd76a402fd7a0b8a532dadb44c3be32776def101c4",
    "98ea52229e82545f575fd321ecf2e7d3c59c15986e27e207f3691b5d58102a39",
}

IDENTITY_FIELDS=(
    "context_id",
    "scaffold_id",
    "pose_id",
    "current_sequence",
    "position",
    "target_amino_acid",
    "remaining_budget",
)

def load(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def flatten(value:Any,prefix="",depth=0,max_depth=12):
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

def first_suffix(flat:dict, suffix:str):
    exact=[]
    for key,value in flat.items():
        tail=key.lower().split(".")[-1]
        tail=re.sub(r"\[\d+\]$","",tail)
        if tail==suffix.lower():
            exact.append((key,value))
    # Prefer request/action identity paths when available.
    exact.sort(
        key=lambda item:(
            0 if any(tok in item[0].lower() for tok in (
                "request_action_identity","request_identity","request."
            )) else 1,
            len(item[0]),
            item[0],
        )
    )
    return exact[0][1] if exact else None

def canonical_identity(flat:dict):
    result={}
    for field in IDENTITY_FIELDS:
        value=first_suffix(flat,field)
        if value is not None:
            result[field]=value
    return result

def identity_key(identity:dict):
    if not all(field in identity for field in IDENTITY_FIELDS):
        return None
    return tuple(str(identity[field]) for field in IDENTITY_FIELDS)

def proposal_records(value:Any, loc=""):
    rows=[]
    if isinstance(value,dict):
        proposals=value.get("proposals")
        if isinstance(proposals,list) and proposals and all(
            isinstance(row,dict) for row in proposals
        ):
            root=value.get("root_id")
            node=value.get("node_id")
            rows.append({
                "location":loc,
                "root_id":None if root is None else str(root),
                "node_id":None if node is None else str(node),
                "packing_runtime_mode":value.get("packing_runtime_mode"),
                "maximum_proposals":value.get("maximum_proposals"),
                "maximum_branching":value.get("maximum_branching"),
                "packing_features_current":value.get("packing_features_current"),
                "input_fingerprint":value.get("input_fingerprint"),
                "packing_feature_fingerprint":
                    value.get("packing_feature_fingerprint"),
                "policy_action_view_fingerprint":
                    value.get("policy_action_view_fingerprint"),
                "proposals":proposals,
            })
        for key,child in value.items():
            if isinstance(child,(dict,list)):
                child_loc=f"{loc}.{key}" if loc else str(key)
                rows.extend(proposal_records(child,child_loc))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(proposal_records(child,f"{loc}[{idx}]"))
    return rows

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

def expand_semantics(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    funcs=[
        n for n in ast.walk(tree)
        if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
        and n.name=="expand"
        and "provider_evaluated" in seg(n)
        and "accepted_into_tree" in seg(n)
    ]
    if len(funcs)!=1:
        raise RuntimeError(f"expand function count={len(funcs)}")
    fn=funcs[0]
    relevant=[]
    for n in ast.walk(fn):
        text=""
        kind=None
        if isinstance(n,ast.If):
            text=seg(n.test); kind="IF"
        elif isinstance(n,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
            text=seg(n); kind=type(n).__name__
        elif isinstance(n,ast.Call):
            text=seg(n); kind="CALL"
        elif isinstance(n,ast.Continue):
            text="continue"; kind="CONTINUE"
        if not text:
            continue
        if any(tok in text for tok in (
            'row["tree_outcome"]',
            'row["accepted_into_tree"]',
            'row["feasible"]',
            "decision.feasible",
            "accepted.append",
            "node.children",
            "maximum_branching",
        )):
            relevant.append({
                "line":n.lineno,
                "kind":kind,
                "text":text[:14000],
            })
    relevant.sort(key=lambda r:(r["line"],r["kind"] or "",r["text"]))
    return {
        "path":str(path),
        "sha256":sha(path),
        "line":fn.lineno,
        "end_line":fn.end_lineno,
        "relevant":relevant,
    }

pre=load(PRESTATE)
post=load(POSTAUDIT)
r13=load(R13_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("R10 root_count differs")
if int(pre.get("simulations_per_root",-1))!=1:
    raise RuntimeError("R10 simulations/root differs")

for key in (
    "all_10_root_samples_non_none_proven",
    "all_4_dead_root_samples_non_none_proven",
    "expand_method_found",
    "expand_provider_calls_present",
    "expand_child_write_present",
    "expand_rejection_paths_present",
    "all_dead_roots_have_exact_8_evidence_records",
    "packing_decision_contract_interpretation_incomplete",
    "terminal_and_exactly_once_invariants_preserved",
    "formal_runner_missing_canary_authority_features",
):
    if (r13.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R13 prerequisite false: {key}")

for path,expected,label in (
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

cont=(post.get("continuation") or {}).get("document") or {}
wave_artifact=(cont.get("wave_artifact") or {})
wave_path_raw=wave_artifact.get("cache_path")
if not isinstance(wave_path_raw,str):
    raise RuntimeError("R10 wave artifact cache_path absent")
WAVE_PATH=pathlib.Path(wave_path_raw).resolve()
if not WAVE_PATH.is_file():
    raise RuntimeError(f"R10 wave artifact missing: {WAVE_PATH}")
wave_doc=load(WAVE_PATH)

# Dead-root immutable identity from R10 prestate.
dead_identity={}
dead_node_ids={}
for root in sorted(DEAD_ROOTS):
    path=pathlib.Path(pre["roots"][root]["path"]).resolve()
    doc=load(path)
    node=root_node(doc)
    flat=flatten(doc)
    identity={
        "context_id":first_suffix(flat,"context_id"),
        "scaffold_id":first_suffix(flat,"scaffold_id"),
        "pose_id":first_suffix(flat,"pose_id"),
        "current_sequence":node.get("sequence"),
        "remaining_budget":node.get("remaining_budget"),
    }
    dead_identity[root]=identity
    dead_node_ids[root]=str(node.get("node_id"))

# Primary evidence: exact internal-node inference proposals written by R10 wave.
all_proposal_blocks=proposal_records(wave_doc)
proposal_blocks_by_root=defaultdict(list)
for block in all_proposal_blocks:
    rid=block.get("root_id")
    nid=block.get("node_id")
    matched=None
    if rid in DEAD_ROOTS:
        matched=rid
    else:
        for root,node_id in dead_node_ids.items():
            if nid==node_id:
                matched=root
                break
    if matched is not None:
        proposal_blocks_by_root[matched].append(block)

proposal_summary={}
for root in sorted(DEAD_ROOTS):
    blocks=proposal_blocks_by_root.get(root,[])
    proposals=[]
    for block in blocks:
        for row in block["proposals"]:
            proposals.append({
                "location":block["location"],
                "rank":row.get("rank"),
                "position":row.get("position"),
                "amino_acid":row.get("amino_acid"),
                "policy_probability":row.get("policy_probability"),
                "provider_evaluated":row.get("provider_evaluated"),
                "provider_evidence_fingerprint":
                    row.get("provider_evidence_fingerprint"),
                "feasible":row.get("feasible"),
                "decision_reason":row.get("decision_reason"),
                "evaluated_candidate_count":
                    row.get("evaluated_candidate_count"),
                "packing_fingerprints":
                    list(row.get("packing_fingerprints") or []),
                "accepted_into_tree":row.get("accepted_into_tree"),
                "child_prior":row.get("child_prior"),
                "child_node_id":row.get("child_node_id"),
                "tree_outcome":row.get("tree_outcome"),
            })

    counts=Counter(str(row.get("tree_outcome")) for row in proposals)
    evaluated=[row for row in proposals if row.get("provider_evaluated") is True]
    feasible=[row for row in proposals if row.get("feasible") is True]
    rejected=[row for row in proposals if row.get("tree_outcome")=="PROVIDER_REJECTED"]
    accepted=[row for row in proposals if row.get("accepted_into_tree") is True]
    child_rows=[row for row in proposals if row.get("child_node_id") is not None]
    not_eval=[
        row for row in proposals
        if row.get("tree_outcome")=="NOT_EVALUATED_BRANCHING_LIMIT"
    ]

    proposal_summary[root]={
        "block_count":len(blocks),
        "proposal_count":len(proposals),
        "provider_evaluated_count":len(evaluated),
        "feasible_count":len(feasible),
        "provider_rejected_count":len(rejected),
        "accepted_into_tree_count":len(accepted),
        "child_node_id_count":len(child_rows),
        "not_evaluated_branching_limit_count":len(not_eval),
        "tree_outcome_counts":dict(sorted(counts.items())),
        "decision_reasons":dict(sorted(Counter(
            str(row.get("decision_reason"))
            for row in evaluated
        ).items())),
        "evaluated_candidate_counts":sorted(set(
            int(row["evaluated_candidate_count"])
            for row in evaluated
            if isinstance(row.get("evaluated_candidate_count"),int)
        )),
        "proposals":proposals,
    }

all_dead_have_wave_proposals=all(
    proposal_summary[root]["proposal_count"]>0
    for root in DEAD_ROOTS
)
all_dead_provider_evaluated=all(
    proposal_summary[root]["provider_evaluated_count"]>0
    for root in DEAD_ROOTS
)
all_dead_zero_feasible=all(
    proposal_summary[root]["feasible_count"]==0
    for root in DEAD_ROOTS
)
all_dead_zero_accepted=all(
    proposal_summary[root]["accepted_into_tree_count"]==0
    for root in DEAD_ROOTS
)
all_dead_zero_child_ids=all(
    proposal_summary[root]["child_node_id_count"]==0
    for root in DEAD_ROOTS
)
all_dead_evaluated_are_provider_rejected=all(
    proposal_summary[root]["provider_evaluated_count"]
    == proposal_summary[root]["provider_rejected_count"]
    and proposal_summary[root]["provider_evaluated_count"]>0
    for root in DEAD_ROOTS
)

# Secondary evidence: exact evidence documents by canonical action identity.
evidence_by_root=defaultdict(list)
evidence_identity_index=defaultdict(list)
if EVIDENCE_ROOT.is_dir():
    for path in EVIDENCE_ROOT.rglob("*.json"):
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        ident=canonical_identity(flat)
        key=identity_key(ident)
        if key is None:
            continue
        matched=None
        for root,base in dead_identity.items():
            if (
                str(ident["context_id"])==str(base["context_id"])
                and str(ident["scaffold_id"])==str(base["scaffold_id"])
                and str(ident["pose_id"])==str(base["pose_id"])
                and str(ident["current_sequence"])==str(base["current_sequence"])
                and int(ident["remaining_budget"])==int(base["remaining_budget"])
            ):
                matched=root
                break
        if matched is None:
            continue

        semantic={
            k:v for k,v in flat.items()
            if any(tok in k.lower() for tok in (
                "feasible","decision_reason","reason","packing_fingerprints",
                "evaluated_candidate_count","request_fingerprint",
                "evidence_fingerprint","status","outcome",
            ))
        }
        rec={
            "path":str(path.resolve()),
            "sha256":sha(path),
            "identity":ident,
            "identity_key":list(key),
            "semantics":semantic,
        }
        evidence_by_root[matched].append(rec)
        evidence_identity_index[key].append(rec)

# Secondary decision cache: canonical action identity, not request fingerprint.
decision_identity_index=defaultdict(list)
decision_schema_examples=[]
decision_total=0
if DECISION_ROOT.is_dir():
    for path in DECISION_ROOT.rglob("*.json"):
        decision_total+=1
        try:
            doc=load(path)
        except Exception:
            continue
        flat=flatten(doc)
        ident=canonical_identity(flat)
        key=identity_key(ident)
        if len(decision_schema_examples)<12:
            decision_schema_examples.append({
                "path":str(path.resolve()),
                "identity":ident,
                "scalar_keys":sorted(flat)[:300],
            })
        if key is None:
            continue
        semantic={
            k:v for k,v in flat.items()
            if any(tok in k.lower() for tok in (
                "feasible","decision_reason","reason","packing_fingerprints",
                "evaluated_candidate_count","status","outcome","accepted",
                "candidate","rotamer","clash",
            ))
        }
        decision_identity_index[key].append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "identity":ident,
            "semantics":semantic,
            "all_scalars":flat,
        })

canonical_join={}
for root in sorted(DEAD_ROOTS):
    rows=[]
    for evidence in evidence_by_root.get(root,[]):
        key=tuple(evidence["identity_key"])
        decisions=decision_identity_index.get(key,[])
        rows.append({
            "evidence":evidence,
            "decision_count":len(decisions),
            "decisions":decisions,
        })
    canonical_join[root]=rows

canonical_join_counts={
    root:sum(row["decision_count"] for row in rows)
    for root,rows in canonical_join.items()
}
all_dead_have_canonical_decision_links=all(
    canonical_join_counts.get(root,0)>0
    for root in DEAD_ROOTS
)

# Compare wave proposal semantics against evidence semantic fields using
# position+amino acid as the within-root action key.
proposal_action_map={}
for root,summary in proposal_summary.items():
    proposal_action_map[root]={
        (int(row["position"]),str(row["amino_acid"])):row
        for row in summary["proposals"]
        if isinstance(row.get("position"),int)
        and isinstance(row.get("amino_acid"),str)
    }

evidence_action_map=defaultdict(dict)
for root,records in evidence_by_root.items():
    for record in records:
        ident=record["identity"]
        try:
            action=(int(ident["position"]),str(ident["target_amino_acid"]))
        except Exception:
            continue
        evidence_action_map[root][action]=record

wave_evidence_action_overlap={}
for root in DEAD_ROOTS:
    wave_actions=set(proposal_action_map.get(root,{}))
    evidence_actions=set(evidence_action_map.get(root,{}))
    wave_evidence_action_overlap[root]={
        "wave_action_count":len(wave_actions),
        "evidence_action_count":len(evidence_actions),
        "intersection_count":len(wave_actions&evidence_actions),
        "wave_only":sorted([list(x) for x in wave_actions-evidence_actions]),
        "evidence_only":sorted([list(x) for x in evidence_actions-wave_actions]),
    }

all_dead_eight_action_overlap=all(
    row["intersection_count"]==8
    for row in wave_evidence_action_overlap.values()
)

expand=expand_semantics(EXECUTOR)

# Formal migration remains frozen but not applied.
canary_flags=runner_flags(CURRENT_WRAPPER)
formal_flags=runner_flags(FORMAL_RUNNER)
formal_missing=[
    key for key,value in canary_flags.items()
    if value is True and formal_flags.get(key) is not True
]

terminal_safe=(
    (r13.get("checks") or {}).get(
        "terminal_and_exactly_once_invariants_preserved"
    ) is True
)

if (
    all_dead_have_wave_proposals
    and all_dead_provider_evaluated
    and all_dead_zero_feasible
    and all_dead_evaluated_are_provider_rejected
    and all_dead_zero_accepted
    and all_dead_zero_child_ids
):
    dead_classification=(
        "DEAD_ROOTS_NOT_SOFTWARE_LOCKED_R10_ALL_EVALUATED_PROPOSALS_PROVIDER_REJECTED"
    )
    next_dead_action=(
        "AUDIT_PACKING_REJECTION_REASONS_AND_GATE_STRICTNESS_AGAINST_WORKING_ROOTS"
    )
elif (
    all_dead_have_wave_proposals
    and any(
        proposal_summary[root]["feasible_count"]>0
        for root in DEAD_ROOTS
    )
    and all_dead_zero_child_ids
):
    dead_classification=(
        "DEAD_ROOTS_HAVE_FEASIBLE_WAVE_PROPOSALS_BUT_NO_CHILD_TREE_EXPAND_BUG"
    )
    next_dead_action="PATCH_PACKING_PUCT_TREE_EXPAND_CHILD_CONSTRUCTION"
else:
    dead_classification=(
        "R10_WAVE_PROPOSAL_SEMANTICS_PRESENT_BUT_NOT_YET_DECISIVE"
    )
    next_dead_action="TRACE_WAVE_PROPOSAL_OUTCOME_SCHEMA"

if not terminal_safe:
    classification="TERMINAL_EXACTLY_ONCE_SAFETY_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R15_AUDIT_TERMINAL_SAFETY"
elif dead_classification.startswith("DEAD_ROOTS_NOT_SOFTWARE_LOCKED"):
    classification=(
        "R10_DEAD_ROOT_CHILDLESSNESS_EXPLAINED_BY_PROVIDER_REJECTION_"
        "FORMAL_AUTHORITY_MIGRATION_STILL_FROZEN"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R15_AUDIT_DEAD_VS_WORKING_PACKING_REJECTION_STRICTNESS"
    )
elif dead_classification.endswith("TREE_EXPAND_BUG"):
    classification=(
        "R10_DEAD_ROOT_TREE_EXPAND_CHILD_CONSTRUCTION_BUG_PROVEN_"
        "FORMAL_AUTHORITY_MIGRATION_STILL_FROZEN"
    )
    next_action="R46_R14_R4_R3_R3_R6_R15_PATCH_PACKING_PUCT_TREE_EXPAND"
else:
    classification=(
        "R10_WAVE_PROPOSAL_SEMANTICS_REQUIRE_FOCUSED_FOLLOWUP_"
        "FORMAL_AUTHORITY_MIGRATION_STILL_FROZEN"
    )
    next_action="R46_R14_R4_R3_R3_R6_R15_TRACE_WAVE_PROPOSAL_OUTCOMES"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r14-wave-proposal-packing-semantics-v1",
    "audit_mode":"READ_ONLY_R10_WAVE_PROPOSAL_PRIMARY_EVIDENCE_AND_CANONICAL_PACKING_JOIN",
    "classification":classification,
    "dead_root_classification":dead_classification,
    "next_dead_action":next_dead_action,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "r10_wave_artifact_present":WAVE_PATH.is_file(),
        "all_dead_root_samples_non_none_proven":
            (r13.get("checks") or {}).get(
                "all_4_dead_root_samples_non_none_proven"
            ) is True,
        "all_dead_roots_have_r10_wave_proposal_evidence":
            all_dead_have_wave_proposals,
        "all_dead_roots_have_provider_evaluated_proposals":
            all_dead_provider_evaluated,
        "all_dead_roots_zero_feasible_wave_proposals":
            all_dead_zero_feasible,
        "all_dead_evaluated_wave_proposals_provider_rejected":
            all_dead_evaluated_are_provider_rejected,
        "all_dead_roots_zero_accepted_into_tree":
            all_dead_zero_accepted,
        "all_dead_roots_zero_child_node_ids":
            all_dead_zero_child_ids,
        "all_dead_roots_exact_eight_wave_evidence_action_overlap":
            all_dead_eight_action_overlap,
        "all_dead_roots_have_canonical_decision_links":
            all_dead_have_canonical_decision_links,
        "expand_source_provider_rejection_branch_present":
            any(
                'row["tree_outcome"] = "PROVIDER_REJECTED"' in row["text"]
                for row in expand["relevant"]
            ),
        "expand_source_child_write_present":
            any("node.children" in row["text"] for row in expand["relevant"]),
        "terminal_and_exactly_once_invariants_preserved":
            terminal_safe,
        "formal_runner_missing_canary_authority_features":
            bool(formal_missing),
        "source_snapshots_unchanged_all_10":
            (post.get("checks") or {}).get(
                "source_snapshots_unchanged_all_10"
            ) is True,
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "r10_wave_artifact":{
        "path":str(WAVE_PATH),
        "sha256":sha(WAVE_PATH),
        "proposal_block_count":len(all_proposal_blocks),
    },
    "dead_identity":dead_identity,
    "dead_node_ids":dead_node_ids,
    "proposal_summary_by_root":proposal_summary,
    "wave_evidence_action_overlap":wave_evidence_action_overlap,
    "evidence_by_root":dict(evidence_by_root),
    "canonical_decision_join_by_root":canonical_join,
    "canonical_decision_join_count_by_root":canonical_join_counts,
    "decision_cache":{
        "root":str(DECISION_ROOT),
        "total_json_count":decision_total,
        "canonical_index_key_count":len(decision_identity_index),
        "schema_examples":decision_schema_examples,
    },
    "expand_source_semantics":expand,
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

wa=d["r10_wave_artifact"]
print("R10_WAVE_ARTIFACT="+wa["path"])
print("R10_WAVE_ARTIFACT_SHA256="+wa["sha256"])
print("R10_WAVE_PROPOSAL_BLOCK_COUNT="+str(wa["proposal_block_count"]))
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))
print("DECISION_CACHE_TOTAL_JSON_COUNT="+str(d["decision_cache"]["total_json_count"]))
print("DECISION_CANONICAL_INDEX_KEY_COUNT="+str(d["decision_cache"]["canonical_index_key_count"]))
print("CANONICAL_DECISION_JOIN_COUNT_BY_ROOT="+json.dumps(d["canonical_decision_join_count_by_root"],sort_keys=True))

for root,summary in sorted(d["proposal_summary_by_root"].items()):
    print(
        "WAVE_PROPOSAL_SUMMARY "
        f"root_id={root} blocks={summary['block_count']} "
        f"proposals={summary['proposal_count']} "
        f"provider_evaluated={summary['provider_evaluated_count']} "
        f"feasible={summary['feasible_count']} "
        f"provider_rejected={summary['provider_rejected_count']} "
        f"accepted_into_tree={summary['accepted_into_tree_count']} "
        f"child_node_ids={summary['child_node_id_count']} "
        f"not_evaluated={summary['not_evaluated_branching_limit_count']} "
        f"outcomes={json.dumps(summary['tree_outcome_counts'],sort_keys=True)} "
        f"reasons={json.dumps(summary['decision_reasons'],sort_keys=True)} "
        f"evaluated_candidate_counts={json.dumps(summary['evaluated_candidate_counts'])}"
    )
    for row in summary["proposals"]:
        print(
            "WAVE_PROPOSAL "
            f"root_id={root} rank={row['rank']} "
            f"position={row['position']} aa={row['amino_acid']} "
            f"prob={row['policy_probability']} "
            f"provider_evaluated={row['provider_evaluated']} "
            f"feasible={row['feasible']} "
            f"reason={row['decision_reason']} "
            f"evaluated_candidates={row['evaluated_candidate_count']} "
            f"packing_count={len(row['packing_fingerprints'])} "
            f"accepted={row['accepted_into_tree']} "
            f"child_node_id={row['child_node_id']} "
            f"tree_outcome={row['tree_outcome']}"
        )

for root,row in sorted(d["wave_evidence_action_overlap"].items()):
    print(
        "ACTION_OVERLAP "
        f"root_id={root} wave_actions={row['wave_action_count']} "
        f"evidence_actions={row['evidence_action_count']} "
        f"intersection={row['intersection_count']} "
        f"wave_only={json.dumps(row['wave_only'])} "
        f"evidence_only={json.dumps(row['evidence_only'])}"
    )

for root,joins in sorted(d["canonical_decision_join_by_root"].items()):
    for row in joins:
        ev=row["evidence"]
        print(
            "CANONICAL_EVIDENCE "
            f"root_id={root} decision_count={row['decision_count']} "
            f"path={ev['path']} identity={json.dumps(ev['identity'],sort_keys=True)} "
            f"semantics={json.dumps(ev['semantics'],sort_keys=True)}"
        )
        for dec in row["decisions"][:10]:
            print(
                "CANONICAL_DECISION "
                f"root_id={root} path={dec['path']} "
                f"identity={json.dumps(dec['identity'],sort_keys=True)} "
                f"semantics={json.dumps(dec['semantics'],sort_keys=True)}"
            )

ec=d["expand_source_semantics"]
print(
    "EXPAND_SOURCE "
    f"path={ec['path']} sha={ec['sha256']} "
    f"line={ec['line']} end_line={ec['end_line']}"
)
for row in ec["relevant"]:
    print(
        "EXPAND_SEMANTIC "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:10000]}"
    )

for label,flags in (
    ("CANARY",d["canary_authority_flags"]),
    ("FORMAL",d["formal_authority_flags"]),
):
    for key,value in sorted(flags.items()):
        print(f"{label}_AUTHORITY {key}={str(bool(value)).lower()}")
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R14_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_R10_WAVE_PROPOSAL_PRIMARY_EVIDENCE_AND_CANONICAL_PACKING_JOIN"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(DEAD_ROOT_CLASSIFICATION|NEXT_DEAD_ACTION|NEXT_ACTION|CHECK |R10_WAVE_ARTIFACT|R10_WAVE_ARTIFACT_SHA256|R10_WAVE_PROPOSAL_BLOCK_COUNT|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|DECISION_CACHE_TOTAL_JSON_COUNT|DECISION_CANONICAL_INDEX_KEY_COUNT|CANONICAL_DECISION_JOIN_COUNT_BY_ROOT|WAVE_PROPOSAL_SUMMARY |WAVE_PROPOSAL |ACTION_OVERLAP |CANONICAL_EVIDENCE |CANONICAL_DECISION |EXPAND_SOURCE |EXPAND_SEMANTIC |CANARY_AUTHORITY |FORMAL_AUTHORITY )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
