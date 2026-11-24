#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_restore_binding_and_encoder_location_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r2_r2_r3_restore_encoder_binding.json"
DETAILS="$OUT/r46_r14_r4_r3_r2_r2_r3_details.txt"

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

LATEST_R222="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R2_replay_restored_root_encoder_*'
)"
LATEST_CHAIN="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R1_R2_close_workplan_and_trace_dynamic_effective_*'
)"
LATEST_RUNTIME="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*'
)"
LATEST_REPAIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1_patch_continuation_restore_binding_*'
)"
LATEST_PERSIST="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*'
)"

for pair in \
  "R222:$LATEST_R222" \
  "CHAIN:$LATEST_CHAIN" \
  "RUNTIME:$LATEST_RUNTIME" \
  "REPAIR:$LATEST_REPAIR" \
  "PERSIST:$LATEST_PERSIST"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_RUN_DIR_NOT_FOUND"
done

R222_REPORT="$LATEST_R222/r46_r14_r4_r3_r2_r2_r1_restored_root_encoder.json"
CHAIN_REPORT="$LATEST_CHAIN/r46_r14_r4_r3_r1_r2_dynamic_effective.json"
RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"

SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R222_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
         "$REPAIR_REPORT" "$PERSIST_REPORT" "$SNAPSHOT" \
         "$EXECUTOR" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R222_REPORT" "$CHAIN_REPORT" "$RUNTIME_REPORT" \
  "$REPAIR_REPORT" "$PERSIST_REPORT" "$SNAPSHOT" \
  "$EXECUTOR" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R222_REPORT=pathlib.Path(sys.argv[2]).resolve()
CHAIN_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[4]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[5]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[6]).resolve()
SNAPSHOT=pathlib.Path(sys.argv[7]).resolve()
EXECUTOR=pathlib.Path(sys.argv[8]).resolve()
RUNNER=pathlib.Path(sys.argv[9]).resolve()

HEX64=re.compile(r"^[0-9a-f]{64}$")

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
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

