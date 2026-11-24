#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_dynamic_on_demand_packing_mask_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r2_dynamic_packing_mask.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r2_details.txt"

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

LATEST_R14="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R1_R4_reconstruct_production_legal_mask_*'
)"
LATEST_CHAIN="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_close_workplan_and_trace_dynamic_effective_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"

[ -n "${LATEST_R14:-}" ] && [ -d "$LATEST_R14" ] \
  || fail 2 "R46_R14_R4_R3_R2_R1_R4_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_CHAIN:-}" ] && [ -d "$LATEST_CHAIN" ] \
  || fail 2 "R46_R14_R4_R3_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"

R14_REPORT="$LATEST_R14/r46_r14_r4_r3_r2_r1_r4_production_legal_mask.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R14_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
         "$EXECUTOR" "$SNAPSHOT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R14_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
  "$EXECUTOR" "$SNAPSHOT" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys

P=pathlib.Path(sys.argv[1]).resolve()
R14_REPORT=pathlib.Path(sys.argv[2]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[4]).resolve()
EXECUTOR=pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[6]).resolve()
RUNNER=pathlib.Path(sys.argv[7]).resolve()

def obj(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def parents(tree):
    out={}
    for p in ast.walk(tree):
        for c in ast.iter_child_nodes(p):
            out[c]=p
    return out

def enc_fn(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enc_cls(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.ClassDef):
            return cur
    return None

def enc_ifs(node,pmap,source):
    rows=[]
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.If):
            rows.append({"line":cur.lineno,"test":src(source,cur.test)})
    return rows

def get_function(tree,name):
    return next(
        (n for n in ast.walk(tree)
         if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.name==name),
        None,
    )

def get_class(tree,name):
    return next(
        (n for n in ast.walk(tree) if isinstance(n,ast.ClassDef) and n.name==name),
        None,
    )

def call_name(node):
    if not isinstance(node,ast.Call):
        return ""
    try:
        return ast.unparse(node.func)
    except Exception:
        return ""

def assignments(fn,source,pmap,var):
    rows=[]
    for n in ast.walk(fn):
        if not isinstance(n,(ast.Assign,ast.AnnAssign)):
            continue
        targets=n.targets if isinstance(n,ast.Assign) else [n.target]
        for t in targets:
            if isinstance(t,ast.Name) and t.id==var:
                rows.append({
                    "line":n.lineno,
                    "value":None if n.value is None else src(source,n.value),
                    "statement":src(source,n),
                    "conditions":enc_ifs(n,pmap,source),
                })
    return sorted(rows,key=lambda x:x["line"])

def self_attr_assignments(cls,source,attr):
    rows=[]
    if cls is None:
        return rows
    for fn in cls.body:
        if not isinstance(fn,(ast.FunctionDef,ast.AsyncFunctionDef)):
            continue
        for n in ast.walk(fn):
            if not isinstance(n,(ast.Assign,ast.AnnAssign)):
                continue
            targets=n.targets if isinstance(n,ast.Assign) else [n.target]
            for t in targets:
                if src(source,t)==f"self.{attr}":
                    rows.append({
                        "function":fn.name,
                        "line":n.lineno,
                        "value":None if n.value is None else src(source,n.value),
                    })
    return rows

def project_files():
    rows=[]
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if root.exists():
            rows.extend(root.rglob("*.py"))
    return sorted(set(x.resolve() for x in rows))

def class_hits(names):
    rows=[]
    wanted=set(names)
    for path in project_files():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            if not any(f"class {name}" in source for name in wanted):
                continue
            tree=ast.parse(source)
        except Exception:
            continue
        for n in tree.body:
            if not isinstance(n,ast.ClassDef) or n.name not in wanted:
                continue
            methods=[]
            for child in n.body:
                if isinstance(child,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    methods.append({
                        "name":child.name,
                        "line":child.lineno,
                        "params":[a.arg for a in child.args.args],
                        "source":src(source,child)[:18000],
                    })
            rows.append({
                "class_name":n.name,
                "path":str(path),
                "line":n.lineno,
                "methods":methods,
            })
    return rows

r14=obj(R14_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)

if r14.get("classification") != \
   "PRODUCTION_RECONSTRUCTION_EFFECTIVE_MASK_DOES_NOT_MATCH_EXPECTED_DEAD_VS_WORKING_SPLIT":
    raise RuntimeError("unexpected R1_R4 classification")
if r14.get("checks",{}).get("current_10_roots_reconstructed_exact") is not True:
    raise RuntimeError("R1_R4 10-root reconstruction not exact")
if chain.get("checks",{}).get("dynamic_deadend_chain_proven") is not True:
    raise RuntimeError("dynamic dead-end chain not proven")

dead=set(r14.get("dead_root_ids") or [])
working=set(r14.get("working_root_ids") or [])
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError("root partition differs")

exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
exe_par=parents(exe_tree)
encode=get_function(exe_tree,"encode")
encoder_cls=get_class(exe_tree,"DynamicPackingSampleEncoder")
tree_cls=get_class(exe_tree,"PackingPUCTTree")
if encode is None or encoder_cls is None or tree_cls is None:
    raise RuntimeError("encoder/tree source not resolved")

packing_current=assignments(
    encode,exe_source,exe_par,"packing_features_current"
)
packing_mask=assignments(
    encode,exe_source,exe_par,"packing_mask"
)
proposal=assignments(
    encode,exe_source,exe_par,"proposal_action_mask"
)
effective=assignments(
    encode,exe_source,exe_par,"effective"
)

provider_calls=[]
for n in ast.walk(encode):
    if not isinstance(n,ast.Call):
        continue
    text=src(exe_source,n)
    low=text.lower()
    if any(token in low for token in (
        "packing_provider","provider.","on_demand","rotamer",
        ".propose(", ".pack(", "pack_context",
    )):
        provider_calls.append({
            "line":n.lineno,
            "name":call_name(n),
            "source":text[:10000],
            "conditions":enc_ifs(n,exe_par,exe_source),
        })

packing_branches=[]
for n in ast.walk(encode):
    if not isinstance(n,ast.If):
        continue
    test=src(exe_source,n.test)
    if re.search(r"(packing|provider|rotamer|proposal|current|effective)",test,re.I):
        packing_branches.append({
            "line":n.lineno,
            "test":test,
            "body":"\n".join(src(exe_source,x) for x in n.body[:12])[:16000],
            "else":"\n".join(src(exe_source,x) for x in n.orelse[:12])[:16000],
        })

# Self attributes referenced in provider calls and packing-mask assignments.
relevant_text="\n".join(
    [x["value"] or "" for x in packing_current+packing_mask+proposal+effective]
    + [x["source"] for x in provider_calls]
)
attrs=sorted(set(re.findall(r"\bself\.([A-Za-z_][A-Za-z0-9_]*)",relevant_text)))
attr_rows={a:self_attr_assignments(encoder_cls,exe_source,a) for a in attrs}

provider_classes=class_hits((
    "BBDepOnDemandPackingProvider",
    "OnDemandRotamerPackingConfig",
    "OnDemandRotamerPackingProvider",
    "OnDemandPackingProvider",
))

# Restore-tree constructor wiring.
snap_source=SNAPSHOT.read_text(encoding="utf-8",errors="ignore")
snap_tree=ast.parse(snap_source)
restore=get_function(snap_tree,"restore_tree")
restore_calls=[]
if restore is not None:
    for n in ast.walk(restore):
        if not isinstance(n,ast.Call):
            continue
        name=call_name(n).split(".")[-1]
        if name in {"PackingPUCTTree","DynamicPackingSampleEncoder"}:
            restore_calls.append({
                "line":n.lineno,
                "name":name,
                "keywords":{
                    kw.arg:src(snap_source,kw.value)
                    for kw in n.keywords if kw.arg is not None
                },
                "call":src(snap_source,n)[:16000],
            })

# Runner only read, never executed.
run_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
run_tree=ast.parse(run_source)
run_par=parents(run_tree)
provider_assign=[]
resolver_assign=[]
restore_invocations=[]
for n in ast.walk(run_tree):
    if isinstance(n,(ast.Assign,ast.AnnAssign)):
        targets=n.targets if isinstance(n,ast.Assign) else [n.target]
        value=None if n.value is None else src(run_source,n.value)
        for t in targets:
            target=src(run_source,t)
            low=target.lower()
            if "provider" in low:
                provider_assign.append({
                    "line":n.lineno,"target":target,"value":value
                })
            if "resolver" in low:
                resolver_assign.append({
                    "line":n.lineno,"target":target,"value":value
                })
    elif isinstance(n,ast.Call) and call_name(n).split(".")[-1]=="restore_tree":
        restore_invocations.append({
            "line":n.lineno,
            "keywords":{
                kw.arg:src(run_source,kw.value)
                for kw in n.keywords if kw.arg is not None
            },
        })

root_static={}
for root,row in sorted((r14.get("sample_inventory") or {}).items()):
    if root not in dead|working:
        continue
    root_static[root]={
        "group":"DEAD" if root in dead else "WORKING",
        "context_id":row.get("context_id"),
        "legal":row.get("legal_true_count"),
        "static_packing":row.get("packing_true_count"),
        "static_effective":row.get("effective_true_count"),
    }

dynamic_override=(
    bool(packing_mask)
    and any(
        (x["value"] or "").find("packing_mask")>=0
        for x in proposal
    )
)
provider_api=bool(provider_calls or provider_classes)
restore_wiring=any(
    "packing_provider" in (x.get("keywords") or {})
    for x in restore_calls
)
runner_wiring=bool(provider_assign and restore_invocations)

if dynamic_override and provider_api and restore_wiring and runner_wiring:
    classification=(
        "DYNAMIC_ON_DEMAND_PACKING_MASK_PRODUCER_PROVIDER_API_AND_RUNTIME_WIRING_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R1_REPLAY_EXACT_ON_DEMAND_PACKING_MASK_FOR_10_PERSISTED_ROOT_STATES"
    )
elif dynamic_override and provider_api:
    classification=(
        "DYNAMIC_PACKING_MASK_PRODUCER_AND_PROVIDER_API_RESOLVED_RUNTIME_WIRING_PARTIAL"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R1_TRACE_PROVIDER_RUNTIME_CONSTRUCTION_THEN_REPLAY"
    )
elif dynamic_override:
    classification=(
        "DYNAMIC_PACKING_MASK_OVERRIDE_PROVEN_PROVIDER_API_UNRESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R1_TRACE_EXACT_PACKING_PROVIDER_METHOD"
    )
else:
    classification="DYNAMIC_PACKING_MASK_OVERRIDE_NOT_FULLY_RESOLVED"
    next_action=(
        "R46_R14_R4_R3_R2_R2_R1_TRACE_ENCODE_PACKING_MASK_ASSIGNMENTS"
    )

checks={
    "static_sample_effective_positive_all_dead":
        all(root_static[x]["static_effective"]>0 for x in dead),
    "packing_features_current_assignment_found":bool(packing_current),
    "packing_mask_assignment_found":bool(packing_mask),
    "proposal_action_mask_assignment_found":bool(proposal),
    "effective_assignment_found":bool(effective),
    "dynamic_packing_branch_found":bool(packing_branches),
    "dynamic_override_proven":dynamic_override,
    "provider_call_or_class_resolved":provider_api,
    "restore_tree_packing_provider_wiring_resolved":restore_wiring,
    "runner_provider_wiring_resolved":runner_wiring,
    "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
}

print(json.dumps({
    "contract":"r46-r14-r4-r3-r2-r2-dynamic-packing-mask-source-v1",
    "audit_mode":"READ_ONLY_DYNAMIC_PACKING_MASK_SOURCE_AND_PROVIDER_API_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "executor_path":str(EXECUTOR),
    "executor_sha256":sha(EXECUTOR),
    "packing_features_current_assignments":packing_current,
    "packing_mask_assignments":packing_mask,
    "proposal_action_mask_assignments":proposal,
    "effective_assignments":effective,
    "provider_calls":provider_calls,
    "packing_branches":packing_branches,
    "relevant_self_attributes":attrs,
    "self_attribute_assignments":attr_rows,
    "provider_class_definitions":provider_classes,
    "restore_tree_constructor_calls":restore_calls,
    "runner_provider_assignments":provider_assign,
    "runner_resolver_assignments":resolver_assign,
    "runner_restore_calls":restore_invocations,
    "root_static_summary":root_static,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
},indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for k,v in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(k,str(bool(v)).lower()))
for row in d["packing_features_current_assignments"]:
    print("PACKING_CURRENT_ASSIGN line=%s value=%s"%(
        row["line"],str(row["value"]).replace("\n"," ")[:2200]
    ))
for row in d["packing_mask_assignments"]:
    print("PACKING_MASK_ASSIGN line=%s value=%s"%(
        row["line"],str(row["value"]).replace("\n"," ")[:2600]
    ))
for row in d["proposal_action_mask_assignments"]:
    print("PROPOSAL_MASK_ASSIGN line=%s value=%s"%(
        row["line"],str(row["value"]).replace("\n"," ")[:2600]
    ))
for row in d["provider_calls"][:20]:
    cond=" | ".join("%s:%s"%(x["line"],x["test"]) for x in row["conditions"])
    print("PROVIDER_CALL line=%s name=%s conditions=%s source=%s"%(
        row["line"],row["name"],cond,row["source"].replace("\n"," ")[:3200]
    ))
for row in d["packing_branches"][:20]:
    print("PACKING_BRANCH line=%s test=%s"%(
        row["line"],row["test"].replace("\n"," ")[:2600]
    ))
for name,rows in sorted(d["self_attribute_assignments"].items()):
    for row in rows[:8]:
        print("ENCODER_ATTR name=%s function=%s line=%s value=%s"%(
            name,row["function"],row["line"],str(row["value"]).replace("\n"," ")[:2200]
        ))
for row in d["runner_provider_assignments"][:12]:
    print("RUNNER_PROVIDER_ASSIGN line=%s target=%s value=%s"%(
        row["line"],row["target"],str(row["value"]).replace("\n"," ")[:3000]
    ))
for row in d["runner_resolver_assignments"][:12]:
    print("RUNNER_RESOLVER_ASSIGN line=%s target=%s value=%s"%(
        row["line"],row["target"],str(row["value"]).replace("\n"," ")[:3000]
    ))
for row in d["restore_tree_constructor_calls"][:12]:
    print("RESTORE_CONSTRUCTOR line=%s name=%s keywords=%s"%(
        row["line"],row["name"],json.dumps(row["keywords"],sort_keys=True)
    ))
for row in d["provider_class_definitions"][:8]:
    print("PROVIDER_CLASS name=%s path=%s line=%s"%(
        row["class_name"],row["path"],row["line"]
    ))
for root,row in sorted(d["root_static_summary"].items()):
    print("ROOT_STATIC group=%s root_id=%s context_id=%s legal=%s packing=%s effective=%s"%(
        row["group"],root,row["context_id"],row["legal"],row["static_packing"],row["static_effective"]
    ))
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R2_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_DYNAMIC_PACKING_MASK_SOURCE_AND_PROVIDER_API_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |PACKING_CURRENT_ASSIGN |PACKING_MASK_ASSIGN |PROPOSAL_MASK_ASSIGN |PROVIDER_CALL |PACKING_BRANCH |ENCODER_ATTR |RUNNER_PROVIDER_ASSIGN |RUNNER_RESOLVER_ASSIGN |RESTORE_CONSTRUCTOR |PROVIDER_CLASS |ROOT_STATIC )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    DYNAMIC_ON_DEMAND_PACKING_MASK_PRODUCER_PROVIDER_API_AND_RUNTIME_WIRING_RESOLVED)
      echo "R46_R14_DYNAMIC_PACKING_PROVIDER_READY=true"
      echo "NEXT=R46_R14_R4_R3_R2_R2_R1_REPLAY_EXACT_ON_DEMAND_PACKING_MASK_FOR_10_PERSISTED_ROOT_STATES"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_STATUS=PASS"
      ;;
    *)
      echo "R46_R14_DYNAMIC_PACKING_PROVIDER_READY=PARTIAL"
      echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_STATUS=PASS_TRACE_REQUIRED"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
