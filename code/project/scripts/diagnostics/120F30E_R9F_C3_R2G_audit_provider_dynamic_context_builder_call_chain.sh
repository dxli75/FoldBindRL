#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2G
#
# READ-ONLY static/runtime-source audit after R2F established that the exact
# provider `opportunity` matrix is neither exposed on policy-value samples nor
# persisted as a context-bound Lx20 matrix in current runtime artifacts/provider
# constructor state.
#
# Goal:
#   Resolve the exact call chain that constructs the dynamic sequence/context
#   object consumed inside BBDepOnDemandPackingProvider.evaluate(), especially
#   the provenance of:
#
#       order
#       legal_mask
#       opportunity
#       labels
#
# Method:
#   1) AST-parse BBDepOnDemandPackingProvider.evaluate().
#   2) Find assignments feeding `opportunity`, `legal_mask`, `labels`, `order`
#      and the dynamic-context variable(s) they derive from.
#   3) Resolve same-file method/helper definitions called by those assignments.
#   4) Search src/foldbindrl/** for matching builder definitions, calls, and
#      literal keys related to opportunity/context construction.
#   5) Emit focused source excerpts and a dependency graph.
#
# This stage DOES NOT:
#   - call provider.evaluate();
#   - change proposal_action_mask or packing_action_mask;
#   - call GPU/MCTS/terminal/training;
#   - modify src/**, checkpoint, registry, replay, ledger, Wave2, or cache.
#
# Output is diagnostic authority for the next narrowly-scoped runtime capture
# or acquisition prefilter stage.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R2F_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2F_dynamic_context_opportunity_provenance.json"

PROVIDER_SOURCE="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
RESOLVER_SOURCE="$PROJECT/src/foldbindrl/runtime/static_geometry_resolver.py"
MODEL_SOURCE="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
MASK_SOURCE="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
FEAS_SOURCE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2G_provider_dynamic_context_builder_call_chain.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2G_provider_dynamic_context_builder_call_chain.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2G_provider_dynamic_context_builder_call_chain.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2G_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2F_REPORT" ] || fail 120 "C3_R2F_REPORT_MISSING"
R2F_SHA="$(sha256sum "$R2F_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$R2F_REPORT" "$R2F_SHA" \
"$PROVIDER_SOURCE" "$RESOLVER_SOURCE" "$MODEL_SOURCE" "$MASK_SOURCE" \
"$FEAS_SOURCE" "$TRAINER" "$GEN3" "$REGISTRY" "$LEDGER" "$WAVE2" \
"$EXPECTED_MODEL_SHA" "$EXPECTED_MASK_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" \
"$EXPECTED_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

project=Path(sys.argv[1]).resolve()
r2f_path=Path(sys.argv[2]).resolve()
expected_r2f_sha=sys.argv[3]

provider_path=Path(sys.argv[4]).resolve()
resolver_path=Path(sys.argv[5]).resolve()
model_path=Path(sys.argv[6]).resolve()
mask_path=Path(sys.argv[7]).resolve()
feas_path=Path(sys.argv[8]).resolve()
trainer_path=Path(sys.argv[9]).resolve()
gen3_path=Path(sys.argv[10]).resolve()
registry_path=Path(sys.argv[11]).resolve()
ledger_path=Path(sys.argv[12]).resolve()
wave2_path=Path(sys.argv[13]).resolve()

expected_model=sys.argv[14]
expected_mask=sys.argv[15]
expected_feas=sys.argv[16]
expected_trainer=sys.argv[17]
expected_gen3=sys.argv[18]
expected_registry=sys.argv[19]
expected_ledger=sys.argv[20]
expected_wave2=sys.argv[21]

report_path=Path(sys.argv[22]).resolve()
details_path=Path(sys.argv[23]).resolve()

TARGET_VARS=("order","legal_mask","opportunity","labels")
TARGET_TERMS=(
    "opportunity",
    "interaction_opportunity",
    "legal_mask",
    "legal_action_mask",
    "labels",
    "residue_labels",
    "dynamic",
    "context",
    "sequence_context",
    "interaction_field",
)

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("R2F_REPORT",r2f_path,expected_r2f_sha),
    ("MODEL_SOURCE",model_path,expected_model),
    ("MASK_SOURCE",mask_path,expected_mask),
    ("FEAS_SOURCE",feas_path,expected_feas),
    ("TRAINER",trainer_path,expected_trainer),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

