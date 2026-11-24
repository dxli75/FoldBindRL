#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R17"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_provider_controls_and_policy_alignment_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r17_provider_controls_alignment.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r17_details.txt"

PACKER="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
POSITIVE_CONTROL="$PROJECT/src/foldbindrl/mcts/on_demand_packing_positive_control.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
PERSISTENT_CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
CURRENT_WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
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
R15_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R15_discover_inference_evidence_and_decision_schema_*')"
R16_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R16_compare_dead_working_packing_frontier_*')"

[ -n "$R10_DIR" ] && [ -d "$R10_DIR" ] || fail 2 "R10_DIR_NOT_FOUND"
[ -n "$R15_DIR" ] && [ -d "$R15_DIR" ] || fail 2 "R15_DIR_NOT_FOUND"
[ -n "$R16_DIR" ] && [ -d "$R16_DIR" ] || fail 2 "R16_DIR_NOT_FOUND"

R10_PRESTATE="$R10_DIR/pre_execution_state.json"
R10_POSTAUDIT="$R10_DIR/post_execution_audit.json"
R15_REPORT="$R15_DIR/r46_r14_r4_r3_r3_r6_r15_schema_discovery.json"
R16_REPORT="$R16_DIR/r46_r14_r4_r3_r3_r6_r16_dead_working_frontier.json"

for f in "$R10_PRESTATE" "$R10_POSTAUDIT" "$R15_REPORT" "$R16_REPORT" \
         "$PACKER" "$POSITIVE_CONTROL" "$EXECUTOR" "$PERSISTENT_CACHE" \
         "$CURRENT_WRAPPER" "$FORMAL_RUNNER"; do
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
  "$PROJECT" "$R10_PRESTATE" "$R10_POSTAUDIT" "$R15_REPORT" "$R16_REPORT" \
  "$PACKER" "$POSITIVE_CONTROL" "$EXECUTOR" "$PERSISTENT_CACHE" \
  "$CURRENT_WRAPPER" "$FORMAL_RUNNER" "$DECISION_ROOT" \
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
R16_REPORT=pathlib.Path(sys.argv[5]).resolve()
PACKER=pathlib.Path(sys.argv[6]).resolve()
POSITIVE_CONTROL=pathlib.Path(sys.argv[7]).resolve()
EXECUTOR=pathlib.Path(sys.argv[8]).resolve()
PERSISTENT_CACHE=pathlib.Path(sys.argv[9]).resolve()
CURRENT_WRAPPER=pathlib.Path(sys.argv[10]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[11]).resolve()
DECISION_ROOT=pathlib.Path(sys.argv[12]).resolve()

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

PASS_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
REJECT_GEOM="REJECT_PROPOSED_ROTAMER_GEOMETRY"
REJECT_POS="REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS"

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

def hamming(a:str,b:str):
    if len(a)!=len(b):
        return None
    return sum(x!=y for x,y in zip(a,b))

def source_function(path:pathlib.Path, name:str, must_contain:tuple[str,...]=()):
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
        if not isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        if node.name!=name:
            continue
        text=seg(node)
        if all(token in text for token in must_contain):
            hits.append(node)
    return source,tree,seg,hits

def evaluate_trace():
    source,tree,seg,hits=source_function(
        PACKER,"evaluate",
        ("directional_ready",REJECT_GEOM,REJECT_POS,PASS_REASON),
    )
    if len(hits)!=1:
        raise RuntimeError(f"packer evaluate count={len(hits)}")
    fn=hits[0]
    rows=[]
    config_names=set()
    directional_assignments=[]
    for node in ast.walk(fn):
        text=""
        kind=None
        if isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
            text=seg(node); kind=type(node).__name__
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        elif isinstance(node,ast.Return):
            text=seg(node); kind="RETURN"
        if not text:
            continue
        if "self.config." in text:
            config_names.update(
                re.findall(r"self\.config\.([A-Za-z_][A-Za-z0-9_]*)",text)
            )
        if "directional_ready" in text and isinstance(
            node,(ast.Assign,ast.AnnAssign,ast.AugAssign)
        ):
            directional_assignments.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:20000],
            })
        if any(token in text for token in (
            "directional_ready",
            REJECT_GEOM,
            REJECT_POS,
            PASS_REASON,
            "self.config.",
            "proposed",
            "rotamer",
            "clash",
            "distance",
            "direction",
            "minimum_packed_positions",
        )):
            rows.append({
                "line":node.lineno,
                "kind":kind,
                "text":text[:20000],
            })
    rows.sort(key=lambda r:(r["line"],r["kind"] or "",r["text"]))
    directional_assignments.sort(key=lambda r:r["line"])
    return {
        "path":str(PACKER),
        "sha256":sha(PACKER),
        "line":fn.lineno,
        "end_line":fn.end_lineno,
        "config_names":sorted(config_names),
        "directional_assignments":directional_assignments,
        "rows":rows,
        "function_text":seg(fn),
    }