def enclosing_function(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
            return cur
    return None

def enclosing_class(node,pmap):
    cur=node
    while cur in pmap:
        cur=pmap[cur]
        if isinstance(cur,ast.ClassDef):
            return cur
    return None

def call_name(node):
    if not isinstance(node,ast.Call):
        return ""
    try:
        return ast.unparse(node.func)
    except Exception:
        return ""

def get_function(tree,name):
    return next(
        (
            n for n in ast.walk(tree)
            if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
            and n.name==name
        ),
        None,
    )

def get_class(tree,name):
    return next(
        (
            n for n in ast.walk(tree)
            if isinstance(n,ast.ClassDef) and n.name==name
        ),
        None,
    )

def scalar_paths(value:Any,prefix=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            path=f"{prefix}.{key}" if prefix else str(key)
            if isinstance(child,(str,int,float,bool)) or child is None:
                rows.append((path,child))
            elif isinstance(child,(dict,list)):
                rows.extend(scalar_paths(child,path))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            path=f"{prefix}[{idx}]"
            if isinstance(child,(str,int,float,bool)) or child is None:
                rows.append((path,child))
            elif isinstance(child,(dict,list)):
                rows.extend(scalar_paths(child,path))
    return rows

def binding_fields(document):
    rows=[]
    for path,value in scalar_paths(document):
        low=path.lower()
        if not isinstance(value,str):
            continue
        if not HEX64.match(value):
            continue
        if any(token in low for token in (
            "checkpoint","workplan","search_workplan","model","sha256"
        )):
            rows.append({"path":path,"value":value})
    return rows

def find_assignments(fn,source,var_name):
    rows=[]
    for n in ast.walk(fn):
        if not isinstance(n,(ast.Assign,ast.AnnAssign)):
            continue
        targets=n.targets if isinstance(n,ast.Assign) else [n.target]
        for t in targets:
            if isinstance(t,ast.Name) and t.id==var_name:
                rows.append({
                    "line":n.lineno,
                    "value":None if n.value is None else src(source,n.value),
                    "statement":src(source,n),
                })
    return sorted(rows,key=lambda x:x["line"])

def project_py_files():
    rows=[]
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if root.exists():
            rows.extend(root.rglob("*.py"))
    return sorted(set(x.resolve() for x in rows))

def exact_constructor_hits(class_name):
    rows=[]
    for path in project_py_files():
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
            if class_name not in text:
                continue
            tree=ast.parse(text)
            pmap=parents(tree)
        except Exception:
            continue
        for n in ast.walk(tree):
            if not isinstance(n,ast.Call):
                continue
            if call_name(n).split(".")[-1]!=class_name:
                continue
            fn=enclosing_function(n,pmap)
            cls=enclosing_class(n,pmap)
            rows.append({
                "path":str(path),
                "line":n.lineno,
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "call":src(text,n)[:12000],
                "keywords":{
                    kw.arg:src(text,kw.value)
                    for kw in n.keywords if kw.arg is not None
                },
            })
    return rows

def class_attr_assignments(path,class_name):
    text=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(text)
    cls=get_class(tree,class_name)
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
                target=src(text,t)
                if target.startswith("self."):
                    rows.append({
                        "function":fn.name,
                        "line":n.lineno,
                        "target":target,
                        "value":None if n.value is None else src(text,n.value),
                    })
    return rows

r222=obj(R222_REPORT)
chain=obj(CHAIN_REPORT)
runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
persist=obj(PERSIST_REPORT)

if r222.get("classification")!="RESTORED_ROOT_ENCODER_REPLAY_NOT_EXACT_FOR_ALL_10_ROOTS":
    raise RuntimeError("R2_R2_R2 classification differs")
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent state incomplete")

historical=set(repair.get("historical_root_ids") or [])
primary=set(repair.get("primary_root_ids") or [])
if len(historical)!=2 or len(primary)!=8:
    raise RuntimeError(
        f"8+2 root partition differs: hist={len(historical)} primary={len(primary)}"
    )

latest=persist.get("latest_snapshot_by_root") or {}
if set(latest)!=historical|primary:
    raise RuntimeError("latest snapshot inventory differs from 8+2 roots")

primary_workplan=pathlib.Path(chain["primary_workplan_path"]).resolve()
historical_workplan=pathlib.Path(chain["historical_workplan_path"]).resolve()
primary_workplan_sha=sha(primary_workplan)
historical_workplan_sha=sha(historical_workplan)

# ------------------------------------------------------------------
# Restore-tree exact validation contract.
# ------------------------------------------------------------------
snap_source=SNAPSHOT.read_text(encoding="utf-8",errors="ignore")
snap_tree=ast.parse(snap_source)
snap_pmap=parents(snap_tree)
restore_fn=get_function(snap_tree,"restore_tree")
if restore_fn is None:
    raise RuntimeError("restore_tree() not found")

restore_binding_ifs=[]
for n in ast.walk(restore_fn):
    if not isinstance(n,ast.If):
        continue
    test=src(snap_source,n.test)
    if re.search(
        r"(expected_checkpoint_sha256|expected_search_workplan_sha256|"
        r"checkpoint|workplan)",
        test,
        re.I,
    ):
        restore_binding_ifs.append({
            "line":n.lineno,
            "test":test,
            "body":"\n".join(src(snap_source,x) for x in n.body[:10])[:10000],
        })

restore_params=[
    arg.arg for arg in restore_fn.args.args
] + [
    arg.arg for arg in restore_fn.args.kwonlyargs
]

# ------------------------------------------------------------------
# Per-root snapshot binding inventory.
# ------------------------------------------------------------------
root_binding={}
for root,row in sorted(latest.items()):
    path=pathlib.Path(row["path"]).resolve()
    document=obj(path)
    fields=binding_fields(document)
    root_binding[root]={
        "group":"HISTORICAL" if root in historical else "PRIMARY",
        "snapshot_path":str(path),
        "snapshot_sha256":sha(path),
        "binding_fields":fields,
        "expected_workplan_sha256":(
            historical_workplan_sha if root in historical
            else primary_workplan_sha
        ),
        "contains_expected_workplan":
            any(
                x["value"]==(
                    historical_workplan_sha if root in historical
                    else primary_workplan_sha
                )
                for x in fields
            ),
    }

# Candidate checkpoint authorities from runtime report.
runtime_checkpoint_candidates=[]
for path,value in scalar_paths(runtime):
    if (
        isinstance(value,str)
        and HEX64.match(value)
        and "checkpoint" in path.lower()
    ):
        runtime_checkpoint_candidates.append({
            "path":path,
            "value":value,
        })
runtime_checkpoint_values=sorted(set(
    row["value"] for row in runtime_checkpoint_candidates
))
single_runtime_checkpoint=(
    runtime_checkpoint_values[0]
    if len(runtime_checkpoint_values)==1
    else None
)

for root,row in root_binding.items():
    row["expected_checkpoint_sha256"]=single_runtime_checkpoint
    row["contains_runtime_checkpoint"]=(
        single_runtime_checkpoint is not None
        and any(
            x["value"]==single_runtime_checkpoint
            for x in row["binding_fields"]
        )
    )

# ------------------------------------------------------------------
# Runner exact expected binding dataflow.
# ------------------------------------------------------------------
run_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
run_tree=ast.parse(run_source)
run_pmap=parents(run_tree)

runner_restore_calls=[]
for n in ast.walk(run_tree):
    if not isinstance(n,ast.Call):
        continue
    if call_name(n).split(".")[-1]!="restore_tree":
        continue
    fn=enclosing_function(n,run_pmap)
    runner_restore_calls.append({
        "line":n.lineno,
        "function":None if fn is None else fn.name,
        "call":src(run_source,n)[:15000],
        "keywords":{
            kw.arg:src(run_source,kw.value)
            for kw in n.keywords if kw.arg is not None
        },
    })

runner_binding_assignments=[]
for var in (
    "expected_restore_workplan_sha256",
    "expected_search_workplan_sha256",
    "checkpoint_sha256",
    "expected_checkpoint_sha256",
):
    for fn in [
        n for n in ast.walk(run_tree)
        if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))
    ]:
        for row in find_assignments(fn,run_source,var):
            runner_binding_assignments.append({
                "variable":var,
                "function":fn.name,
                **row,
            })

