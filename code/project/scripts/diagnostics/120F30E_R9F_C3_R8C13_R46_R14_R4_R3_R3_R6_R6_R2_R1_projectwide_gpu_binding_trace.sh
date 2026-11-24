#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_gpu_binding_contract_projectwide_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r2_r1_gpu_binding_contract.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r2_r1_details.txt"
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
from collections import defaultdict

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
        i+=1
    return options

def iter_python_sources():
    roots=[
        P/"src"/"foldbindrl",
        P/"scripts"/"diagnostics",
        P/"scripts",
    ]
    seen=set()
    for root in roots:
        if not root.is_dir():
            continue
        for path in root.rglob("*.py"):
            try:
                path=path.resolve()
            except Exception:
                continue
            if path in seen:
                continue
            seen.add(path)
            yield path

def find_exact_reason_sites():
    rows=[]
    for path in iter_python_sources():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if FAIL_REASON not in source:
            continue
        try:
            tree=ast.parse(source)
        except Exception:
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
                and node.value==FAIL_REASON
            ):
                continue
            cur=node
            fn=None
            cls=None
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
                if cls is None and isinstance(cur,ast.ClassDef):
                    cls=cur

            statement=node
            while statement in parent and not isinstance(
                parent[statement],
                (ast.Raise,ast.Return,ast.Expr,ast.Assign,ast.AnnAssign),
            ):
                statement=parent[statement]
            if statement in parent:
                statement=parent[statement]

            lines=source.splitlines()
            line=getattr(statement,"lineno",node.lineno)
            end=getattr(statement,"end_lineno",node.lineno)
            rows.append({
                "path":str(path),
                "sha256":sha(path),
                "line":line,
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "statement":seg(statement),
                "conditions":conditions,
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(
                        max(1,line-15),
                        min(len(lines),end+18)+1,
                    )
                ),
            })
    return rows

