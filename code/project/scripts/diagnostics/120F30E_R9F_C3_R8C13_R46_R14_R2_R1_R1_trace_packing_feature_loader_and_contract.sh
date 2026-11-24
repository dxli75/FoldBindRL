#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_packing_feature_loader_${STAMP}"
REPORT="$OUT/r46_r14_r2_r1_r1_trace.json"
DETAILS="$OUT/r46_r14_r2_r1_r1_details.txt"
ENVFILE="$OUT/r46_r14_packing_feature.env"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R14R1R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R1_R1_resolve_intermediate_wave_and_inventory_semantics_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R14R1R1:-}" ] && [ -d "$LATEST_R14R1R1" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"

R14_REPORT="$LATEST_R14R1R1/r46_r14_r1_r1_lineage_inventory.json"
R14_ENV="$LATEST_R14R1R1/r46_r14_exact_runner_mapping.env"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R14_REPORT" "$R14_ENV" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$R14_REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 runner mapping is not ready")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R14_REPORT" "$R14_ENV" "$CONT_RUNNER" "$OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import shlex
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R14_REPORT=pathlib.Path(sys.argv[2]).resolve()
R14_ENV=pathlib.Path(sys.argv[3]).resolve()
RUNNER=pathlib.Path(sys.argv[4]).resolve()
OUT=pathlib.Path(sys.argv[5]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_env(path:pathlib.Path)->dict[str,str]:
    result={}
    for line in path.read_text(encoding="utf-8").splitlines():
        line=line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key,value=line.split("=",1)
        value=value.strip()
        if len(value)>=2 and value[0]==value[-1]=="'":
            value=value[1:-1].replace("'\"'\"'","'")
        result[key]=value
    return result

def call_name(node:ast.Call)->str:
    f=node.func
    if isinstance(f,ast.Name):
        return f.id
    if isinstance(f,ast.Attribute):
        parts=[]
        cur=f
        while isinstance(cur,ast.Attribute):
            parts.append(cur.attr)
            cur=cur.value
        if isinstance(cur,ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def source_segment(source:str,node:ast.AST)->str:
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def expr_contains_arg_or_names(node:ast.AST,dest:str,names:set[str])->bool:
    for child in ast.walk(node):
        if (
            isinstance(child,ast.Attribute)
            and isinstance(child.value,ast.Name)
            and child.value.id=="args"
            and child.attr==dest
        ):
            return True
        if isinstance(child,ast.Name) and child.id in names:
            return True
    return False

def assigned_names(node:ast.AST)->set[str]:
    result=set()
    if isinstance(node,ast.Assign):
        targets=node.targets
    elif isinstance(node,ast.AnnAssign):
        targets=[node.target]
    else:
        return result
    for target in targets:
        for child in ast.walk(target):
            if isinstance(child,ast.Name):
                result.add(child.id)
    return result

def module_path(module_name:str)->pathlib.Path|None:
    base=P/"src"/pathlib.Path(*module_name.split("."))
    py=base.with_suffix(".py")
    init=base/"__init__.py"
    if py.exists():
        return py.resolve()
    if init.exists():
        return init.resolve()
    return None

def parse_module(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    return source,ast.parse(source)

def import_map(tree:ast.AST):
    result={}
    for node in getattr(tree,"body",[]):
        if isinstance(node,ast.ImportFrom) and node.module:
            for alias in node.names:
                result[alias.asname or alias.name]=(node.module,alias.name)
    return result

def local_defs(tree:ast.AST):
    return {
        node.name:node
        for node in getattr(tree,"body",[])
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
    }

def constants(tree:ast.AST):
    result={}
    for node in getattr(tree,"body",[]):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        try:
            value=ast.literal_eval(node.value)
        except Exception:
            continue
        if not isinstance(value,str):
            continue
        for target in targets:
            if isinstance(target,ast.Name):
                result[target.id]=value
    return result

def resolve_constant_in_module(
    module_file:pathlib.Path,
    name:str,
    visited:set[tuple[str,str]]|None=None,
):
    visited=visited or set()
    key=(str(module_file),name)
    if key in visited:
        return None,None
    visited.add(key)

    source,tree=parse_module(module_file)
    const=constants(tree)
    if name in const:
        return const[name],f"{module_file}:{name}"

    imports=import_map(tree)
    if name in imports:
        module_name,original=imports[name]
        child=module_path(module_name)
        if child is not None:
            return resolve_constant_in_module(child,original,visited)
    return None,None

def contracts_from_function(
    module_file:pathlib.Path,
    fn_name:str,
    depth:int=0,
    visited:set[tuple[str,str]]|None=None,
):
    visited=visited or set()
    key=(str(module_file),fn_name)
    if key in visited or depth>5:
        return [],[]
    visited.add(key)

    source,tree=parse_module(module_file)
    defs=local_defs(tree)
    imports=import_map(tree)
    fn=defs.get(fn_name)
    if fn is None:
        return [],[]

    contracts=[]
    traces=[]

    # Direct load_content_addressed(..., contract_expr).
    for call in ast.walk(fn):
        if not isinstance(call,ast.Call):
            continue
        cname=call_name(call)
        if not cname.endswith("load_content_addressed"):
            continue
        if len(call.args)<2:
            continue
        contract_node=call.args[1]
        expr=source_segment(source,contract_node)
        value=None
        resolution=None
        if isinstance(contract_node,ast.Constant) and isinstance(contract_node.value,str):
            value=contract_node.value
            resolution=f"{module_file}:{fn_name}:literal"
        elif isinstance(contract_node,ast.Name):
            value,resolution=resolve_constant_in_module(
                module_file,contract_node.id
            )
        if value:
            contracts.append({
                "contract":value,
                "resolution":resolution,
                "module":str(module_file),
                "function":fn_name,
                "line":getattr(call,"lineno",None),
                "call_source":source_segment(source,call),
            })
        traces.append({
            "module":str(module_file),
            "function":fn_name,
            "line":getattr(call,"lineno",None),
            "call_name":cname,
            "contract_expr":expr,
            "resolved_contract":value,
        })

    # Recurse into local/imported helpers used by this function.
    for call in ast.walk(fn):
        if not isinstance(call,ast.Call):
            continue
        cname=call_name(call)
        short=cname.split(".")[-1] if cname else ""
        child_file=None
        child_fn=None
        if short in defs:
            child_file=module_file
            child_fn=short
        elif short in imports:
            module_name,original=imports[short]
            child_file=module_path(module_name)
            child_fn=original
        if child_file is None or child_fn is None:
            continue
        child_contracts,child_traces=contracts_from_function(
            child_file,child_fn,depth+1,visited
        )
        contracts.extend(child_contracts)
        traces.extend(child_traces)

    return contracts,traces

r14=obj(R14_REPORT)
env=load_env(R14_ENV)

runner_source,runner_tree=parse_module(RUNNER)
runner_imports=import_map(runner_tree)
runner_defs=local_defs(runner_tree)

# Resolve argparse dest.
packing_cli=None
for call in ast.walk(runner_tree):
    if not isinstance(call,ast.Call):
        continue
    if not (
        isinstance(call.func,ast.Attribute)
        and call.func.attr=="add_argument"
    ):
        continue
    args=[]
    for arg in call.args:
        try:
            args.append(ast.literal_eval(arg))
        except Exception:
            args.append(source_segment(runner_source,arg))
    if "--packing-feature-artifact" not in args:
        continue
    kwargs={}
    for kw in call.keywords:
        try:
            kwargs[kw.arg]=ast.literal_eval(kw.value)
        except Exception:
            kwargs[kw.arg]=source_segment(runner_source,kw.value)
    if packing_cli is not None:
        raise RuntimeError("packing-feature CLI option declared multiple times")
    packing_cli={"line":call.lineno,"args":args,"kwargs":kwargs}

if packing_cli is None:
    raise RuntimeError("--packing-feature-artifact CLI option not found")

dest=packing_cli["kwargs"].get("dest") or "packing_feature_artifact"

main=runner_defs.get("main")
if main is None:
    raise RuntimeError("runner main() not found")

# Simple intra-main taint propagation.
tainted_names=set()
changed=True
while changed:
    changed=False
    for node in ast.walk(main):
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        if node.value is None:
            continue
        if expr_contains_arg_or_names(node.value,dest,tainted_names):
            new_names=assigned_names(node)-tainted_names
            if new_names:
                tainted_names.update(new_names)
                changed=True

tainted_assignments=[]
tainted_calls=[]
for node in ast.walk(main):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        if node.value is not None and expr_contains_arg_or_names(
            node.value,dest,tainted_names
        ):
            tainted_assignments.append({
                "line":node.lineno,
                "source":source_segment(runner_source,node),
                "targets":sorted(assigned_names(node)),
            })
    if isinstance(node,ast.Call) and expr_contains_arg_or_names(
        node,dest,tainted_names
    ):
        tainted_calls.append({
            "line":node.lineno,
            "call_name":call_name(node),
            "source":source_segment(runner_source,node),
        })

helper_roots=[]
for row in tainted_calls:
    short=row["call_name"].split(".")[-1] if row["call_name"] else ""
    if short in runner_defs:
        helper_roots.append({
            "module":str(RUNNER),
            "function":short,
            "source":"RUNNER_LOCAL_FUNCTION",
            "call_line":row["line"],
        })
    elif short in runner_imports:
        module_name,original=runner_imports[short]
        path=module_path(module_name)
        if path:
            helper_roots.append({
                "module":str(path),
                "function":original,
                "source":f"IMPORTED:{module_name}",
                "call_line":row["line"],
            })

unique_helpers=[]
seen=set()
for row in helper_roots:
    key=(row["module"],row["function"])
    if key in seen:
        continue
    seen.add(key)
    unique_helpers.append(row)

contract_evidence=[]
loader_traces=[]
for row in unique_helpers:
    c,t=contracts_from_function(
        pathlib.Path(row["module"]),
        row["function"],
    )
    contract_evidence.extend(c)
    loader_traces.extend(t)

# Include main itself in case arg is passed directly through a generic loader.
c,t=contracts_from_function(RUNNER,"main")
contract_evidence.extend(c)
loader_traces.extend(t)

# Static project references to the arg/dest.
source_refs=[]
for root in (P/"src",P/"scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        try:
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if (
            "packing_feature_artifact" not in text
            and "--packing-feature-artifact" not in text
        ):
            continue
        lines=text.splitlines()
        hit_lines=[
            i for i,line in enumerate(lines,1)
            if (
                "packing_feature_artifact" in line
                or "--packing-feature-artifact" in line
            )
        ]
        source_refs.append({
            "path":str(path.resolve()),
            "hit_lines":hit_lines[:50],
        })

normalized=defaultdict(list)
for row in contract_evidence:
    value=row.get("contract")
    if isinstance(value,str) and value:
        normalized[value].append(row)

# Restrict to contracts actually encountered on tainted helper path when
# possible. If main recursion picked up unrelated contracts, prioritize loader
# traces whose function/module belongs to a tainted helper root.
helper_keys={
    (row["module"],row["function"])
    for row in unique_helpers
}
tainted_contract_names={
    row["contract"]
    for row in contract_evidence
    if (
        row.get("module"),row.get("function")
    ) in helper_keys
    and isinstance(row.get("contract"),str)
}
if len(tainted_contract_names)==1:
    contract_names=sorted(tainted_contract_names)
else:
    # Fallback: packing/feature-looking contracts among all traced loader calls.
    contract_names=sorted({
        value for value in normalized
        if (
            "packing" in value.lower()
            or "feature" in value.lower()
        )
    })

required_contract=contract_names[0] if len(contract_names)==1 else None

candidate_rows=[]
if required_contract:
    for scan_root in (P/"cache",P/"data",P/"outputs"):
        if not scan_root.exists():
            continue
        for path in scan_root.rglob("*.json"):
            try:
                if path.stat().st_size>50_000_000:
                    continue
                d=json.loads(path.read_text(encoding="utf-8"))
            except Exception:
                continue
            if not isinstance(d,dict) or d.get("contract")!=required_contract:
                continue
            file_sha=sha(path)
            stem_sha=bool(re.fullmatch(r"[0-9a-f]{64}",path.stem))
            candidate_rows.append({
                "path":str(path.resolve()),
                "file_sha256":file_sha,
                "path_stem":path.stem,
                "content_addressed_exact":
                    (not stem_sha) or path.stem==file_sha,
                "target_id":d.get("target_id"),
                "cycle_id":d.get("cycle_id"),
                "run_id":d.get("run_id"),
            })

# Prior actual command/env mentions.
mention_paths=defaultdict(list)
patterns=(
    re.compile(
        r"--packing-feature-artifact(?:=|\s+)"
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
    re.compile(
        r"(?:PACKING_FEATURE_ARTIFACT|R14_PACKING_FEATURE_ARTIFACT)="
        r"(?P<path>'[^']+'|\"[^\"]+\"|\S+)"
    ),
)
for root in (P/"outputs"/"diagnostics",P/"scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file() or path.suffix.lower() not in {
            ".txt",".log",".env",".sh",".json",".out"
        }:
            continue
        try:
            if path.stat().st_size>8_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        for pat in patterns:
            for m in pat.finditer(text):
                raw=m.group("path").strip().strip("'\"")
                p=pathlib.Path(raw)
                if p.is_absolute() and p.exists():
                    mention_paths[str(p.resolve())].append(str(path.resolve()))

for row in candidate_rows:
    row["prior_mention_count"]=len(mention_paths.get(row["path"],[]))
    row["prior_mention_sources"]=sorted(set(
        mention_paths.get(row["path"],[])
    ))[:20]

exact_candidates=[
    row for row in candidate_rows
    if row["content_addressed_exact"]
]
mentioned=[
    row for row in exact_candidates
    if row["prior_mention_count"]>0
]

selected=None
resolution_method="NOT_RESOLVED"
if required_contract and len(mentioned)==1:
    selected=mentioned[0]
    resolution_method="UNIQUE_EXACT_CONTRACT_CANDIDATE_WITH_PRIOR_REAL_CLI_ENV_MENTION"
elif required_contract and len(exact_candidates)==1:
    selected=exact_candidates[0]
    resolution_method="UNIQUE_PROJECT_CONTENT_ADDRESSED_ARTIFACT_FOR_TRACED_CONTRACT"

resolved=selected is not None

env_path=OUT/"r46_r14_packing_feature.env"
if resolved:
    env_path.write_text(
        "R14_PACKING_FEATURE_ARTIFACT="
        +shlex.quote(selected["path"])+"\n"
        +"R14_PACKING_FEATURE_ARTIFACT_SHA256="
        +shlex.quote(selected["file_sha256"])+"\n"
        +"R14_PACKING_FEATURE_CONTRACT="
        +shlex.quote(required_contract)+"\n",
        encoding="utf-8",
    )
else:
    env_path.write_text(
        "R14_PACKING_FEATURE_ARTIFACT_UNRESOLVED=true\n",
        encoding="utf-8",
    )

report={
    "contract":"r46-r14-r2-r1-r1-packing-feature-loader-trace-v1",
    "audit_mode":"STATIC_AST_DATAFLOW_AND_CONTRACT_TRACE_NO_RUNNER_NO_GPU_NO_WRITE",
    "packing_cli":packing_cli,
    "packing_arg_dest":dest,
    "tainted_local_names":sorted(tainted_names),
    "tainted_assignments":tainted_assignments,
    "tainted_calls":tainted_calls,
    "helper_roots":unique_helpers,
    "loader_traces":loader_traces,
    "contract_evidence":dict(normalized),
    "resolved_contract_names":contract_names,
    "required_contract":required_contract,
    "project_source_references":source_refs,
    "contract_candidate_count":len(candidate_rows),
    "candidate_rows":candidate_rows,
    "resolution_method":resolution_method,
    "packing_feature_artifact_resolved":resolved,
    "selected_candidate":selected,
    "packing_feature_env":str(env_path),
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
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

print("PACKING_ARG_DEST="+d["packing_arg_dest"])
print("TAINTED_LOCAL_NAMES="+",".join(d["tainted_local_names"]))
print("TAINTED_CALL_COUNT="+str(len(d["tainted_calls"])))
print("HELPER_ROOT_COUNT="+str(len(d["helper_roots"])))
print("LOADER_TRACE_COUNT="+str(len(d["loader_traces"])))
print("RESOLVED_CONTRACT_COUNT="+str(len(d["resolved_contract_names"])))
print("RESOLVED_CONTRACT_NAMES="+",".join(d["resolved_contract_names"]))
print("REQUIRED_CONTRACT="+str(d["required_contract"]))
print("CONTRACT_CANDIDATE_COUNT="+str(d["contract_candidate_count"]))
print("RESOLUTION_METHOD="+d["resolution_method"])
print(
    "PACKING_FEATURE_ARTIFACT_RESOLVED="
    +str(bool(d["packing_feature_artifact_resolved"])).lower()
)

for row in d["tainted_calls"][:12]:
    print(
        "TAINTED_CALL "
        f"line={row['line']} call={row['call_name']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
for row in d["helper_roots"][:12]:
    print(
        "HELPER "
        f"module={row['module']} function={row['function']} "
        f"source={row['source']} call_line={row['call_line']}"
    )
for row in d["loader_traces"][:12]:
    print(
        "LOADER_TRACE "
        f"module={row['module']} function={row['function']} "
        f"line={row['line']} call={row['call_name']} "
        f"contract_expr={row['contract_expr']} "
        f"resolved_contract={row['resolved_contract']}"
    )

selected=d.get("selected_candidate")
if isinstance(selected,dict):
    print("PACKING_FEATURE_ARTIFACT="+selected["path"])
    print("PACKING_FEATURE_ARTIFACT_SHA256="+selected["file_sha256"])
    print(
        "PACKING_FEATURE_PRIOR_MENTION_COUNT="
        +str(selected["prior_mention_count"])
    )
elif d["candidate_rows"]:
    for row in d["candidate_rows"][:5]:
        print(
            "TOP_CANDIDATE "
            f"path={row['path']} sha={row['file_sha256']} "
            f"content_addressed_exact={str(bool(row['content_addressed_exact'])).lower()} "
            f"prior_mentions={row['prior_mention_count']}"
        )
PY

RESOLVED="$(
  grep '^PACKING_FEATURE_ARTIFACT_RESOLVED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
CONTRACT_COUNT="$(
  grep '^RESOLVED_CONTRACT_COUNT=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$RESOLVED" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R1_R1_PACKING_FEATURE_LOADER_TRACED_AND_ARTIFACT_RESOLVED"
  elif [ "$CONTRACT_COUNT" = "1" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R1_R1_PACKING_FEATURE_LOADER_AND_CONTRACT_TRACED_ARTIFACT_STILL_AMBIGUOUS"
  else
    echo "CLASSIFICATION=R46_R14_R2_R1_R1_PACKING_FEATURE_LOADER_CONTRACT_NOT_YET_UNIQUELY_TRACED"
  fi

  echo "AUDIT_MODE=STATIC_AST_DATAFLOW_AND_CONTRACT_TRACE_NO_RUNNER_NO_GPU_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PACKING_ARG_DEST|TAINTED_LOCAL_NAMES|TAINTED_CALL_COUNT|HELPER_ROOT_COUNT|LOADER_TRACE_COUNT|RESOLVED_CONTRACT_COUNT|RESOLVED_CONTRACT_NAMES|REQUIRED_CONTRACT|CONTRACT_CANDIDATE_COUNT|RESOLUTION_METHOD|PACKING_FEATURE_ARTIFACT_RESOLVED|TAINTED_CALL|HELPER|LOADER_TRACE|PACKING_FEATURE_ARTIFACT|PACKING_FEATURE_ARTIFACT_SHA256|PACKING_FEATURE_PRIOR_MENTION_COUNT|TOP_CANDIDATE)' \
    "$DETAILS" || true

  if [ "$RESOLVED" = "true" ]; then
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=true"
    echo "NEXT=R46_R14_R2_R2_RESUME_FULL_RUNTIME_FREEZE_WITH_RESOLVED_PACKING_FEATURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R1_STATUS=PASS"
  else
    echo "R46_R14_PACKING_FEATURE_ARTIFACT_READY=false"
    echo "NEXT=R46_R14_R2_R1_R2_READ_ONLY_FOLLOW_TRACED_HELPER_OR_GENERATOR_PROVENANCE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R1_STATUS=FAIL"
  fi

  echo "PACKING_FEATURE_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$RESOLVED" = "true" ]
