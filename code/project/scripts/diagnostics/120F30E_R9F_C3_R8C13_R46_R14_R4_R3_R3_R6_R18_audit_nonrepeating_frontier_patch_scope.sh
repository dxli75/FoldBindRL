#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R18"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_nonrepeating_frontier_patch_scope_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r18_frontier_patch_scope.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r18_details.txt"

SEARCH="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
INTERNAL_EVIDENCE="$PROJECT/src/foldbindrl/mcts/internal_node_evidence.py"
PERSISTENT_CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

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
R17_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R17_audit_provider_controls_and_policy_alignment_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R17_DIR" ] && [ -d "$R17_DIR" ] || fail 2 "R17_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R17_REPORT="$R17_DIR/r46_r14_r4_r3_r3_r6_r17_provider_controls_alignment.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R17_REPORT" \
         "$SEARCH" "$EXECUTOR" "$SNAPSHOT" "$INTERNAL_EVIDENCE" \
         "$PERSISTENT_CACHE" "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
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
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R17_REPORT" \
  "$SEARCH" "$EXECUTOR" "$SNAPSHOT" "$INTERNAL_EVIDENCE" \
  "$PERSISTENT_CACHE" "$CURRENT_WRAPPER" "$FORMAL_RUNNER" \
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
R17_REPORT=pathlib.Path(sys.argv[4]).resolve()
SEARCH=pathlib.Path(sys.argv[5]).resolve()
EXECUTOR=pathlib.Path(sys.argv[6]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[7]).resolve()
INTERNAL_EVIDENCE=pathlib.Path(sys.argv[8]).resolve()
PERSISTENT_CACHE=pathlib.Path(sys.argv[9]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[10]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[11]).resolve()

EXPECTED_SEARCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

FRONTIER_TOKENS=(
    "provider_rejected_action",
    "packing_rejected_action",
    "rejected_action",
    "proposal_cursor",
    "proposal_offset",
    "evaluated_action",
    "attempted_action",
    "packing_frontier_exhausted",
)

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
    result={}
    for row in rows:
        node_id=row.get("node_id")
        if node_id is not None:
            result[str(node_id)]=row
    return result

def proposal_blocks(value:Any,loc=""):
    rows=[]
    if isinstance(value,dict):
        props=value.get("proposals")
        if isinstance(props,list):
            rows.append({
                "location":loc,
                "root_id":None if value.get("root_id") is None else str(value.get("root_id")),
                "node_id":None if value.get("node_id") is None else str(value.get("node_id")),
                "maximum_proposals":value.get("maximum_proposals"),
                "maximum_branching":value.get("maximum_branching"),
                "proposals":props,
            })
        for key,child in value.items():
            if isinstance(child,(dict,list)):
                rows.extend(proposal_blocks(
                    child,
                    f"{loc}.{key}" if loc else str(key),
                ))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(proposal_blocks(child,f"{loc}[{idx}]"))
    return rows

def source_info(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(path),"exec")
    return source,tree

def source_frontier_hits(path:pathlib.Path):
    source,tree=source_info(path)
    rows=[]
    for token in FRONTIER_TOKENS:
        if token not in source:
            continue
        for idx,line in enumerate(source.splitlines(),1):
            if token in line:
                rows.append({
                    "token":token,
                    "line":idx,
                    "text":line.strip()[:6000],
                })
    return {
        "path":str(path),
        "sha256":sha(path),
        "hits":rows,
    }

def searchnode_contract():
    source,tree=source_info(EXECUTOR)
    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""
    hits=[
        node for node in ast.walk(tree)
        if isinstance(node,ast.ClassDef) and node.name=="SearchNode"
    ]
    if len(hits)!=1:
        raise RuntimeError(f"SearchNode class count={len(hits)}")
    node=hits[0]
    fields=[]
    for child in node.body:
        if isinstance(child,ast.AnnAssign):
            fields.append({
                "name":ast.unparse(child.target),
                "annotation":ast.unparse(child.annotation),
                "default":None if child.value is None else seg(child.value),
                "line":child.lineno,
            })
        elif isinstance(child,ast.Assign):
            for target in child.targets:
                if isinstance(target,ast.Name):
                    fields.append({
                        "name":target.id,
                        "annotation":None,
                        "default":seg(child.value),
                        "line":child.lineno,
                    })
    return {
        "path":str(EXECUTOR),
        "sha256":sha(EXECUTOR),
        "line":node.lineno,
        "end_line":node.end_lineno,
        "fields":fields,
        "text":seg(node)[:30000],
    }