def find_gpu_related_symbols(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
    rows=[]
    imports=[]
    for node in ast.walk(tree):
        if isinstance(node,ast.ImportFrom):
            names=[a.asname or a.name for a in node.names]
            raw=ast.get_source_segment(source,node) or ast.unparse(node)
            if any(
                token.lower() in raw.lower()
                for token in ("gpu","cuda","device","binding")
            ):
                imports.append({
                    "line":node.lineno,
                    "module":node.module,
                    "names":names,
                    "raw":raw,
                })
        elif isinstance(node,ast.Import):
            raw=ast.get_source_segment(source,node) or ast.unparse(node)
            if any(
                token.lower() in raw.lower()
                for token in ("gpu","cuda","device","binding")
            ):
                imports.append({
                    "line":node.lineno,
                    "module":None,
                    "names":[a.asname or a.name for a in node.names],
                    "raw":raw,
                })
        elif isinstance(node,ast.Call):
            raw=ast.get_source_segment(source,node) or ast.unparse(node)
            if any(
                token in raw
                for token in (
                    "CUDA_VISIBLE_DEVICES","physical_gpu_id",
                    "gpu_binding","verify_gpu","resolve_gpu",
                )
            ):
                rows.append({
                    "line":node.lineno,
                    "kind":"CALL",
                    "raw":raw[:8000],
                })
        elif isinstance(node,(ast.Assign,ast.AnnAssign,ast.If)):
            raw=ast.get_source_segment(source,node) or ast.unparse(node)
            if any(
                token in raw
                for token in (
                    "CUDA_VISIBLE_DEVICES","physical_gpu_id",
                    "gpu_binding",
                )
            ):
                rows.append({
                    "line":node.lineno,
                    "kind":type(node).__name__,
                    "raw":raw[:8000],
                })
    return {"imports":imports,"rows":rows}

def symbol_references(symbols:set[str]):
    refs=[]
    if not symbols:
        return refs
    for path in iter_python_sources():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
            tree=ast.parse(source)
        except Exception:
            continue
        for node in ast.walk(tree):
            if isinstance(node,ast.Call):
                try:
                    fn=ast.unparse(node.func)
                except Exception:
                    continue
                tail=fn.split(".")[-1]
                if tail in symbols:
                    refs.append({
                        "path":str(path),
                        "line":node.lineno,
                        "symbol":tail,
                        "call":(
                            ast.get_source_segment(source,node)
                            or ast.unparse(node)
                        )[:12000],
                    })
    return refs

failure=obj(FAIL_AUDIT)
started=obj(STARTED)
finished=obj(FINISHED)

if sha(COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed command SHA differs")
if failure.get("classification")!="CORRECTED_CANARY_FAILED_AT_GPU_BINDING_OR_RUNTIME":
    raise RuntimeError("upstream failure classification differs")
if finished.get("status")!="FAILED" or int(finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")

run_text=RUN_LOG.read_text(encoding="utf-8",errors="ignore")
fail_rows=[]
for idx,line in enumerate(run_text.splitlines(),1):
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fail_rows.append({"line":idx,"value":value})
if len(fail_rows)!=1 or fail_rows[0]["value"].get("reason")!=FAIL_REASON:
    raise RuntimeError("exact wrapper FAIL JSON differs")

raw,statements=parse_shell(COMMAND)
exec_rows=[row for row in statements if row["tokens"] and row["tokens"][0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError("corrected exec statement count differs")
options=parse_options(exec_rows[0]["tokens"],start=3)
if str(options.get("--physical-gpu-id"))!="3":
    raise RuntimeError("requested physical GPU differs")

cuda_values=[]
for row in statements:
    tokens=row["tokens"]
    for token in tokens:
        if token.startswith("CUDA_VISIBLE_DEVICES="):
            cuda_values.append(token.split("=",1)[1])
    if tokens and tokens[0]=="export":
        for token in tokens[1:]:
            if token.startswith("CUDA_VISIBLE_DEVICES="):
                cuda_values.append(token.split("=",1)[1])
cuda_values=sorted(set(cuda_values))
command_cuda_exact=(cuda_values==["3"])

reason_sites=find_exact_reason_sites()

# The prior auditor failed because it only searched wrapper/formal runner.
# Project-wide search may legitimately return one or more sites; do not fail
# solely on multiplicity. Rank sites inside src/foldbindrl above diagnostics.
def site_rank(row):
    path=row["path"]
    return (
        0 if "/src/foldbindrl/" in path else 1,
        path,
        row["line"],
    )
reason_sites=sorted(reason_sites,key=site_rank)

symbols={
    row["function"]
    for row in reason_sites
    if isinstance(row.get("function"),str)
}
refs=symbol_references(symbols)

wrapper_gpu=find_gpu_related_symbols(WRAPPER)
formal_gpu=find_gpu_related_symbols(FORMAL_RUNNER)

gpu_inventory=[]
for line in GPU_QUERY.read_text(encoding="utf-8",errors="ignore").splitlines():
    parts=[x.strip() for x in line.split(",",2)]
    if parts and parts[0].isdigit():
        gpu_inventory.append({
            "index":int(parts[0]),
            "uuid":parts[1] if len(parts)>1 else None,
            "name":parts[2] if len(parts)>2 else None,
        })
physical_gpu3_present=any(row["index"]==3 for row in gpu_inventory)

source_blob="\n".join(
    row["statement"]
    +"\n"
    +row["excerpt"]
    +"\n"
    +"\n".join(c["test"] for c in row["conditions"])
    for row in reason_sites
)
source_mentions_cuda="CUDA_VISIBLE_DEVICES" in source_blob
source_mentions_requested=(
    "physical_gpu_id" in source_blob
    or "requested" in source_blob
)

# If exact string is only constructed/imported dynamically and project-wide
# search still finds zero, retain evidence instead of crashing.
exact_source_site_found=bool(reason_sites)

if (
    exact_source_site_found
    and not command_cuda_exact
    and physical_gpu3_present
    and source_mentions_cuda
):
    classification="MISSING_CUDA_VISIBLE_DEVICES_3_BINDING_ROOT_CAUSE_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_FREEZE_GPU3_ENV_BOUND_CANARY_NEW_FINGERPRINT"
elif not exact_source_site_found and not command_cuda_exact and physical_gpu3_present:
    classification="COMMAND_LACKS_CUDA_VISIBLE_DEVICES_3_EXACT_ERROR_SOURCE_DYNAMIC_OR_IMPORTED"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_TRACE_GPU_BINDING_SYMBOL_CALL_CHAIN"
elif command_cuda_exact:
    classification="CUDA_VISIBLE_DEVICES_3_ALREADY_BOUND_VISIBILITY_CONTRACT_STILL_FAILS"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_TRACE_GPU_VISIBLE_SET_RESOLUTION"
elif not physical_gpu3_present:
    classification="PHYSICAL_GPU3_NOT_PRESENT_IN_HOST_INVENTORY"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_RESOLVE_AVAILABLE_GPU"
else:
    classification="GPU_BINDING_ROOT_CAUSE_PARTIAL_PROJECTWIDE_TRACE_AVAILABLE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R3_TRACE_GPU_BINDING_SYMBOL_CALL_CHAIN"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r2-r1-projectwide-gpu-binding-trace-v1",
    "audit_mode":"READ_ONLY_PROJECTWIDE_GPU_BINDING_ERROR_AND_COMMAND_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "failed_command_sha_exact":True,
        "failed_guard_rc_1":True,
        "rerun_forbidden":True,
        "wrapper_fail_json_exact":True,
        "requested_physical_gpu_id_3":str(options.get("--physical-gpu-id"))=="3",
        "command_cuda_visible_devices_exact_3":command_cuda_exact,
        "physical_gpu3_present":physical_gpu3_present,
        "exact_error_source_site_found_projectwide":exact_source_site_found,
        "exact_error_source_mentions_cuda_visible_devices":source_mentions_cuda,
        "exact_error_source_mentions_requested_gpu":source_mentions_requested,
        "partial_real_artifact_absent":
            (failure.get("checks") or {}).get("partial_real_artifact_found") is False,
        "wave3_continuation_absent":
            (failure.get("checks") or {}).get("wave3_continuation_found") is False,
        "cuda_hidden_for_audit":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "command":{
        "path":str(COMMAND),
        "sha256":sha(COMMAND),
        "physical_gpu_id":options.get("--physical-gpu-id"),
        "cuda_visible_devices_values":cuda_values,
        "cuda_visible_devices_exact_3":command_cuda_exact,
    },
    "exact_error_source_sites":reason_sites,
    "error_function_symbols":sorted(symbols),
    "projectwide_error_function_call_references":refs,
    "wrapper_gpu_related":wrapper_gpu,
    "formal_runner_gpu_related":formal_gpu,
    "gpu_inventory":gpu_inventory,
    "gpu_inventory_raw":GPU_QUERY.read_text(encoding="utf-8",errors="ignore"),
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
print("EXACT_ERROR_SOURCE_SITE_COUNT="+str(len(d["exact_error_source_sites"])))
print(
    "ERROR_FUNCTION_SYMBOLS="
    +json.dumps(d["error_function_symbols"])
)
print(
    "ERROR_FUNCTION_CALL_REFERENCE_COUNT="
    +str(len(d["projectwide_error_function_call_references"]))
)

for row in d["gpu_inventory"]:
    print(
        "GPU_INVENTORY "
        f"index={row['index']} uuid={row['uuid']} name={row['name']}"
    )

for row in d["exact_error_source_sites"]:
    print(
        "GPU_ERROR_SOURCE "
        f"path={row['path']} line={row['line']} "
        f"class={row['class']} function={row['function']} "
        f"statement={row['statement'].replace(chr(10),' ')[:6000]}"
    )
    for cond in row["conditions"]:
        print(
            "GPU_ERROR_CONDITION "
            f"path={row['path']} line={cond['line']} "
            f"test={cond['test'].replace(chr(10),' ')[:6000]}"
        )

for row in d["projectwide_error_function_call_references"][:50]:
    print(
        "GPU_ERROR_CALL_REF "
        f"path={row['path']} line={row['line']} symbol={row['symbol']} "
        f"call={row['call'].replace(chr(10),' ')[:6000]}"
    )

for row in d["wrapper_gpu_related"]["imports"]:
    print(
        "WRAPPER_GPU_IMPORT "
        f"line={row['line']} module={row['module']} "
        f"names={json.dumps(row['names'])}"
    )

for row in d["wrapper_gpu_related"]["rows"]:
    print(
        "WRAPPER_GPU_USAGE "
        f"line={row['line']} kind={row['kind']} "
        f"raw={row['raw'].replace(chr(10),' ')[:6000]}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R2_R1_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_PROJECTWIDE_GPU_BINDING_ERROR_AND_COMMAND_AUDIT"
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
'^(NEXT_ACTION|CHECK |REQUESTED_PHYSICAL_GPU_ID|COMMAND_CUDA_VISIBLE_DEVICES_VALUES|COMMAND_CUDA_VISIBLE_DEVICES_EXACT_3|GPU_INVENTORY_COUNT|EXACT_ERROR_SOURCE_SITE_COUNT|ERROR_FUNCTION_SYMBOLS|ERROR_FUNCTION_CALL_REFERENCE_COUNT|GPU_INVENTORY |GPU_ERROR_SOURCE |GPU_ERROR_CONDITION |GPU_ERROR_CALL_REF |WRAPPER_GPU_IMPORT |WRAPPER_GPU_USAGE )' \
    "$DETAILS" || true

  echo "GPU_QUERY=$GPU_QUERY"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