# ------------------------------------------------------------------
# Encoder location: source constructor sites + tree attr structure.
# ------------------------------------------------------------------
encoder_constructor_hits=exact_constructor_hits(
    "DynamicPackingSampleEncoder"
)
tree_attr_assignments=class_attr_assignments(
    EXECUTOR,"PackingPUCTTree"
)
encoder_attr_assignments=class_attr_assignments(
    EXECUTOR,"DynamicPackingSampleEncoder"
)

exe_source=EXECUTOR.read_text(encoding="utf-8",errors="ignore")
exe_tree=ast.parse(exe_source)
expand_fn=get_function(exe_tree,"expand")
expand_encoder_calls=[]
if expand_fn is not None:
    for n in ast.walk(expand_fn):
        if not isinstance(n,ast.Call):
            continue
        text=src(exe_source,n)
        if re.search(
            r"(DynamicPackingSampleEncoder|sample_encoder|encoder\.encode|"
            r"packing_encoder|encode\()",
            text,
        ):
            expand_encoder_calls.append({
                "line":n.lineno,
                "name":call_name(n),
                "call":text[:10000],
            })

# Any tree attribute whose RHS contains encoder/sample encoder semantics.
tree_encoder_like_attrs=[
    row for row in tree_attr_assignments
    if re.search(
        r"(DynamicPackingSampleEncoder|encoder|sample_encoder|packing)",
        str(row["value"])+" "+row["target"],
        re.I,
    )
]