def config_trace(config_names:set[str]):
    rows=[]
    for path in list((P/"src"/"foldbindrl").rglob("*.py")) + \
                list((P/"configs").rglob("*")):
        if not path.is_file():
            continue
        if path.suffix.lower() not in (".py",".json",".yaml",".yml",".toml"):
            continue
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        matched=[name for name in config_names if name in text]
        if not matched:
            continue
        excerpts=[]
        lines=text.splitlines()
        for idx,line in enumerate(lines,1):
            if any(name in line for name in matched):
                excerpts.append({
                    "line":idx,
                    "text":line.strip()[:4000],
                })
        rows.append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "matched_names":matched,
            "excerpts":excerpts[:120],
        })
    return rows

def positive_control_trace():
    source=POSITIVE_CONTROL.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    compile(tree,str(POSITIVE_CONTROL),"exec")
    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""
    functions=[]
    for node in tree.body:
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            functions.append({
                "name":node.name,
                "line":node.lineno,
                "end_line":node.end_lineno,
                "text":seg(node)[:26000],
            })

    refs=[]
    token="build_known_packing_positive_controls"
    for path in (P/"src"/"foldbindrl").rglob("*.py"):
        if path.resolve()==POSITIVE_CONTROL:
            continue
        try:
            s=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if token not in s:
            continue
        for idx,line in enumerate(s.splitlines(),1):
            if token in line:
                refs.append({
                    "path":str(path.resolve()),
                    "line":idx,
                    "text":line.strip()[:6000],
                })

    # Existing diagnostic/result files referencing positive controls.
    artifacts=[]
    for base in (P/"outputs"/"diagnostics",P/"cache"):
        if not base.is_dir():
            continue
        for path in base.rglob("*.json"):
            try:
                if path.stat().st_size>20_000_000:
                    continue
                text=path.read_text(encoding="utf-8",errors="ignore")
            except Exception:
                continue
            low=text.lower()
            if (
                "positive_control" not in low
                and "positive-control" not in low
                and "known_packing_positive" not in low
            ):
                continue
            try:
                doc=json.loads(text)
            except Exception:
                doc=None
            artifacts.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "top_level_keys":
                    sorted(doc.keys()) if isinstance(doc,dict) else [],
                "snippet":text[:8000],
            })
            if len(artifacts)>=80:
                break
        if len(artifacts)>=80:
            break
    return {
        "path":str(POSITIVE_CONTROL),
        "sha256":sha(POSITIVE_CONTROL),
        "functions":functions,
        "references":refs,
        "existing_artifacts":artifacts,
    }

def encoder_alignment_trace():
    hits=[]
    for path in (P/"src"/"foldbindrl").rglob("*.py"):
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        for node in ast.walk(tree):
            if not isinstance(node,ast.ClassDef) or node.name!="DynamicPackingSampleEncoder":
                continue
            def seg(n):
                try:
                    return ast.get_source_segment(source,n) or ast.unparse(n)
                except Exception:
                    return ""
            methods=[]
            for child in node.body:
                if isinstance(child,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    text=seg(child)
                    if any(token in text for token in (
                        "proposal_action_mask",
                        "packing_features",
                        "effective",
                        "state_action",
                    )):
                        methods.append({
                            "name":child.name,
                            "line":child.lineno,
                            "end_line":child.end_lineno,
                            "text":text[:30000],
                        })
            hits.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "line":node.lineno,
                "end_line":node.end_lineno,
                "methods":methods,
            })
    return hits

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
r16=load(R16_REPORT)