for label,path in (
    ("PROVIDER_SOURCE",provider_path),
    ("RESOLVER_SOURCE",resolver_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r2f=json.loads(r2f_path.read_text(encoding="utf-8"))
if r2f.get("status")!="PASS":
    raise SystemExit("R2F_NOT_PASS")
if r2f.get("classification") != (
    "NO_CONTEXT_BOUND_LX20_MATRIX_FOUND_IN_RUNTIME_ARTIFACTS_OR_PROVIDER_STATE"
):
    raise SystemExit("R2F_CLASSIFICATION_DIFFERS")
if r2f.get("provider_evaluate_called") is not False:
    raise SystemExit("R2F_PROVIDER_CALL_BOUNDARY_DIFFERS")

provider_text=provider_path.read_text(encoding="utf-8")
provider_lines=provider_text.splitlines()
provider_tree=ast.parse(provider_text)

# -------------------------------------------------------------------------
# 1. Locate the exact provider class and evaluate() containing NO_TARGET gate.
# -------------------------------------------------------------------------
provider_class=None
evaluate_node=None
for node in provider_tree.body:
    if isinstance(node,ast.ClassDef) and node.name=="BBDepOnDemandPackingProvider":
        provider_class=node
        break
if provider_class is None:
    raise SystemExit("BBDEP_PROVIDER_CLASS_NOT_FOUND")

class_methods={
    node.name:node
    for node in provider_class.body
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
}

for node in provider_class.body:
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)) and node.name=="evaluate":
        seg=ast.get_source_segment(provider_text,node) or ""
        if "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY" in seg:
            evaluate_node=node
            break
if evaluate_node is None:
    raise SystemExit("TARGET_EVALUATE_NOT_FOUND")

def source(node):
    return ast.get_source_segment(provider_text,node) or ""

def excerpt(start,end,pad=3):
    lo=max(1,start-pad)
    hi=min(len(provider_lines),end+pad)
    return [
        f"{i:05d}: {provider_lines[i-1]}"
        for i in range(lo,hi+1)
    ]

# -------------------------------------------------------------------------
# 2. Assignment provenance for target variables and their immediate RHS.
# -------------------------------------------------------------------------
assignments=[]
for node in ast.walk(evaluate_node):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue

    targets=[]
    if isinstance(node,ast.Assign):
        tnodes=node.targets
        value=node.value
    else:
        tnodes=[node.target]
        value=node.value

    for t in tnodes:
        if isinstance(t,ast.Name):
            targets.append(t.id)
        elif isinstance(t,(ast.Tuple,ast.List)):
            for e in t.elts:
                if isinstance(e,ast.Name):
                    targets.append(e.id)

    if not any(t in TARGET_VARS for t in targets):
        continue

    called=[]
    names=[]
    attrs=[]
    for sub in ast.walk(value):
        if isinstance(sub,ast.Call):
            if isinstance(sub.func,ast.Name):
                called.append(sub.func.id)
            elif isinstance(sub.func,ast.Attribute):
                parts=[]
                cur=sub.func
                while isinstance(cur,ast.Attribute):
                    parts.append(cur.attr)
                    cur=cur.value
                if isinstance(cur,ast.Name):
                    parts.append(cur.id)
                called.append(".".join(reversed(parts)))
        elif isinstance(sub,ast.Name):
            names.append(sub.id)
        elif isinstance(sub,ast.Attribute):
            attrs.append(sub.attr)

    assignments.append({
        "targets":targets,
        "line_start":node.lineno,
        "line_end":getattr(node,"end_lineno",node.lineno),
        "statement":source(node),
        "rhs_calls":sorted(set(called)),
        "rhs_names":sorted(set(names)),
        "rhs_attributes":sorted(set(attrs)),
        "excerpt":excerpt(node.lineno,getattr(node,"end_lineno",node.lineno),5),
    })

if not assignments:
    raise SystemExit("TARGET_ASSIGNMENTS_NOT_FOUND")