# ------------------------------------------------------------------
# Determine exact historical mismatch evidence.
# ------------------------------------------------------------------
historical_workplan_match={
    root:root_binding[root]["contains_expected_workplan"]
    for root in sorted(historical)
}
historical_checkpoint_match={
    root:root_binding[root]["contains_runtime_checkpoint"]
    for root in sorted(historical)
}

hist_all_workplan_match=all(historical_workplan_match.values())
hist_all_checkpoint_match=(
    single_runtime_checkpoint is not None
    and all(historical_checkpoint_match.values())
)

encoder_constructed_locally=any(
    row["function"] in {"expand","__init__"}
    for row in encoder_constructor_hits
)
encoder_direct_tree_attr=any(
    row["value"] is not None
    and "DynamicPackingSampleEncoder" in row["value"]
    for row in tree_attr_assignments
)

if (
    hist_all_workplan_match
    and hist_all_checkpoint_match
    and encoder_constructed_locally
):
    classification=(
        "HISTORICAL_SNAPSHOT_BINDINGS_MATCH_AUTHORITIES_AND_ENCODER_IS_"
        "LOCAL_CONSTRUCTION_NOT_TREE_ATTRIBUTE"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R4_REPLAY_WITH_DIRECT_PRODUCTION_"
        "ENCODER_CONSTRUCTION_AND_SNAPSHOT_BOUND_EXPECTATIONS"
    )
elif (
    not hist_all_workplan_match
    or not hist_all_checkpoint_match
):
    classification=(
        "HISTORICAL_SNAPSHOT_BINDING_MISMATCH_FIELD_RESOLVED_"
        "ENCODER_LOCATION_TRACED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R4_REPAIR_REPLAY_BINDING_FROM_"
        "EXACT_SNAPSHOT_FIELDS_AND_ENCODER_CONSTRUCTION"
    )
elif encoder_constructed_locally or encoder_direct_tree_attr:
    classification=(
        "RESTORE_BINDING_AUTHORITY_PARTIAL_ENCODER_LOCATION_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R4_REPLAY_USING_RESOLVED_ENCODER_LOCATION"
    )
else:
    classification=(
        "RESTORE_BINDING_AND_ENCODER_LOCATION_REQUIRE_FURTHER_TRACE"
    )
    next_action=(
        "R46_R14_R4_R3_R2_R2_R4_TRACE_NESTED_TREE_ENCODER_OWNER"
    )

checks={
    "historical_root_count_2":len(historical)==2,
    "primary_root_count_8":len(primary)==8,
    "restore_binding_guard_found":bool(restore_binding_ifs),
    "runner_restore_call_found":bool(runner_restore_calls),
    "historical_expected_workplan_match":hist_all_workplan_match,
    "runtime_checkpoint_unique":single_runtime_checkpoint is not None,
    "historical_runtime_checkpoint_match":hist_all_checkpoint_match,
    "dynamic_encoder_constructor_site_found":bool(encoder_constructor_hits),
    "dynamic_encoder_direct_tree_attribute":
        encoder_direct_tree_attr,
    "dynamic_encoder_local_constructor":
        encoder_constructed_locally,
    "expand_encoder_call_trace_found":bool(expand_encoder_calls),
    "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
}