if post.get("core_search_pass") is not True:
    raise RuntimeError("R10 core search did not pass")
if r15.get("classification") != \
   "DEAD_ROOT_PROVIDER_REJECTION_PROVEN_DIRECTLY_FROM_PACKING_EVIDENCE_FORMAL_MIGRATION_FROZEN":
    raise RuntimeError("R15 classification differs")
if r16.get("classification") != \
   "PACKING_GATE_REJECTION_BROAD_ACROSS_DEAD_AND_WORKING_ROOTS_STRICTNESS_AUDIT_REQUIRED":
    raise RuntimeError("R16 classification differs")

for key in (
    "dead_all_top_frontier_provider_rejected",
    "working_any_feasible_proposal",
    "working_any_child_created",
    "provider_discriminative_on_same_wave",
    "policy_candidates_truncated_before_provider",
    "node_marked_expanded_after_bounded_frontier",
    "persistent_rejected_action_memory_present",
    "terminal_and_exactly_once_invariants_preserved",
):
    expected = key not in (
        "working_any_feasible_proposal",
        "working_any_child_created",
        "provider_discriminative_on_same_wave",
        "persistent_rejected_action_memory_present",
    )
    if (r16.get("checks") or {}).get(key) is not expected:
        raise RuntimeError(
            f"R16 prerequisite differs: {key}="
            f"{(r16.get('checks') or {}).get(key)}"
        )