# -------------------------------------------------------------------------
# 3. Build same-file helper dependency closure from evaluate().
# -------------------------------------------------------------------------
def direct_calls(node):
    out=[]
    for sub in ast.walk(node):
        if not isinstance(sub,ast.Call):
            continue
        func=sub.func
        if isinstance(func,ast.Name):
            out.append(func.id)
        elif isinstance(func,ast.Attribute):
            if isinstance(func.value,ast.Name) and func.value.id=="self":
                out.append(func.attr)
            else:
                parts=[]
                cur=func
                while isinstance(cur,ast.Attribute):
                    parts.append(cur.attr)
                    cur=cur.value
                if isinstance(cur,ast.Name):
                    parts.append(cur.id)
                out.append(".".join(reversed(parts)))
    return sorted(set(out))

evaluate_calls=direct_calls(evaluate_node)

relevant_seed=set()
for row in assignments:
    for call in row["rhs_calls"]:
        relevant_seed.add(call.split(".")[-1])
    for name in row["rhs_names"]:
        if name in class_methods:
            relevant_seed.add(name)
for call in evaluate_calls:
    base=call.split(".")[-1]
    if base in class_methods:
        text=source(class_methods[base]).lower()
        if any(term in text for term in TARGET_TERMS):
            relevant_seed.add(base)

closure=[]
seen=set()
queue=deque(sorted(relevant_seed))
while queue:
    name=queue.popleft()
    if name in seen or name not in class_methods:
        continue
    seen.add(name)
    node=class_methods[name]
    text=source(node)
    calls=direct_calls(node)
    closure.append({
        "method":name,
        "line_start":node.lineno,
        "line_end":getattr(node,"end_lineno",node.lineno),
        "calls":calls,
        "contains_target_terms":[
            term for term in TARGET_TERMS if term in text
        ],
        "excerpt":excerpt(node.lineno,getattr(node,"end_lineno",node.lineno),2),
    })
    for call in calls:
        base=call.split(".")[-1]
        if base in class_methods and base not in seen:
            queue.append(base)

# -------------------------------------------------------------------------
# 4. Track variables that feed target assignments in evaluate().
# -------------------------------------------------------------------------
producer_by_name={}
for node in ast.walk(evaluate_node):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    value=node.value
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    names=[]
    for t in targets:
        if isinstance(t,ast.Name):
            names.append(t.id)
        elif isinstance(t,(ast.Tuple,ast.List)):
            names.extend(e.id for e in t.elts if isinstance(e,ast.Name))
    for name in names:
        producer_by_name.setdefault(name,[]).append(node)

dependency_names=set()
frontier=deque()
for row in assignments:
    for n in row["rhs_names"]:
        if n not in TARGET_VARS:
            frontier.append(n)

while frontier:
    name=frontier.popleft()
    if name in dependency_names:
        continue
    dependency_names.add(name)
    for node in producer_by_name.get(name,[]):
        for sub in ast.walk(node.value):
            if isinstance(sub,ast.Name) and sub.id not in dependency_names:
                frontier.append(sub.id)

dependency_assignments=[]
for name in sorted(dependency_names):
    for node in producer_by_name.get(name,[]):
        dependency_assignments.append({
            "variable":name,
            "line_start":node.lineno,
            "line_end":getattr(node,"end_lineno",node.lineno),
            "statement":source(node),
            "excerpt":excerpt(node.lineno,getattr(node,"end_lineno",node.lineno),4),
        })

# -------------------------------------------------------------------------
# 5. Project-wide static search for likely builders / literal keys.
# -------------------------------------------------------------------------
src_root=project/"src/foldbindrl"
if not src_root.is_dir():
    raise SystemExit("SRC_ROOT_MISSING")

search_terms=set(TARGET_TERMS)
search_terms.update(relevant_seed)
# Explicit literals/identifiers seen in target statements.
for row in assignments:
    search_terms.update(x for x in row["rhs_names"] if len(x)>=4)
    search_terms.update(x for x in row["rhs_attributes"] if len(x)>=4)