def expand_contract():
    source,tree=source_info(EXECUTOR)
    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""
    funcs=[
        node for node in ast.walk(tree)
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="expand"
        and "maximum_on_demand_proposals" in seg(node)
    ]
    if len(funcs)!=1:
        raise RuntimeError(f"expand function count={len(funcs)}")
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
        if text and any(token in text for token in (
            "candidates.sort",
            "proposal_limit",
            "candidates = candidates[:proposal_limit]",
            "packing_provider.evaluate",
            "decision.feasible",
            "node.children",
            "node.expanded = True",
        )):
            rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:16000],
            })
    rows.sort(key=lambda r:(r["line"],r["kind"] or "",r["text"]))
    return {
        "line":fn.lineno,
        "end_line":fn.end_lineno,
        "rows":rows,
        "full_text":seg(fn)[:40000],
    }

def snapshot_contract():
    source,tree=source_info(SNAPSHOT)
    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""
    funcs=[]
    for node in tree.body:
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            text=seg(node)
            if any(token in text for token in (
                "SearchNode(",
                '"nodes"',
                "'nodes'",
                "restore_tree",
                "snapshot",
            )):
                funcs.append({
                    "name":node.name,
                    "line":node.lineno,
                    "end_line":node.end_lineno,
                    "text":text[:30000],
                })
    top_bindings=[]
    for idx,line in enumerate(source.splitlines(),1):
        low=line.lower()
        if any(token in low for token in (
            "provider_id",
            "geometry_fingerprint",
            "search_workplan_sha256",
            "checkpoint_sha256",
        )):
            top_bindings.append({
                "line":idx,
                "text":line.strip()[:6000],
            })
    return {
        "path":str(SNAPSHOT),
        "sha256":sha(SNAPSHOT),
        "functions":funcs,
        "binding_lines":top_bindings,
        "frontier_token_hits":[
            token for token in FRONTIER_TOKENS if token in source
        ],
    }

def retry_contract():
    source,tree=source_info(SEARCH)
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
        "frontier_token_hits":[
            token for token in FRONTIER_TOKENS if token in source
        ],
    }

def persistent_query_contract():
    source,tree=source_info(PERSISTENT_CACHE)
    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""
    funcs=[]
    for node in ast.walk(tree):
        if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        text=seg(node)
        if node.name in ("_query_identity","_rebind","evaluate","_record"):
            funcs.append({
                "name":node.name,
                "line":node.lineno,
                "end_line":node.end_lineno,
                "text":text[:26000],
            })
    return {
        "path":str(PERSISTENT_CACHE),
        "sha256":sha(PERSISTENT_CACHE),
        "functions":funcs,
    }