for path,expected,label in (
    (EXECUTOR,EXPECTED_EXECUTOR_SHA,"executor"),
    (CURRENT_WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_SHA,"formal"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

root_summary=r16.get("root_summary") or {}
if len(root_summary)!=10:
    raise RuntimeError("R16 root summary count differs")

# Exact selected state identity per R10 expansion.
selected_states={}
for root,row in root_summary.items():
    selected_states[root]={
        "group":row["group"],
        "context_id":str(row["context_id"]),
        "sequence":str(row["sequence"]),
        "selected_node_id":str(row["node_id"]),
        "selected_remaining_budget":int(row["selected_remaining_budget"]),
        "maximum_proposals":int(row["maximum_proposals"]),
        "maximum_branching":int(row["maximum_branching"]),
    }

# Full persistent decision inventory and global baseline.
all_decisions=[]
by_context_geometry=defaultdict(list)
by_exact_state=defaultdict(list)
global_reasons=Counter()
global_feasible=0
global_rejected=0
provider_ids=Counter()

if DECISION_ROOT.is_dir():
    for path in DECISION_ROOT.rglob("*.json"):
        try:
            doc=load(path)
        except Exception:
            continue
        q=doc.get("query_identity")
        if not isinstance(q,dict):
            continue
        rec={
            "path":str(path.resolve()),
            "sha256":sha(path),
            "query_key":doc.get("query_key"),
            "context_id":str(q.get("context_id")),
            "geometry_fingerprint":str(q.get("geometry_fingerprint")),
            "scaffold_id":str(q.get("scaffold_id")),
            "pose_id":str(q.get("pose_id")),
            "current_sequence":str(q.get("current_sequence")),
            "position":q.get("position"),
            "target_amino_acid":q.get("target_amino_acid"),
            "provider_id":str(q.get("provider_id",doc.get("provider_id"))),
            "feasible":bool(doc.get("feasible")),
            "reason":str(doc.get("reason")),
            "evaluated_candidate_count":
                int(doc.get("evaluated_candidate_count",0)),
            "packing_fingerprints":
                list(doc.get("packing_fingerprints") or []),
        }
        all_decisions.append(rec)
        provider_ids[rec["provider_id"]]+=1
        global_reasons[rec["reason"]]+=1
        if rec["feasible"]:
            global_feasible+=1
        else:
            global_rejected+=1
        by_context_geometry[
            (rec["context_id"],rec["geometry_fingerprint"])
        ].append(rec)
        by_exact_state[
            (rec["context_id"],rec["geometry_fingerprint"],rec["current_sequence"])
        ].append(rec)

# Resolve selected geometry from R16 exact evidence validation / decision cache.
# The persistent decision summary gives exact-state records when present.
state_geometry={}
for root,state in selected_states.items():
    candidates=[
        rec for rec in all_decisions
        if rec["context_id"]==state["context_id"]
        and rec["current_sequence"]==state["sequence"]
    ]
    geometries=sorted(set(rec["geometry_fingerprint"] for rec in candidates))
    if len(geometries)==1:
        state_geometry[root]=geometries[0]
    elif len(geometries)>1:
        raise RuntimeError(f"multiple geometry fingerprints for selected state {root}")
    else:
        # Fallback: use R10 internal-node proposal evidence fingerprint to
        # recover the provider evidence geometry identity.
        # R15 preserved exact evidence documents by dead roots only, so for a
        # generic root use same-context decisions if they are geometry-stable.
        context_geometries=sorted(set(
            rec["geometry_fingerprint"]
            for rec in all_decisions
            if rec["context_id"]==state["context_id"]
        ))
        if len(context_geometries)==1:
            state_geometry[root]=context_geometries[0]
        else:
            state_geometry[root]=None

# Compare selected state against all historical decisions in same context/geometry.
state_history={}
for root,state in selected_states.items():
    geometry=state_geometry[root]
    same_context_geometry=(
        [] if geometry is None
        else by_context_geometry.get((state["context_id"],geometry),[])
    )
    same_exact_state=(
        [] if geometry is None
        else by_exact_state.get(
            (state["context_id"],geometry,state["sequence"]),[]
        )
    )

    feasible_context=[
        rec for rec in same_context_geometry if rec["feasible"]
    ]
    feasible_exact=[
        rec for rec in same_exact_state if rec["feasible"]
    ]

    distances=[]
    for rec in feasible_context:
        d=hamming(state["sequence"],rec["current_sequence"])
        if d is not None:
            distances.append({
                "distance":d,
                "position":rec["position"],
                "target_amino_acid":rec["target_amino_acid"],
                "reason":rec["reason"],
                "sequence":rec["current_sequence"],
                "packing_fingerprint_count":
                    len(rec["packing_fingerprints"]),
                "path":rec["path"],
            })
    distances.sort(
        key=lambda r:(
            r["distance"],
            int(r["position"]) if isinstance(r["position"],int) else 10**9,
            str(r["target_amino_acid"]),
        )
    )

    state_history[root]={
        "group":state["group"],
        "context_id":state["context_id"],
        "geometry_fingerprint":geometry,
        "selected_sequence":state["sequence"],
        "selected_remaining_budget":state["selected_remaining_budget"],
        "same_context_geometry_decision_count":
            len(same_context_geometry),
        "same_context_geometry_feasible_count":
            len(feasible_context),
        "same_context_geometry_rejected_count":
            len(same_context_geometry)-len(feasible_context),
        "same_exact_state_decision_count":
            len(same_exact_state),
        "same_exact_state_feasible_count":
            len(feasible_exact),
        "same_exact_state_rejected_count":
            len(same_exact_state)-len(feasible_exact),
        "nearest_feasible_state_distance":
            None if not distances else distances[0]["distance"],
        "nearest_feasible_records":
            distances[:12],
        "context_reason_counts":
            dict(sorted(Counter(
                rec["reason"] for rec in same_context_geometry
            ).items())),
    }

all_selected_exact_states_zero_feasible=all(
    row["same_exact_state_feasible_count"]==0
    for row in state_history.values()
)
any_selected_context_has_historical_feasible=any(
    row["same_context_geometry_feasible_count"]>0
    for row in state_history.values()
)
all_selected_contexts_have_historical_feasible=all(
    row["same_context_geometry_feasible_count"]>0
    for row in state_history.values()
    if row["geometry_fingerprint"] is not None
)
known_global_passes=global_feasible>0 and global_reasons[PASS_REASON]>0

# Gate source and configuration.
evaluate=evaluate_trace()
config_rows=config_trace(set(evaluate["config_names"]))
positive=positive_control_trace()
encoder=encoder_alignment_trace()

# Infer whether proposal_action_mask is exact on-demand feasibility.
encoder_blob="\n".join(
    method["text"]
    for hit in encoder
    for method in hit["methods"]
)
proposal_mask_calls_exact_provider=(
    "packing_provider.evaluate" in encoder_blob
    or "OnDemandPackingRequest.create" in encoder_blob
)
proposal_mask_mentions_packing_features=(
    "proposal_action_mask" in encoder_blob
    and "packing" in encoder_blob.lower()
)
proposal_mask_exactness="EXACT_ON_DEMAND_PROVIDER" if proposal_mask_calls_exact_provider \
    else "FEATURE_OR_STATIC_MASK_NOT_EXACT_PROVIDER"

# Existing positive-control artifact signal.
positive_artifact_pass=False
positive_artifact_fail=False
for artifact in positive["existing_artifacts"]:
    snippet=artifact["snippet"].lower()
    if (
        "positive" in snippet
        and any(token in snippet for token in (
            '"status":"pass"',
            '"status": "pass"',
            '"passed":true',
            '"passed": true',
            'positive_control_pass',
        ))
    ):
        positive_artifact_pass=True
    if (
        "positive" in snippet
        and any(token in snippet for token in (
            '"status":"fail"',
            '"status": "fail"',
            '"passed":false',
            '"passed": false',
            'positive_control_fail',
        ))
    ):
        positive_artifact_fail=True

positive_control_source_ready=(
    any(fn["name"]=="build_known_packing_positive_controls"
        for fn in positive["functions"])
)
positive_control_referenced=bool(positive["references"])

# Classify.
if not known_global_passes:
    classification=(
        "PROVIDER_HAS_NO_PERSISTED_FEASIBLE_DECISIONS_SYSTEMIC_GATE_OR_DATA_FAILURE"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R18_RUN_READ_ONLY_POSITIVE_CONTROL_PREFLIGHT_"
        "BEFORE_ANY_THRESHOLD_CHANGE"
    )
elif positive_artifact_fail:
    classification=(
        "PROVIDER_POSITIVE_CONTROL_FAILURE_PROVEN_DO_NOT_CHANGE_SEARCH_FRONTIER"
    )
    next_action=(
        "R46_R14_R4_R3_R3_R6_R18_AUDIT_PROVIDER_GEOMETRY_THRESHOLDS_AND_STATIC_INPUTS"
    )
elif (
    known_global_passes
    and all_selected_exact_states_zero_feasible
    and proposal_mask_exactness!="EXACT_ON_DEMAND_PROVIDER"
):
    if any_selected_context_has_historical_feasible:
        classification=(
            "PROVIDER_CAN_PASS_BUT_R10_SELECTED_STATES_HAVE_ZERO_EXACT_FEASIBLE_"
            "POLICY_PACKING_ALIGNMENT_OR_STATE_LOCAL_EXHAUSTION"
        )
        next_action=(
            "R46_R14_R4_R3_R3_R6_R18_AUDIT_EXACT_ACTION_SPACE_BEYOND_TOP8_"
            "AND_DESIGN_NONREPEATING_FRONTIER"
        )
    else:
        classification=(
            "PROVIDER_CAN_PASS_GLOBALLY_R10_SELECTED_CONTEXTS_HAVE_NO_KNOWN_FEASIBLE_"
            "STATE_LOCAL_GATE_EXHAUSTION_UNRESOLVED"
        )
        next_action=(
            "R46_R14_R4_R3_R3_R6_R18_AUDIT_SELECTED_CONTEXT_ACTION_SPACE_COMPLETENESS"
        )
else:
    classification=(
        "PROVIDER_GATE_AND_POLICY_ALIGNMENT_REQUIRE_FOCUSED_FOLLOWUP"
    )
    next_action="R46_R14_R4_R3_R3_R6_R18_RESOLVE_PROVIDER_CONTROL_AND_ACTION_SPACE"

formal_missing=(r16.get("formal_missing_canary_authority_features") or [])

report={
    "contract":"r46-r14-r4-r3-r3-r6-r17-provider-controls-policy-alignment-v1",
    "audit_mode":"READ_ONLY_PROVIDER_BASELINE_POSITIVE_CONTROL_GATE_CONFIG_AND_ENCODER_ALIGNMENT_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "r10_core_search_pass":post.get("core_search_pass") is True,
        "r16_all_80_wave_proposals_rejected":
            int((r16.get("dead_aggregate") or {}).get(
                "provider_rejected_count",0
            ))
            + int((r16.get("working_aggregate") or {}).get(
                "provider_rejected_count",0
            ))==80,
        "persistent_provider_has_global_feasible_decisions":
            global_feasible>0,
        "persistent_provider_has_real_pass_reason":
            global_reasons[PASS_REASON]>0,
        "all_selected_exact_states_zero_known_feasible":
            all_selected_exact_states_zero_feasible,
        "any_selected_context_geometry_has_historical_feasible":
            any_selected_context_has_historical_feasible,
        "all_resolved_selected_contexts_have_historical_feasible":
            all_selected_contexts_have_historical_feasible,
        "positive_control_builder_present":
            positive_control_source_ready,
        "positive_control_builder_referenced":
            positive_control_referenced,
        "existing_positive_control_pass_artifact_found":
            positive_artifact_pass,
        "existing_positive_control_fail_artifact_found":
            positive_artifact_fail,
        "gate_evaluate_source_found":True,
        "gate_config_names_found":bool(evaluate["config_names"]),
        "gate_config_source_or_config_hits_found":bool(config_rows),
        "dynamic_packing_sample_encoder_found":bool(encoder),
        "proposal_action_mask_calls_exact_provider":
            proposal_mask_calls_exact_provider,
        "proposal_action_mask_is_not_exact_on_demand_provider":
            not proposal_mask_calls_exact_provider,
        "terminal_and_exactly_once_invariants_preserved":
            (r16.get("checks") or {}).get(
                "terminal_and_exactly_once_invariants_preserved"
            ) is True,
        "formal_runner_migration_still_required":
            bool(formal_missing),
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "provider_decision_baseline":{
        "decision_count":len(all_decisions),
        "provider_ids":dict(provider_ids),
        "feasible_count":global_feasible,
        "rejected_count":global_rejected,
        "feasible_fraction":(
            None if not all_decisions
            else global_feasible/len(all_decisions)
        ),
        "reason_counts":dict(sorted(global_reasons.items())),
    },
    "selected_state_history":state_history,
    "packer_evaluate_trace":evaluate,
    "gate_config_hits":config_rows,
    "positive_control_trace":positive,
    "encoder_alignment_trace":encoder,
    "proposal_action_mask_exactness":proposal_mask_exactness,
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

b=d["provider_decision_baseline"]
print("GLOBAL_DECISION_COUNT="+str(b["decision_count"]))
print("GLOBAL_FEASIBLE_COUNT="+str(b["feasible_count"]))
print("GLOBAL_REJECTED_COUNT="+str(b["rejected_count"]))
print("GLOBAL_FEASIBLE_FRACTION="+str(b["feasible_fraction"]))
print("GLOBAL_REASON_COUNTS="+json.dumps(b["reason_counts"],sort_keys=True))
print("PROVIDER_IDS="+json.dumps(b["provider_ids"],sort_keys=True))
print("PROPOSAL_ACTION_MASK_EXACTNESS="+d["proposal_action_mask_exactness"])
print("FORMAL_MISSING_CANARY_AUTHORITY_FEATURES="+json.dumps(d["formal_missing_canary_authority_features"]))

for root,row in sorted(d["selected_state_history"].items()):
    print(
        "SELECTED_STATE_HISTORY "
        f"root_id={root} group={row['group']} "
        f"context={row['context_id']} geometry={row['geometry_fingerprint']} "
        f"same_context_decisions={row['same_context_geometry_decision_count']} "
        f"same_context_feasible={row['same_context_geometry_feasible_count']} "
        f"same_exact_decisions={row['same_exact_state_decision_count']} "
        f"same_exact_feasible={row['same_exact_state_feasible_count']} "
        f"nearest_feasible_distance={row['nearest_feasible_state_distance']} "
        f"reasons={json.dumps(row['context_reason_counts'],sort_keys=True)}"
    )
    for rec in row["nearest_feasible_records"]:
        print(
            "NEAREST_FEASIBLE_STATE "
            f"root_id={root} distance={rec['distance']} "
            f"position={rec['position']} aa={rec['target_amino_acid']} "
            f"reason={rec['reason']} packing_count={rec['packing_fingerprint_count']} "
            f"path={rec['path']}"
        )

ev=d["packer_evaluate_trace"]
print(
    "PACKER_EVALUATE "
    f"path={ev['path']} sha={ev['sha256']} "
    f"line={ev['line']} end_line={ev['end_line']} "
    f"config_names={json.dumps(ev['config_names'])}"
)
for row in ev["directional_assignments"]:
    print(
        "DIRECTIONAL_READY_SOURCE "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:10000]}"
    )
for row in ev["rows"][:180]:
    print(
        "PACKER_FLOW "
        f"line={row['line']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:10000]}"
    )

for row in d["gate_config_hits"][:80]:
    print(
        "GATE_CONFIG_SOURCE "
        f"path={row['path']} sha={row['sha256']} "
        f"matched={json.dumps(row['matched_names'])}"
    )
    for ex in row["excerpts"][:80]:
        print(
            "GATE_CONFIG_LINE "
            f"path={row['path']} line={ex['line']} text={ex['text']}"
        )

pc=d["positive_control_trace"]
print(
    "POSITIVE_CONTROL_SOURCE "
    f"path={pc['path']} sha={pc['sha256']} "
    f"references={len(pc['references'])} "
    f"artifacts={len(pc['existing_artifacts'])}"
)
for fn in pc["functions"]:
    print(
        "POSITIVE_CONTROL_FUNCTION "
        f"name={fn['name']} line={fn['line']} end_line={fn['end_line']}"
    )
for ref in pc["references"][:80]:
    print(
        "POSITIVE_CONTROL_REFERENCE "
        f"path={ref['path']} line={ref['line']} text={ref['text']}"
    )
for art in pc["existing_artifacts"][:40]:
    print(
        "POSITIVE_CONTROL_ARTIFACT "
        f"path={art['path']} sha={art['sha256']} "
        f"top_keys={json.dumps(art['top_level_keys'])}"
    )

for hit in d["encoder_alignment_trace"]:
    print(
        "ENCODER_ALIGNMENT "
        f"path={hit['path']} sha={hit['sha256']} "
        f"line={hit['line']} end_line={hit['end_line']}"
    )
    for method in hit["methods"]:
        print(
            "ENCODER_ALIGNMENT_METHOD "
            f"name={method['name']} line={method['line']} "
            f"text={method['text'].replace(chr(10),' ')[:14000]}"
        )
PY_SUMMARY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R17_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_PROVIDER_BASELINE_POSITIVE_CONTROL_GATE_CONFIG_AND_ENCODER_ALIGNMENT_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  grep -E \
'^(NEXT_ACTION|CHECK |GLOBAL_DECISION_COUNT|GLOBAL_FEASIBLE_COUNT|GLOBAL_REJECTED_COUNT|GLOBAL_FEASIBLE_FRACTION|GLOBAL_REASON_COUNTS|PROVIDER_IDS|PROPOSAL_ACTION_MASK_EXACTNESS|FORMAL_MISSING_CANARY_AUTHORITY_FEATURES|SELECTED_STATE_HISTORY |NEAREST_FEASIBLE_STATE |PACKER_EVALUATE |DIRECTIONAL_READY_SOURCE |PACKER_FLOW |GATE_CONFIG_SOURCE |GATE_CONFIG_LINE |POSITIVE_CONTROL_SOURCE |POSITIVE_CONTROL_FUNCTION |POSITIVE_CONTROL_REFERENCE |POSITIVE_CONTROL_ARTIFACT |ENCODER_ALIGNMENT |ENCODER_ALIGNMENT_METHOD )' \
    "$DETAILS" || true
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