hits=[]
for path in sorted(src_root.rglob("*.py")):
    try:
        text=path.read_text(encoding="utf-8")
    except Exception:
        continue
    lines=text.splitlines()
    for i,line in enumerate(lines,1):
        low=line.lower()
        matched=sorted({
            term for term in search_terms
            if term and term.lower() in low
        })
        if not matched:
            continue
        # Keep focused, code-bearing hits only.
        if (
            "def " not in line
            and "class " not in line
            and "=" not in line
            and "(" not in line
            and "[" not in line
            and "{" not in line
        ):
            continue
        hits.append({
            "path":str(path.relative_to(project)),
            "line":i,
            "matched_terms":matched,
            "text":line.strip(),
        })

# Rank likely builder hits.
def hit_score(hit):
    text=hit["text"].lower()
    score=0
    if "def " in text:
        score+=50
    if "opportun" in text:
        score+=40
    if "dynamic" in text and "context" in text:
        score+=30
    if "interaction" in text:
        score+=15
    if "legal_mask" in text or "legal_action_mask" in text:
        score+=10
    if "labels" in text:
        score+=5
    if hit["path"]==str(provider_path.relative_to(project)):
        score+=20
    return -score,hit["path"],hit["line"]

hits=sorted(hits,key=hit_score)
focused_hits=hits[:220]

# -------------------------------------------------------------------------
# 6. Identify candidate builder symbols from evaluate dependency statements.
# -------------------------------------------------------------------------
candidate_symbols=set()
for row in assignments + dependency_assignments:
    stmt=row["statement"]
    try:
        parsed=ast.parse(stmt)
    except Exception:
        continue
    for sub in ast.walk(parsed):
        if isinstance(sub,ast.Call):
            if isinstance(sub.func,ast.Name):
                candidate_symbols.add(sub.func.id)
            elif isinstance(sub.func,ast.Attribute):
                candidate_symbols.add(sub.func.attr)

for row in closure:
    candidate_symbols.add(row["method"])

candidate_symbols=sorted(
    s for s in candidate_symbols
    if s not in {
        "float","bool","len","list","dict","tuple","str","int",
        "enumerate","range","sorted","any","all","sum",
    }
)

# Resolve definitions for candidate symbols across src.
definition_hits=[]
for path in sorted(src_root.rglob("*.py")):
    try:
        text=path.read_text(encoding="utf-8")
        tree=ast.parse(text)
    except Exception:
        continue
    for node in ast.walk(tree):
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef,ast.ClassDef)):
            if node.name in candidate_symbols:
                definition_hits.append({
                    "symbol":node.name,
                    "path":str(path.relative_to(project)),
                    "line_start":node.lineno,
                    "line_end":getattr(node,"end_lineno",node.lineno),
                    "kind":type(node).__name__,
                })

# -------------------------------------------------------------------------
# 7. Classification for next stage.
# -------------------------------------------------------------------------
# We are deliberately conservative: an exact builder is "resolved" only if
# target assignments reveal a same-file helper or a project definition that
# participates in the dependency closure. Otherwise next stage should perform
# a controlled in-memory runtime capture at the builder boundary.
resolved_symbols=sorted({
    row["method"] for row in closure
} | {
    hit["symbol"] for hit in definition_hits
})

has_dynamic_builder_signal=any(
    any(term in (row.get("statement","").lower()) for term in ("dynamic","context","opportunity"))
    for row in assignments + dependency_assignments
) or any(
    any(term in " ".join(hit["matched_terms"]).lower() for term in ("dynamic","context","opportunity"))
    for hit in focused_hits[:50]
)

if resolved_symbols and has_dynamic_builder_signal:
    classification=(
        "DYNAMIC_CONTEXT_BUILDER_CALL_CHAIN_STATICALLY_RESOLVED_"
        "CONTROLLED_RUNTIME_CAPTURE_CAN_TARGET_EXACT_BOUNDARY"
    )
    next_stage=(
        "120F30E_R9F_C3_R2H_CAPTURE_EXACT_DYNAMIC_OPPORTUNITY_IN_MEMORY_NO_PERSISTENT_WRITE"
    )
else:
    classification=(
        "STATIC_CALL_CHAIN_INCOMPLETE_"
        "CONTROLLED_TRACE_REQUIRED_TO_RESOLVE_DYNAMIC_CONTEXT_BUILDER"
    )
    next_stage=(
        "120F30E_R9F_C3_R2H_CONTROLLED_TRACE_DYNAMIC_CONTEXT_BUILDER_NO_PERSISTENT_WRITE"
    )