def large_policy_arrays(value:Any,loc=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            child_loc=f"{loc}.{key}" if loc else str(key)
            low=key.lower()
            if (
                any(token in low for token in ("policy","probabil","logit"))
                and isinstance(child,list)
                and len(child)>8
            ):
                rows.append({
                    "location":child_loc,
                    "length":len(child),
                    "nested":bool(child and isinstance(child[0],list)),
                })
            if isinstance(child,(dict,list)):
                rows.extend(large_policy_arrays(child,child_loc))
    elif isinstance(value,list):
        for idx,child in enumerate(value[:200]):
            if isinstance(child,(dict,list)):
                rows.extend(large_policy_arrays(child,f"{loc}[{idx}]"))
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

pre=load(PRESTATE)
post=load(POSTAUDIT)
r17=load(R17_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if r17.get("classification") != \
   "PROVIDER_CAN_PASS_BUT_R10_SELECTED_STATES_HAVE_ZERO_EXACT_FEASIBLE_POLICY_PACKING_ALIGNMENT_OR_STATE_LOCAL_EXHAUSTION":
    raise RuntimeError("R17 classification differs")

for key in (
    "persistent_provider_has_global_feasible_decisions",
    "persistent_provider_has_real_pass_reason",
    "all_selected_exact_states_zero_known_feasible",
    "dynamic_packing_sample_encoder_found",
    "proposal_action_mask_is_not_exact_on_demand_provider",
    "r16_all_80_wave_proposals_rejected",
    "terminal_and_exactly_once_invariants_preserved",
    "formal_runner_migration_still_required",
):
    if (r17.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"R17 prerequisite false: {key}")

for path,expected,label in (
    (SEARCH,EXPECTED_SEARCH_SHA,"search"),
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

# Exact R10 wave/internal evidence.
wave_path=pathlib.Path(
    post["continuation"]["document"]["wave_artifact"]["cache_path"]
).resolve()
wave_doc=load(wave_path)
internal_path=pathlib.Path(
    wave_doc["internal_node_evidence_cache_path"]
).resolve()
internal_doc=load(internal_path)
blocks=proposal_blocks(internal_doc)
if len(blocks)!=10:
    raise RuntimeError(f"internal evidence block count={len(blocks)}")

all_roots=set(pre["roots"])
if len(all_roots)!=10:
    raise RuntimeError("root inventory differs")

blocks_by_root={}
for block in blocks:
    root=str(block.get("root_id"))
    if root not in all_roots:
        raise RuntimeError(f"unknown root in internal evidence: {root}")
    if root in blocks_by_root:
        raise RuntimeError(f"duplicate block for root: {root}")
    blocks_by_root[root]=block
if set(blocks_by_root)!=all_roots:
    raise RuntimeError("internal evidence root inventory differs")

# Exact wave3 snapshots / selected node mapping.
tree_results=post.get("tree_results") or {}
if len(tree_results)!=10:
    raise RuntimeError("R10 tree result count differs")

wave2_nodes={}
wave3_nodes={}
selected_nodes={}
for root in sorted(all_roots):
    before_doc=load(pathlib.Path(pre["roots"][root]["path"]).resolve())
    after_doc=load(pathlib.Path(tree_results[root]["path"]).resolve())
    wave2_nodes[root]=nodes_by_id(before_doc)
    wave3_nodes[root]=nodes_by_id(after_doc)
    node_id=str(blocks_by_root[root]["node_id"])
    before_node=wave2_nodes[root].get(node_id)
    after_node=wave3_nodes[root].get(node_id)
    if before_node is None or after_node is None:
        raise RuntimeError(
            f"selected node missing before/after: root={root} node={node_id}"
        )
    selected_nodes[root]={
        "node_id":node_id,
        "before":before_node,
        "after":after_node,
        "wave3_snapshot_path":tree_results[root]["path"],
        "wave3_snapshot_sha256":tree_results[root]["sha256"],
    }

# Hydration plan from exact R10 internal-node evidence.
hydration={}
total_rejected=0
for root,block in sorted(blocks_by_root.items()):
    rejected=[]
    non_rejected=[]
    for row in block["proposals"]:
        action=[int(row["position"]),str(row["amino_acid"])]
        if (
            bool(row.get("provider_evaluated",False))
            and row.get("feasible") is False
            and str(row.get("tree_outcome"))=="PROVIDER_REJECTED"
            and row.get("child_node_id") is None
        ):
            rejected.append({
                "action":action,
                "rank":int(row["rank"]),
                "provider_evidence_fingerprint":
                    row.get("provider_evidence_fingerprint"),
                "reason":row.get("decision_reason"),
                "evaluated_candidate_count":
                    row.get("evaluated_candidate_count"),
            })
        else:
            non_rejected.append({
                "action":action,
                "rank":int(row["rank"]),
                "provider_evaluated":row.get("provider_evaluated"),
                "feasible":row.get("feasible"),
                "tree_outcome":row.get("tree_outcome"),
                "child_node_id":row.get("child_node_id"),
            })
    if len(rejected)!=8 or non_rejected:
        raise RuntimeError(
            f"R10 exact rejection inventory differs for {root}: "
            f"rejected={len(rejected)} non_rejected={len(non_rejected)}"
        )
    total_rejected+=len(rejected)
    hydration[root]={
        "root_id":root,
        "node_id":selected_nodes[root]["node_id"],
        "sequence":selected_nodes[root]["after"].get("sequence"),
        "remaining_budget":
            selected_nodes[root]["after"].get("remaining_budget"),
        "wave3_snapshot_path":
            selected_nodes[root]["wave3_snapshot_path"],
        "wave3_snapshot_sha256":
            selected_nodes[root]["wave3_snapshot_sha256"],
        "maximum_proposals":block.get("maximum_proposals"),
        "maximum_branching":block.get("maximum_branching"),
        "rejected_actions":rejected,
        "rejected_action_count":len(rejected),
    }

if total_rejected!=80:
    raise RuntimeError(f"total rejected hydration count={total_rejected}")

# Current source contracts.
node_contract=searchnode_contract()
expand=expand_contract()
snapshot=snapshot_contract()
retry=retry_contract()
persistent=persistent_query_contract()

all_source_frontier_hits={
    "executor":source_frontier_hits(EXECUTOR),
    "snapshot":source_frontier_hits(SNAPSHOT),
    "search":source_frontier_hits(SEARCH),
}
frontier_memory_present=any(
    value["hits"] for value in all_source_frontier_hits.values()
)

field_names={field["name"] for field in node_contract["fields"]}
searchnode_frontier_field_present=any(
    token in name.lower()
    for name in field_names
    for token in (
        "rejected","frontier","proposal_cursor","proposal_offset",
        "attempted_action","evaluated_action",
    )
)
snapshot_frontier_field_present=bool(snapshot["frontier_token_hits"])
retry_frontier_field_present=bool(retry["frontier_token_hits"])

executor_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
truncate_before_provider=(
    "candidates = candidates[:proposal_limit]" in executor_source
    and "self.packing_provider.evaluate" in executor_source
    and executor_source.index("candidates = candidates[:proposal_limit]")
        < executor_source.index("self.packing_provider.evaluate")
)
node_expanded_after_frontier=(
    "node.expanded = True" in executor_source
    and executor_source.index("node.expanded = True")
        > executor_source.index("candidates = candidates[:proposal_limit]")
)

# Persisted rank9+ availability audit.
artifact_paths={
    wave_path,
    internal_path,
}
for root,row in tree_results.items():
    artifact_paths.add(pathlib.Path(row["path"]).resolve())

large_policy_records=[]
for path in sorted(artifact_paths):
    try:
        doc=load(path)
    except Exception:
        continue
    for row in large_policy_arrays(doc):
        large_policy_records.append({
            "artifact_path":str(path),
            "artifact_sha256":sha(path),
            **row,
        })

internal_policy_only_topk=all(
    len(block["proposals"])==int(block["maximum_proposals"])==8
    for block in blocks
)
rank9_plus_policy_order_persisted=bool(large_policy_records)
rank9_plus_not_recoverable_from_current_artifacts=(
    internal_policy_only_topk
    and not rank9_plus_policy_order_persisted
)

# Snapshot binding audit for safe mutable search metadata.
snapshot_text=SNAPSHOT.read_text(encoding="utf-8",errors="ignore")
snapshot_has_workplan_binding=(
    "search_workplan_sha256" in snapshot_text
)
snapshot_has_checkpoint_binding=(
    "checkpoint_sha256" in snapshot_text
)
snapshot_has_provider_id_binding=(
    "provider_id" in snapshot_text
)
snapshot_has_geometry_binding=(
    "geometry_fingerprint" in snapshot_text
)

# Persistent physical query identity semantics.
persistent_blob="\n".join(
    row["text"] for row in persistent["functions"]
)
query_identity_mentions=sorted(set(re.findall(
    r'["\']([A-Za-z_][A-Za-z0-9_]*)["\']\s*:',
    persistent_blob,
)))
persistent_reuse_across_paths_comment=(
    "identical physical query can be reused across paths/runs"
    in persistent_blob
)
persistent_query_uses_sequence=(
    "current_sequence" in persistent_blob
)
persistent_query_uses_position=(
    "position" in persistent_blob
)
persistent_query_uses_target_aa=(
    "target_amino_acid" in persistent_blob
)
persistent_query_uses_geometry=(
    "geometry_fingerprint" in persistent_blob
)
persistent_query_uses_provider=(
    "provider_id" in persistent_blob
)

# Evidence collection itself is a sufficient source for backfill.
internal_evidence_backfill_exact=all(
    row["rejected_action_count"]==8
    and row["sequence"] is not None
    for row in hydration.values()
)

# Formal runner remains frozen.
canary_flags=runner_flags(CURRENT_WRAPPER)
formal_flags=runner_flags(FORMAL_RUNNER)
formal_missing=[
    key for key,value in canary_flags.items()
    if value is True and formal_flags.get(key) is not True
]

# Patch scope proposal (no files are modified here).
required_source_changes=[
    {
        "path":"src/foldbindrl/mcts/packing_puct_executor.py",
        "responsibilities":[
            "persist node-local exact provider-rejected action identities",
            "exclude previously rejected actions before proposal_limit truncation",
            "derive packing_frontier_exhausted only when no unseen policy-positive candidate remains",
            "keep node_id independent from mutable frontier-search metadata",
        ],
    },
    {
        "path":"src/foldbindrl/mcts/packing_puct_tree_snapshot.py",
        "responsibilities":[
            "serialize/restore rejected-action frontier state",
            "bind frontier state to existing tree provenance and provider/geometry identity or add missing binding",
            "support explicit backward-compatible default for historical snapshots",
        ],
    },
    {
        "path":"src/foldbindrl/mcts/resumable_search_wave.py",
        "responsibilities":[
            "do not reopen a childless node once packing_frontier_exhausted is proven",
            "otherwise preserve once-per-wave childless retry while allowing next unseen proposal tranche",
        ],
    },
]
if not snapshot_has_provider_id_binding or not snapshot_has_geometry_binding:
    required_source_changes[1]["responsibilities"].append(
        "add provider_id/static_geometry_fingerprint binding for persisted frontier validity"
    )

migration_required=(
    internal_evidence_backfill_exact
    and not frontier_memory_present
)
migration_scope={
    "required":migration_required,
    "source_wave_index":3,
    "input_internal_node_evidence_path":str(internal_path),
    "input_internal_node_evidence_sha256":sha(internal_path),
    "node_count":len(hydration),
    "rejected_action_count":total_rejected,
    "strategy":[
        "read immutable R10 internal-node evidence",
        "attach each root block's 8 provider-rejected (position, amino_acid) actions to the exact selected node_id",
        "emit new content-addressed wave3 tree snapshots without changing visits/Q/value_sum/children/mutation history",
        "preserve old wave3 snapshots immutable",
        "update only canary continuation source manifest to the migrated snapshots before any new GPU search",
    ],
}

if (
    rank9_plus_not_recoverable_from_current_artifacts
    and not frontier_memory_present
    and truncate_before_provider
    and node_expanded_after_frontier
    and internal_evidence_backfill_exact
):
    classification=(
        "NONREPEATING_PROVIDER_REJECTION_FRONTIER_STATE_REQUIRED_"
        "RANK9_PLUS_NOT_PERSISTED_R10_REJECTIONS_BACKFILLABLE"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R19_PATCH_NONREPEATING_PACKING_FRONTIER_"
        "SNAPSHOT_STATE_AND_BUILD_WAVE3_BACKFILL_CANARY"
    )
elif frontier_memory_present:
    classification=(
        "FRONTIER_MEMORY_ALREADY_PRESENT_REQUIRES_BEHAVIORAL_AUDIT"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R19_AUDIT_EXISTING_FRONTIER_MEMORY_BEHAVIOR"
    )
else:
    classification=(
        "FRONTIER_PATCH_SCOPE_REQUIRES_ADDITIONAL_ARTIFACT_OR_BINDING_AUDIT"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R19_RESOLVE_FRONTIER_BINDING_OR_POLICY_ARTIFACT"
    )

report={
    "contract":"r46-r14-r4-r3-r3-r6-r18-nonrepeating-frontier-patch-scope-v1",
    "audit_mode":"READ_ONLY_FRONTIER_STATE_ARTIFACT_RECOVERABILITY_SNAPSHOT_BINDING_AND_BACKFILL_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "r17_provider_can_pass":
            (r17.get("checks") or {}).get(
                "persistent_provider_has_global_feasible_decisions"
            ) is True,
        "r17_selected_exact_states_zero_known_feasible":
            (r17.get("checks") or {}).get(
                "all_selected_exact_states_zero_known_feasible"
            ) is True,
        "r17_proposal_mask_not_exact_provider":
            (r17.get("checks") or {}).get(
                "proposal_action_mask_is_not_exact_on_demand_provider"
            ) is True,
        "internal_node_evidence_block_count_10":
            len(blocks)==10,
        "r10_rejected_action_count_exact_80":
            total_rejected==80,
        "r10_rejections_backfillable_to_exact_selected_nodes":
            internal_evidence_backfill_exact,
        "searchnode_frontier_memory_field_absent":
            not searchnode_frontier_field_present,
        "snapshot_frontier_memory_field_absent":
            not snapshot_frontier_field_present,
        "retry_frontier_memory_field_absent":
            not retry_frontier_field_present,
        "frontier_memory_absent_project_contract":
            not frontier_memory_present,
        "policy_candidates_truncated_before_provider":
            truncate_before_provider,
        "node_marked_expanded_after_bounded_frontier":
            node_expanded_after_frontier,
        "internal_evidence_stores_only_top8":
            internal_policy_only_topk,
        "rank9_plus_policy_order_not_persisted":
            rank9_plus_not_recoverable_from_current_artifacts,
        "snapshot_workplan_binding_present":
            snapshot_has_workplan_binding,
        "snapshot_checkpoint_binding_present":
            snapshot_has_checkpoint_binding,
        "snapshot_provider_id_binding_present":
            snapshot_has_provider_id_binding,
        "snapshot_geometry_binding_present":
            snapshot_has_geometry_binding,
        "persistent_query_reuses_identical_physical_queries":
            persistent_reuse_across_paths_comment,
        "persistent_query_uses_sequence":
            persistent_query_uses_sequence,
        "persistent_query_uses_position":
            persistent_query_uses_position,
        "persistent_query_uses_target_amino_acid":
            persistent_query_uses_target_aa,
        "persistent_query_uses_geometry":
            persistent_query_uses_geometry,
        "persistent_query_uses_provider":
            persistent_query_uses_provider,
        "wave3_frontier_backfill_required":
            migration_required,
        "terminal_and_exactly_once_invariants_preserved":
            (r17.get("checks") or {}).get(
                "terminal_and_exactly_once_invariants_preserved"
            ) is True,
        "formal_runner_migration_still_required":
            bool(formal_missing),
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "wave_artifact":{
        "path":str(wave_path),
        "sha256":sha(wave_path),
    },
    "internal_node_evidence":{
        "path":str(internal_path),
        "sha256":sha(internal_path),
        "contract":internal_doc.get("contract"),
        "block_count":len(blocks),
    },
    "hydration_plan_by_root":hydration,
    "searchnode_contract":node_contract,
    "expand_contract":expand,
    "snapshot_contract":snapshot,
    "retry_contract":retry,
    "persistent_query_contract":persistent,
    "frontier_source_hits":all_source_frontier_hits,
    "policy_artifact_audit":{
        "artifacts_checked":[str(path) for path in sorted(artifact_paths)],
        "large_policy_records":large_policy_records,
        "rank9_plus_order_persisted":
            rank9_plus_policy_order_persisted,
    },
    "snapshot_binding":{
        "search_workplan_sha256":
            snapshot_has_workplan_binding,
        "checkpoint_sha256":
            snapshot_has_checkpoint_binding,
        "provider_id":
            snapshot_has_provider_id_binding,
        "geometry_fingerprint":
            snapshot_has_geometry_binding,
    },
    "persistent_query_identity_key_candidates":
        query_identity_mentions,
    "required_source_changes":required_source_changes,
    "wave3_backfill_migration":migration_scope,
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
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

ie=d["internal_node_evidence"]
print("INTERNAL_NODE_EVIDENCE="+ie["path"])
print("INTERNAL_NODE_EVIDENCE_SHA256="+ie["sha256"])
print("INTERNAL_NODE_EVIDENCE_BLOCK_COUNT="+str(ie["block_count"]))

pa=d["policy_artifact_audit"]
print("POLICY_ARTIFACT_COUNT="+str(len(pa["artifacts_checked"])))
print("LARGE_POLICY_RECORD_COUNT="+str(len(pa["large_policy_records"])))
print("RANK9_PLUS_ORDER_PERSISTED="+str(bool(pa["rank9_plus_order_persisted"])).lower())

sb=d["snapshot_binding"]
print("SNAPSHOT_BINDING="+json.dumps(sb,sort_keys=True))
print("PERSISTENT_QUERY_IDENTITY_KEYS="+json.dumps(d["persistent_query_identity_key_candidates"]))
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))

for root,row in sorted(d["hydration_plan_by_root"].items()):
    print(
        "FRONTIER_BACKFILL "
        f"root_id={root} node_id={row['node_id']} "
        f"remaining_budget={row['remaining_budget']} "
        f"rejected_actions={row['rejected_action_count']} "
        f"snapshot={row['wave3_snapshot_path']} "
        f"snapshot_sha={row['wave3_snapshot_sha256']}"
    )
    for rejected in row["rejected_actions"]:
        print(
            "REJECTED_ACTION "
            f"root_id={root} node_id={row['node_id']} "
            f"rank={rejected['rank']} "
            f"position={rejected['action'][0]} aa={rejected['action'][1]} "
            f"reason={rejected['reason']} "
            f"evidence_fp={rejected['provider_evidence_fingerprint']} "
            f"candidate_count={rejected['evaluated_candidate_count']}"
        )

sn=d["searchnode_contract"]
print(
    "SEARCHNODE_SOURCE "
    f"path={sn['path']} sha={sn['sha256']} "
    f"line={sn['line']} end_line={sn['end_line']}"
)
for field in sn["fields"]:
    print(
        "SEARCHNODE_FIELD "
        f"name={field['name']} annotation={field['annotation']} "
        f"default={field['default']} line={field['line']}"
    )

for label,contract in (
    ("EXECUTOR",d["frontier_source_hits"]["executor"]),
    ("SNAPSHOT",d["frontier_source_hits"]["snapshot"]),
    ("SEARCH",d["frontier_source_hits"]["search"]),
):
    for hit in contract["hits"]:
        print(
            f"{label}_FRONTIER_HIT token={hit['token']} "
            f"line={hit['line']} text={hit['text']}"
        )

ec=d["expand_contract"]
for row in ec["rows"]:
    print(
        "EXPAND_FRONTIER "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

sc=d["snapshot_contract"]
print(
    "SNAPSHOT_SOURCE "
    f"path={sc['path']} sha={sc['sha256']} "
    f"frontier_tokens={json.dumps(sc['frontier_token_hits'])}"
)
for row in sc["binding_lines"][:100]:
    print(
        "SNAPSHOT_BINDING_SOURCE "
        f"line={row['line']} text={row['text']}"
    )

rc=d["retry_contract"]
for row in rc["rows"]:
    print(
        "RETRY_SOURCE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:9000]}"
    )

pc=d["persistent_query_contract"]
for fn in pc["functions"]:
    print(
        "PERSISTENT_QUERY_SOURCE "
        f"name={fn['name']} line={fn['line']} end_line={fn['end_line']} "
        f"text={fn['text'].replace(chr(10),' ')[:12000]}"
    )

for idx,row in enumerate(d["required_source_changes"],1):
    print(
        "PATCH_SCOPE "
        f"index={idx} path={row['path']} "
        f"responsibilities={json.dumps(row['responsibilities'])}"
    )

m=d["wave3_backfill_migration"]
print(
    "BACKFILL_MIGRATION "
    f"required={str(bool(m['required'])).lower()} "
    f"source_wave={m['source_wave_index']} "
    f"node_count={m['node_count']} "
    f"rejected_action_count={m['rejected_action_count']} "
    f"input={m['input_internal_node_evidence_path']} "
    f"sha={m['input_internal_node_evidence_sha256']}"
)
for step in m["strategy"]:
    print("BACKFILL_STEP="+step)
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R18_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_FRONTIER_STATE_ARTIFACT_RECOVERABILITY_SNAPSHOT_BINDING_AND_BACKFILL_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |INTERNAL_NODE_EVIDENCE|INTERNAL_NODE_EVIDENCE_SHA256|INTERNAL_NODE_EVIDENCE_BLOCK_COUNT|POLICY_ARTIFACT_COUNT|LARGE_POLICY_RECORD_COUNT|RANK9_PLUS_ORDER_PERSISTED|SNAPSHOT_BINDING|PERSISTENT_QUERY_IDENTITY_KEYS|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|FRONTIER_BACKFILL |REJECTED_ACTION |SEARCHNODE_SOURCE |SEARCHNODE_FIELD |EXECUTOR_FRONTIER_HIT |SNAPSHOT_FRONTIER_HIT |SEARCH_FRONTIER_HIT |EXPAND_FRONTIER |SNAPSHOT_SOURCE |SNAPSHOT_BINDING_SOURCE |RETRY_SOURCE |PERSISTENT_QUERY_SOURCE |PATCH_SCOPE |BACKFILL_MIGRATION |BACKFILL_STEP)' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