print(json.dumps({
    "contract":"r46-r14-r4-r3-r2-r2-r3-restore-binding-encoder-location-v1",
    "audit_mode":"READ_ONLY_RESTORE_BINDING_AND_ENCODER_LOCATION_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":checks,
    "historical_root_ids":sorted(historical),
    "primary_root_ids":sorted(primary),
    "primary_workplan_sha256":primary_workplan_sha,
    "historical_workplan_sha256":historical_workplan_sha,
    "runtime_checkpoint_candidates":runtime_checkpoint_candidates,
    "runtime_checkpoint_values":runtime_checkpoint_values,
    "single_runtime_checkpoint":single_runtime_checkpoint,
    "root_snapshot_binding":root_binding,
    "restore_parameters":restore_params,
    "restore_binding_guards":restore_binding_ifs,
    "runner_restore_calls":runner_restore_calls,
    "runner_binding_assignments":runner_binding_assignments,
    "encoder_constructor_hits":encoder_constructor_hits,
    "tree_attribute_assignments":tree_attr_assignments,
    "tree_encoder_like_attributes":tree_encoder_like_attrs,
    "encoder_attribute_assignments":encoder_attr_assignments,
    "expand_encoder_calls":expand_encoder_calls,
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
print("PRIMARY_WORKPLAN_SHA256="+d["primary_workplan_sha256"])
print("HISTORICAL_WORKPLAN_SHA256="+d["historical_workplan_sha256"])
print("RUNTIME_CHECKPOINT="+str(d["single_runtime_checkpoint"]))

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root,row in sorted(d["root_snapshot_binding"].items()):
    fields=" | ".join(
        f"{x['path']}={x['value']}"
        for x in row["binding_fields"][:12]
    )
    print(
        "ROOT_BINDING "
        f"group={row['group']} root_id={root} "
        f"workplan_match={str(bool(row['contains_expected_workplan'])).lower()} "
        f"checkpoint_match={str(bool(row['contains_runtime_checkpoint'])).lower()} "
        f"fields={fields}"
    )

for row in d["restore_binding_guards"]:
    print(
        "RESTORE_BINDING_GUARD "
        f"line={row['line']} test={row['test'].replace(chr(10),' ')[:3000]}"
    )

for row in d["runner_restore_calls"]:
    print(
        "RUNNER_RESTORE_CALL "
        f"line={row['line']} "
        f"keywords={json.dumps(row['keywords'],sort_keys=True)}"
    )

for row in d["runner_binding_assignments"][:30]:
    print(
        "RUNNER_BINDING_ASSIGN "
        f"variable={row['variable']} function={row['function']} "
        f"line={row['line']} value={str(row['value']).replace(chr(10),' ')[:2600]}"
    )

for row in d["encoder_constructor_hits"][:20]:
    print(
        "ENCODER_CONSTRUCTOR "
        f"path={row['path']} class={row['class']} function={row['function']} "
        f"line={row['line']} call={row['call'].replace(chr(10),' ')[:3200]}"
    )

for row in d["tree_encoder_like_attributes"][:30]:
    print(
        "TREE_ENCODER_ATTR "
        f"function={row['function']} line={row['line']} "
        f"target={row['target']} value={str(row['value']).replace(chr(10),' ')[:2600]}"
    )

for row in d["expand_encoder_calls"][:20]:
    print(
        "EXPAND_ENCODER_CALL "
        f"line={row['line']} name={row['name']} "
        f"call={row['call'].replace(chr(10),' ')[:3200]}"
    )
PY

CLASSIFICATION="$(
  grep '^CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R2_R2_R3_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_RESTORE_BINDING_AND_ENCODER_LOCATION_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(NEXT_ACTION|PRIMARY_WORKPLAN_SHA256|HISTORICAL_WORKPLAN_SHA256|RUNTIME_CHECKPOINT|CHECK |ROOT_BINDING |RESTORE_BINDING_GUARD |RUNNER_RESTORE_CALL |RUNNER_BINDING_ASSIGN |ENCODER_CONSTRUCTOR |TREE_ENCODER_ATTR |EXPAND_ENCODER_CALL )' \
    "$DETAILS" || true

  echo "NEXT=$(grep '^NEXT_ACTION=' "$DETAILS" | tail -1 | cut -d= -f2-)"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R2_R2_R3_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
