#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_gpu_binding_failure_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r2_gpu_binding.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r2_details.txt"
GPU_QUERY="$OUT/nvidia_smi_gpu_inventory.txt"

FAILED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
FAILED_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$FAILED_COMMAND_SHA"
WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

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

FAIL_AUDIT_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R1_audit_corrected_canary_failure_*'
)"
FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R5_prove_noop_and_freeze_corrected_canary_*'
)"
CANARY_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_execute_corrected_gpu3_canary_*'
)"

for pair in \
  "FAIL_AUDIT:$FAIL_AUDIT_DIR" \
  "FREEZE:$FREEZE_DIR" \
  "CANARY:$CANARY_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

FAIL_AUDIT="$FAIL_AUDIT_DIR/r46_r14_r4_r3_r3_r6_r6_r1_failure_audit.json"
COMMAND="$FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_command.sh"
RUN_LOG="$CANARY_DIR/corrected_canary_execution.log"
STARTED="$FAILED_GUARD/started.json"
FINISHED="$FAILED_GUARD/finished.json"

for f in "$FAIL_AUDIT" "$COMMAND" "$RUN_LOG" "$STARTED" "$FINISHED" \
         "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

OBSERVED_COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$OBSERVED_COMMAND_SHA" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS:$OBSERVED_COMMAND_SHA"

# Read-only physical GPU inventory. Failure to query is reported, not fatal.
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi \
    --query-gpu=index,uuid,name \
    --format=csv,noheader \
    >"$GPU_QUERY" 2>&1 || true
else
  : >"$GPU_QUERY"
fi

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$FAIL_AUDIT" "$COMMAND" "$RUN_LOG" \
  "$STARTED" "$FINISHED" "$WRAPPER" "$FORMAL_RUNNER" "$GPU_QUERY" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
FAIL_AUDIT=pathlib.Path(sys.argv[2]).resolve()
COMMAND=pathlib.Path(sys.argv[3]).resolve()
RUN_LOG=pathlib.Path(sys.argv[4]).resolve()
STARTED=pathlib.Path(sys.argv[5]).resolve()
FINISHED=pathlib.Path(sys.argv[6]).resolve()
WRAPPER=pathlib.Path(sys.argv[7]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[8]).resolve()
GPU_QUERY=pathlib.Path(sys.argv[9]).resolve()

FAILED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
FAIL_REASON="exactly the requested physical GPU must be visible"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_shell(path:pathlib.Path):
    raw=path.read_text(encoding="utf-8",errors="ignore")
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    statements=[]
    for lineno,line in enumerate(joined.splitlines(),1):
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        statements.append({
            "logical_line":lineno,
            "raw":stripped,
            "tokens":shlex.split(stripped,comments=True,posix=True),
        })
    return raw,statements

def parse_options(tokens:list[str],start:int=0):
    options={}
    positionals=[]
    i=start
    while i<len(tokens):
        token=tokens[i]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                options[key]=value
            elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
                options[token]=tokens[i+1]
                i+=1
            else:
                options[token]=True
        else:
            positionals.append(token)
        i+=1
    return options,positionals