report={
    "stage":"120F30E_R9F_C3_R2G",
    "status":"PASS",
    "audit_mode":"READ_ONLY_STATIC_SOURCE_AND_AST",
    "classification":classification,
    "provider_source_sha256":sha(provider_path),
    "resolver_source_sha256":sha(resolver_path),
    "provider_class":"BBDepOnDemandPackingProvider",
    "evaluate_line_start":evaluate_node.lineno,
    "evaluate_line_end":getattr(evaluate_node,"end_lineno",evaluate_node.lineno),
    "target_variables":list(TARGET_VARS),
    "target_assignments":assignments,
    "evaluate_direct_calls":evaluate_calls,
    "same_file_helper_closure":closure,
    "dependency_variable_names":sorted(dependency_names),
    "dependency_assignments":dependency_assignments,
    "candidate_builder_symbols":candidate_symbols,
    "candidate_builder_definition_hits":definition_hits,
    "project_focused_search_hit_count":len(focused_hits),
    "project_focused_search_hits":focused_hits,
    "resolved_builder_symbols":resolved_symbols,
    "provider_evaluate_called":False,
    "architectural_boundary":{
        "proposal_action_mask":"ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask":"EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "runtime_capture_scope":"DIAGNOSTIC_IN_MEMORY_ONLY",
        "provider_truth_required_for_final_labels":True,
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "optimizer_step_called":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2G PROVIDER DYNAMIC-CONTEXT BUILDER CALL-CHAIN AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "TARGET ASSIGNMENTS",
    "-"*118,
    json.dumps(assignments,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "DEPENDENCY ASSIGNMENTS",
    "-"*118,
    json.dumps(dependency_assignments,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "SAME-FILE HELPER CLOSURE",
    "-"*118,
    json.dumps(closure,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "CANDIDATE BUILDER DEFINITIONS",
    "-"*118,
    json.dumps(definition_hits,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "FOCUSED PROJECT SEARCH HITS",
    "-"*118,
    json.dumps(focused_hits,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("PROVIDER_EVALUATE_LINE_RANGE="+json.dumps([evaluate_node.lineno,getattr(evaluate_node,"end_lineno",evaluate_node.lineno)]))
print("TARGET_ASSIGNMENT_COUNT="+str(len(assignments)))
print("DEPENDENCY_ASSIGNMENT_COUNT="+str(len(dependency_assignments)))
print("SAME_FILE_HELPER_COUNT="+str(len(closure)))
print("CANDIDATE_BUILDER_SYMBOLS="+json.dumps(candidate_symbols))
print("CANDIDATE_BUILDER_DEFINITION_COUNT="+str(len(definition_hits)))
print("RESOLVED_BUILDER_SYMBOLS="+json.dumps(resolved_symbols))
print("PROJECT_FOCUSED_SEARCH_HIT_COUNT="+str(len(focused_hits)))
print("PROVIDER_EVALUATE_CALLED=false")
print("PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED")
print("PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("POLICY_VALUE_INFERENCE_USED=false")
print("MCTS_USED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2G_PROVIDER_DYNAMIC_CONTEXT_BUILDER_CALL_CHAIN_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2G_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "PROVIDER_EVALUATE_LINE_START=$(getf evaluate_line_start)"
echo "PROVIDER_EVALUATE_LINE_END=$(getf evaluate_line_end)"
echo "TARGET_ASSIGNMENTS=$(getf target_assignments)"
echo "DEPENDENCY_ASSIGNMENTS=$(getf dependency_assignments)"
echo "CANDIDATE_BUILDER_SYMBOLS=$(getf candidate_builder_symbols)"
echo "CANDIDATE_BUILDER_DEFINITION_HITS=$(getf candidate_builder_definition_hits)"
echo "RESOLVED_BUILDER_SYMBOLS=$(getf resolved_builder_symbols)"
echo "SAME_FILE_HELPER_CLOSURE=$(getf same_file_helper_closure)"
echo "PROJECT_FOCUSED_SEARCH_HIT_COUNT=$(getf project_focused_search_hit_count)"
echo 'PROVIDER_EVALUATE_CALLED=false'
echo 'PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED'
echo 'PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