def source_gpu_contract(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    lines=source.splitlines()
    tree=ast.parse(source)
    compile(tree,str(path),"exec")

    parent={}
    for p in ast.walk(tree):
        for child in ast.iter_child_nodes(p):
            parent[child]=p

    def seg(node):
        try:
            return ast.get_source_segment(source,node) or ast.unparse(node)
        except Exception:
            return ""

    def fn_of(node):
        cur=node
        while cur in parent:
            cur=parent[cur]
            if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                return cur
        return None

    # Find exact failure string.
    failure_nodes=[]
    for node in ast.walk(tree):
        if (
            isinstance(node,ast.Constant)
            and isinstance(node.value,str)
            and node.value==FAIL_REASON
        ):
            failure_nodes.append(node)

    failures=[]
    for node in failure_nodes:
        fn=fn_of(node)
        conditions=[]
        cur=node
        while cur in parent:
            cur=parent[cur]
            if fn is not None and cur is fn:
                break
            if isinstance(cur,ast.If):
                conditions.append({
                    "line":cur.lineno,
                    "test":seg(cur.test),
                })

        statement=node
        while statement in parent and not isinstance(
            parent[statement],
            (ast.Raise,ast.Return,ast.Expr,ast.Assign,ast.AnnAssign),
        ):
            statement=parent[statement]
        if statement in parent:
            statement=parent[statement]

        line=getattr(statement,"lineno",node.lineno)
        end=getattr(statement,"end_lineno",node.lineno)
        failures.append({
            "line":line,
            "function":None if fn is None else fn.name,
            "statement":seg(statement),
            "conditions":conditions,
            "excerpt":"\n".join(
                f"{i}:{lines[i-1]}"
                for i in range(
                    max(1,line-12),
                    min(len(lines),end+14)+1,
                )
            ),
        })

    # All CUDA/GPU-related source rows.
    gpu_rows=[]
    for node in ast.walk(tree):
        text=""
        kind=None
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=seg(node)
            kind="ASSIGN"
        elif isinstance(node,ast.If):
            text=seg(node.test)
            kind="IF"
        elif isinstance(node,ast.Call):
            text=seg(node)
            kind="CALL"
        elif isinstance(node,ast.Return):
            text=seg(node)
            kind="RETURN"
        if not text:
            continue
        if any(token in text for token in (
            "CUDA_VISIBLE_DEVICES",
            "physical_gpu_id",
            "gpu_binding",
            "nvidia-smi",
            "torch.cuda",
        )):
            fn=fn_of(node)
            gpu_rows.append({
                "line":node.lineno,
                "function":None if fn is None else fn.name,
                "kind":kind,
                "text":text[:12000],
            })

    # Parser definition for physical gpu.
    parser_rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        try:
            called=ast.unparse(node.func)
        except Exception:
            called=""
        if not called.endswith("add_argument"):
            continue
        flags=[
            arg.value for arg in node.args
            if isinstance(arg,ast.Constant) and isinstance(arg.value,str)
        ]
        if any("physical-gpu" in flag for flag in flags):
            parser_rows.append({
                "line":node.lineno,
                "flags":flags,
                "call":seg(node),
            })

    return {
        "path":str(path),
        "sha256":sha(path),
        "failure_sites":failures,
        "gpu_rows":gpu_rows,
        "physical_gpu_parser_rows":parser_rows,
    }

failure=obj(FAIL_AUDIT)
started=obj(STARTED)
finished=obj(FINISHED)

if sha(COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed corrected command SHA differs")
if failure.get("classification")!="CORRECTED_CANARY_FAILED_AT_GPU_BINDING_OR_RUNTIME":
    raise RuntimeError("R6_R6_R1 classification differs")
if finished.get("status")!="FAILED" or int(finished.get("return_code",-1))!=1:
    raise RuntimeError("failed fingerprint guard state differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")

# Exact wrapper FAIL JSON must be present.
run_text=RUN_LOG.read_text(encoding="utf-8",errors="ignore")
json_rows=[]
for idx,line in enumerate(run_text.splitlines(),1):
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict):
        json_rows.append({"line":idx,"value":value})
fail_rows=[
    row for row in json_rows
    if row["value"].get("status")=="FAIL"
]
if len(fail_rows)!=1:
    raise RuntimeError(f"wrapper FAIL JSON count={len(fail_rows)}")
if fail_rows[0]["value"].get("reason")!=FAIL_REASON:
    raise RuntimeError("wrapper GPU failure reason differs")

raw,statements=parse_shell(COMMAND)
exec_rows=[
    row for row in statements
    if row["tokens"] and row["tokens"][0]=="exec"
]
if len(exec_rows)!=1:
    raise RuntimeError(f"corrected exec statement count={len(exec_rows)}")
exec_tokens=exec_rows[0]["tokens"]

# Exact Python + wrapper already proven upstream, but retain command shape.
options,_=parse_options(exec_tokens,start=3)
physical_gpu=options.get("--physical-gpu-id")
if str(physical_gpu)!="3":
    raise RuntimeError(f"command physical GPU differs: {physical_gpu}")

# Environment binding can be expressed via export in a prior shell statement,
# via env VAR=... before Python, or via a leading shell assignment. This command
# is explicit `exec`, so normally none are present unless generated deliberately.
cuda_export_values=[]
cuda_assignment_values=[]

for row in statements:
    tokens=row["tokens"]
    if not tokens:
        continue
    if tokens[0]=="export":
        for token in tokens[1:]:
            if token.startswith("CUDA_VISIBLE_DEVICES="):
                cuda_export_values.append(token.split("=",1)[1])
    for token in tokens:
        if token.startswith("CUDA_VISIBLE_DEVICES="):
            cuda_assignment_values.append(token.split("=",1)[1])

cuda_bound_values=sorted(set(cuda_export_values+cuda_assignment_values))
command_cuda_exact=(cuda_bound_values==["3"])

wrapper_contract=source_gpu_contract(WRAPPER)
formal_contract=source_gpu_contract(FORMAL_RUNNER)

if len(wrapper_contract["failure_sites"])!=1:
    raise RuntimeError(
        "exact GPU failure source site count="
        +str(len(wrapper_contract["failure_sites"]))
    )
failure_site=wrapper_contract["failure_sites"][0]

# Infer source contract from the exact failure site's conditions and nearby
# source. We do not hard-code implementation beyond text proven in source.
failure_source_blob=(
    failure_site["statement"]
    +"\n"
    +"\n".join(x["test"] for x in failure_site["conditions"])
    +"\n"
    +failure_site["excerpt"]
)
source_mentions_cuda="CUDA_VISIBLE_DEVICES" in failure_source_blob
source_mentions_requested=(
    "physical_gpu_id" in failure_source_blob
    or "requested" in failure_source_blob
)

# Parse read-only nvidia-smi inventory.
gpu_inventory=[]
for line in GPU_QUERY.read_text(encoding="utf-8",errors="ignore").splitlines():
    parts=[part.strip() for part in line.split(",",2)]
    if len(parts)>=1 and parts[0].isdigit():
        gpu_inventory.append({
            "index":int(parts[0]),
            "uuid":parts[1] if len(parts)>1 else None,
            "name":parts[2] if len(parts)>2 else None,
        })

physical_gpu3_present=any(row["index"]==3 for row in gpu_inventory)

# Root-cause classification.
if (
    not command_cuda_exact
    and source_mentions_cuda
    and source_mentions_requested
    and physical_gpu3_present
):
    classification="CORRECTED_COMMAND_MISSING_EXACT_CUDA_VISIBLE_DEVICES_3_BINDING_ROOT_CAUSE_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_FREEZE_NEW_GPU3_ENV_BOUND_CANARY_FINGERPRINT"
elif command_cuda_exact:
    classification="CUDA_VISIBLE_DEVICES_3_ALREADY_BOUND_GPU_VISIBILITY_CONTRACT_STILL_FAILS"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_TRACE_GPU_VISIBILITY_RESOLUTION_FUNCTION"
elif not physical_gpu3_present:
    classification="PHYSICAL_GPU3_NOT_PRESENT_IN_NVIDIA_SMI_INVENTORY"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_RESOLVE_AVAILABLE_PHYSICAL_GPU"
else:
    classification="GPU_BINDING_FAILURE_SOURCE_CONTRACT_REQUIRES_FURTHER_TRACE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_TRACE_GPU_BINDING_FUNCTION_INPUTS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r2-gpu-binding-failure-v1",
    "audit_mode":"READ_ONLY_GPU_BINDING_COMMAND_SOURCE_AND_HOST_INVENTORY_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "failed_command_sha_exact":True,
        "failed_guard_rc_1":True,
        "rerun_forbidden":True,
        "wrapper_fail_json_exact":True,
        "requested_physical_gpu_id_3":str(physical_gpu)=="3",
        "command_cuda_visible_devices_exact_3":command_cuda_exact,
        "gpu_failure_source_mentions_cuda_visible_devices":
            source_mentions_cuda,
        "gpu_failure_source_mentions_requested_gpu":
            source_mentions_requested,
        "nvidia_smi_inventory_available":bool(gpu_inventory),
        "physical_gpu3_present":physical_gpu3_present,
        "partial_real_artifact_absent":
            (failure.get("checks") or {}).get("partial_real_artifact_found") is False,
        "wave3_continuation_absent":
            (failure.get("checks") or {}).get("wave3_continuation_found") is False,
        "cuda_hidden_for_this_audit":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "failed_wrapper_json":fail_rows[0],
    "command":{
        "path":str(COMMAND),
        "sha256":sha(COMMAND),
        "physical_gpu_id":physical_gpu,
        "cuda_visible_devices_values":cuda_bound_values,
        "cuda_visible_devices_exact_3":command_cuda_exact,
        "statements":statements,
    },
    "wrapper_gpu_contract":wrapper_contract,
    "formal_runner_gpu_contract":formal_contract,
    "gpu_inventory":gpu_inventory,
    "gpu_inventory_raw":
        GPU_QUERY.read_text(encoding="utf-8",errors="ignore"),
    "source_modified":False,
    "formal_runner_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

cmd=d["command"]
print("REQUESTED_PHYSICAL_GPU_ID="+str(cmd["physical_gpu_id"]))
print(
    "COMMAND_CUDA_VISIBLE_DEVICES_VALUES="
    +json.dumps(cmd["cuda_visible_devices_values"])
)
print(
    "COMMAND_CUDA_VISIBLE_DEVICES_EXACT_3="
    +str(bool(cmd["cuda_visible_devices_exact_3"])).lower()
)
print("GPU_INVENTORY_COUNT="+str(len(d["gpu_inventory"])))

for row in d["gpu_inventory"]:
    print(
        "GPU_INVENTORY "
        f"index={row['index']} uuid={row['uuid']} name={row['name']}"
    )

for row in d["wrapper_gpu_contract"]["failure_sites"]:
    print(
        "GPU_FAILURE_SITE "
        f"line={row['line']} function={row['function']} "
        f"statement={row['statement'].replace(chr(10),' ')[:5000]}"
    )
    for cond in row["conditions"]:
        print(
            "GPU_FAILURE_CONDITION "
            f"line={cond['line']} test={cond['test'].replace(chr(10),' ')[:5000]}"
        )

for row in d["wrapper_gpu_contract"]["gpu_rows"]:
    print(
        "WRAPPER_GPU_SOURCE "
        f"line={row['line']} function={row['function']} "
        f"kind={row['kind']} text={row['text'].replace(chr(10),' ')[:5000]}"
    )

for row in d["wrapper_gpu_contract"]["physical_gpu_parser_rows"]:
    print(
        "PHYSICAL_GPU_PARSER "
        f"line={row['line']} flags={json.dumps(row['flags'])} "
        f"call={row['call'].replace(chr(10),' ')[:5000]}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R2_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_GPU_BINDING_COMMAND_SOURCE_AND_HOST_INVENTORY_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_ALREADY_CLAIMED=true"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |REQUESTED_PHYSICAL_GPU_ID|COMMAND_CUDA_VISIBLE_DEVICES_VALUES|COMMAND_CUDA_VISIBLE_DEVICES_EXACT_3|GPU_INVENTORY_COUNT|GPU_INVENTORY |GPU_FAILURE_SITE |GPU_FAILURE_CONDITION |WRAPPER_GPU_SOURCE |PHYSICAL_GPU_PARSER )' \
    "$DETAILS" || true

  echo "GPU_QUERY=$GPU_QUERY"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
