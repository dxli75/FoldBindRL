#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R2_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_candidate_ledger_resolution_${STAMP}"
REPORT="$OUT/r46_r14_r2_r2_r1_candidate_ledger.json"
DETAILS="$OUT/r46_r14_r2_r2_r1_details.txt"
ENVFILE="$OUT/r46_r14_candidate_ledger.env"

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
LATEST_PACKING_FEATURE="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R2_parameter_precise_packing_feature_resolution_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R14R1R1:-}" ] && [ -d "$LATEST_R14R1R1" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PACKING_FEATURE:-}" ] && [ -d "$LATEST_PACKING_FEATURE" ] \
  || fail 2 "R46_R14_R2_R1_R2_RUN_DIR_NOT_FOUND"

R14_REPORT="$LATEST_R14R1R1/r46_r14_r1_r1_lineage_inventory.json"
R14_ENV="$LATEST_R14R1R1/r46_r14_exact_runner_mapping.env"
PACKING_FEATURE_REPORT="$LATEST_PACKING_FEATURE/r46_r14_r2_r1_r2_resolution.json"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R14_REPORT" "$R14_ENV" "$PACKING_FEATURE_REPORT" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$R14_REPORT" "$PACKING_FEATURE_REPORT" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
p=json.load(open(sys.argv[2]))
if not r.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 runner mapping is not ready")
if not p.get("packing_feature_artifact_resolved"):
    raise SystemExit("R14_R2_R1_R2 packing feature is not resolved")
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

LEDGER_CONTRACT="interleaved-terminal-candidate-ledger-v1"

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

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def call_name(call):
    f=call.func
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

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for v in x.values():
            yield from walk(v)
    elif isinstance(x,list):
        for v in x:
            yield from walk(v)

def recursive_values(doc:Any,key:str):
    return [
        row[key]
        for row in walk(doc)
        if isinstance(row,dict) and row.get(key) is not None
    ]

def root_ids(doc:Any):
    return {
        str(row["root_id"])
        for row in walk(doc)
        if isinstance(row,dict) and row.get("root_id")
    }

def project_module_path(module_name):
    base=P/"src"/pathlib.Path(*module_name.split("."))
    py=base.with_suffix(".py")
    init=base/"__init__.py"
    if py.exists():
        return py.resolve()
    if init.exists():
        return init.resolve()
    return None

def resolve_string_constant_from_file(
    source_path:pathlib.Path,
    name:str,
    visited=None,
):
    visited=visited or set()
    key=(str(source_path),name)
    if key in visited:
        return None,None
    visited.add(key)

    source_text=source_path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source_text)

    # Direct literal constant.
    for node in tree.body:
        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        if not any(isinstance(t,ast.Name) and t.id==name for t in targets):
            continue
        try:
            value=ast.literal_eval(node.value)
        except Exception:
            continue
        if isinstance(value,str):
            return value,f"{source_path}:{name}"

    # Follow project-local `from module import CONSTANT`.
    for node in tree.body:
        if not isinstance(node,ast.ImportFrom) or not node.module:
            continue
        for alias in node.names:
            local_name=alias.asname or alias.name
            if local_name!=name:
                continue
            child=project_module_path(node.module)
            if child is None:
                continue
            return resolve_string_constant_from_file(
                child,
                alias.name,
                visited,
            )

    return None,None

def resolve_runner_constant(tree,name):
    value,source=resolve_string_constant_from_file(
        RUNNER,
        name,
    )
    return value,source

r14=obj(R14_REPORT)
env=load_env(R14_ENV)

source_wave_path=pathlib.Path(env["R14_SOURCE_WAVE_MANIFEST"]).resolve()
workplan_path=pathlib.Path(env["R14_SEARCH_WORKPLAN"]).resolve()
backup_commit_path=pathlib.Path(env["R14_BACKUP_COMMIT"]).resolve()

for path in (source_wave_path,workplan_path,backup_commit_path):
    if not path.exists():
        raise RuntimeError(f"lineage input missing: {path}")

wave=obj(source_wave_path)
workplan=obj(workplan_path)
backup=obj(backup_commit_path)

target_id=str(wave.get("target_id"))
cycle_id=str(wave.get("cycle_id"))
run_id=str(wave.get("run_id"))
current_roots=root_ids(backup)
if len(current_roots)!=10:
    raise RuntimeError(f"current continuation root count={len(current_roots)}")

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

# Find candidate-ledger load_content_addressed call by exact contract.
ledger_load_calls=[]
for call in ast.walk(runner_tree):
    if not isinstance(call,ast.Call):
        continue
    if not call_name(call).endswith("load_content_addressed"):
        continue
    if len(call.args)<2:
        continue
    cnode=call.args[1]
    contract=None
    contract_resolution_source=None
    if isinstance(cnode,ast.Constant) and isinstance(cnode.value,str):
        contract=cnode.value
        contract_resolution_source=f"{RUNNER}:literal:{call.lineno}"
    elif isinstance(cnode,ast.Name):
        contract,contract_resolution_source=resolve_runner_constant(
            runner_tree,
            cnode.id,
        )
    if contract!=LEDGER_CONTRACT:
        continue
    ledger_load_calls.append({
        "line":call.lineno,
        "path_expr":src(runner_source,call.args[0]),
        "contract_expr":src(runner_source,cnode),
        "contract_resolution_source":contract_resolution_source,
        "source":src(runner_source,call),
        "path_node":call.args[0],
    })

if len(ledger_load_calls)!=1:
    raise RuntimeError(f"candidate ledger loader count={len(ledger_load_calls)}")

ledger_loader=ledger_load_calls[0]
path_expr_node=ledger_loader["path_node"]

main=next(
    (
        node for node in runner_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if main is None:
    raise RuntimeError("runner main() absent")

# Backward dependency trace for loader path expression.
assignments=defaultdict(list)
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)) or node.value is None:
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    names=[]
    for target in targets:
        for child in ast.walk(target):
            if isinstance(child,ast.Name):
                names.append(child.id)
    for name in names:
        assignments[name].append({
            "line":node.lineno,
            "expr_node":node.value,
            "source":src(runner_source,node),
        })

start_names={
    child.id
    for child in ast.walk(path_expr_node)
    if isinstance(child,ast.Name)
}
dependency_trace=[]
queue=list(sorted(start_names))
seen=set()

while queue:
    name=queue.pop(0)
    if name in seen:
        continue
    seen.add(name)
    for row in assignments.get(name,[]):
        expr=row["expr_node"]
        deps=sorted({
            child.id
            for child in ast.walk(expr)
            if isinstance(child,ast.Name)
            and child.id!=name
        })
        arg_refs=sorted({
            child.attr
            for child in ast.walk(expr)
            if (
                isinstance(child,ast.Attribute)
                and isinstance(child.value,ast.Name)
                and child.value.id=="args"
            )
        })
        wave_keys=[]
        for child in ast.walk(expr):
            if not isinstance(child,ast.Subscript):
                continue
            if not isinstance(child.value,ast.Name) or child.value.id!="wave":
                continue
            try:
                key=ast.literal_eval(child.slice)
            except Exception:
                key=src(runner_source,child.slice)
            wave_keys.append(str(key))
        dependency_trace.append({
            "name":name,
            "line":row["line"],
            "source":row["source"],
            "dependencies":deps,
            "args_refs":arg_refs,
            "wave_keys":sorted(set(wave_keys)),
        })
        for dep in deps:
            if dep not in seen and dep in assignments:
                queue.append(dep)

# Collect all ledger-keyed evidence in source wave.
wave_ledger_evidence=[]
for row in walk(wave):
    if not isinstance(row,dict):
        continue
    for key,value in row.items():
        if "ledger" in str(key).lower():
            wave_ledger_evidence.append({"key":str(key),"value":value})

# Direct path candidates mentioned by dependency trace or wave ledger fields.
direct_paths=set()
path_regex=re.compile(r"(/[^'\"\s]+\.json)")
for row in dependency_trace:
    for match in path_regex.findall(row["source"]):
        p=pathlib.Path(match)
        if p.exists():
            direct_paths.add(str(p.resolve()))
for item in wave_ledger_evidence:
    value=item["value"]
    if isinstance(value,str):
        p=pathlib.Path(value)
        if p.is_absolute() and p.exists():
            direct_paths.add(str(p.resolve()))

# Exact-contract scan.
candidate_rows=[]
seen_paths=set()
for scan_root in (P/"cache",P/"data",P/"outputs"):
    if not scan_root.exists():
        continue
    for path in scan_root.rglob("*.json"):
        path=path.resolve()
        if path in seen_paths:
            continue
        seen_paths.add(path)
        try:
            if path.stat().st_size>50_000_000:
                continue
            d=json.loads(path.read_text(encoding="utf-8"))
        except Exception:
            continue
        if not isinstance(d,dict) or d.get("contract")!=LEDGER_CONTRACT:
            continue

        file_sha=sha(path)
        stem_sha=bool(re.fullmatch(r"[0-9a-f]{64}",path.stem))
        content_addressed_exact=(not stem_sha) or path.stem==file_sha

        targets={
            str(x) for x in recursive_values(d,"target_id")
            if x is not None
        }
        cycles={
            str(x) for x in recursive_values(d,"cycle_id")
            if x is not None
        }
        runs={
            str(x) for x in recursive_values(d,"run_id")
            if x is not None
        }

        target_ok=(not targets) or targets=={target_id}
        cycle_ok=(not cycles) or cycles=={cycle_id}
        run_ok=(not runs) or runs=={run_id}

        issued_count=None
        for key in ("issued_count","issued_candidate_count","candidate_count"):
            value=d.get(key)
            if isinstance(value,int):
                issued_count=value
                break
        if issued_count is None:
            for key in ("issued_candidate_ids","issued_ids","candidate_ids"):
                value=d.get(key)
                if isinstance(value,list):
                    issued_count=len(value)
                    break

        candidate_rows.append({
            "path":str(path),
            "file_sha256":file_sha,
            "path_stem":path.stem,
            "content_addressed_exact":content_addressed_exact,
            "target_values":sorted(targets),
            "cycle_values":sorted(cycles),
            "run_values":sorted(runs),
            "target_ok":target_ok,
            "cycle_ok":cycle_ok,
            "run_ok":run_ok,
            "issued_count":issued_count,
            "root_count":len(root_ids(d)),
            "direct_source_path_match":str(path) in direct_paths,
        })

candidate_rows.sort(key=lambda x:x["path"])
eligible=[
    row for row in candidate_rows
    if row["content_addressed_exact"]
    and row["target_ok"]
    and row["cycle_ok"]
    and row["run_ok"]
]
direct_eligible=[row for row in eligible if row["direct_source_path_match"]]

selected=None
resolution_method="NOT_UNIQUELY_RESOLVED"

if len(direct_eligible)==1:
    selected=direct_eligible[0]
    resolution_method="UNIQUE_RUNNER_OR_WAVE_DIRECT_LEDGER_PATH"
elif len(eligible)==1:
    selected=eligible[0]
    resolution_method="UNIQUE_EXACT_LEDGER_CONTRACT_RUN_IDENTITY_ARTIFACT"

resolved=selected is not None

env_path=OUT/"r46_r14_candidate_ledger.env"
if resolved:
    env_path.write_text(
        "R14_CANDIDATE_LEDGER="
        +shlex.quote(selected["path"])+"\n"
        +"R14_CANDIDATE_LEDGER_SHA256="
        +shlex.quote(selected["file_sha256"])+"\n"
        +"R14_CANDIDATE_LEDGER_CONTRACT="
        +shlex.quote(LEDGER_CONTRACT)+"\n",
        encoding="utf-8",
    )
else:
    env_path.write_text(
        "R14_CANDIDATE_LEDGER_UNRESOLVED=true\n",
        encoding="utf-8",
    )

report={
    "contract":"r46-r14-r2-r2-r1-candidate-ledger-resolution-v1",
    "audit_mode":"STATIC_RUNNER_LEDGER_PATH_TRACE_AND_EXACT_CONTRACT_SCAN_NO_SEARCH_NO_GPU_NO_WRITE",
    "ledger_contract":LEDGER_CONTRACT,
    "ledger_loader_line":ledger_loader["line"],
    "ledger_loader_path_expr":ledger_loader["path_expr"],
    "ledger_contract_expr":ledger_loader["contract_expr"],
    "ledger_contract_resolution_source":
        ledger_loader["contract_resolution_source"],
    "ledger_loader_source":ledger_loader["source"],
    "loader_start_names":sorted(start_names),
    "dependency_trace":dependency_trace,
    "wave_ledger_evidence":wave_ledger_evidence,
    "target_id":target_id,
    "cycle_id":cycle_id,
    "run_id":run_id,
    "candidate_count":len(candidate_rows),
    "eligible_candidate_count":len(eligible),
    "direct_path_candidate_count":len(direct_eligible),
    "candidate_rows":candidate_rows,
    "resolution_method":resolution_method,
    "candidate_ledger_resolved":resolved,
    "selected_candidate":selected,
    "candidate_ledger_env":str(env_path),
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

print("LEDGER_CONTRACT="+d["ledger_contract"])
print("LEDGER_LOADER_LINE="+str(d["ledger_loader_line"]))
print("LEDGER_LOADER_PATH_EXPR="+d["ledger_loader_path_expr"])
print("LEDGER_CONTRACT_EXPR="+d["ledger_contract_expr"])
print(
    "LEDGER_CONTRACT_RESOLUTION_SOURCE="
    +str(d["ledger_contract_resolution_source"])
)
print("LOADER_START_NAMES="+",".join(d["loader_start_names"]))
print("DEPENDENCY_TRACE_COUNT="+str(len(d["dependency_trace"])))
print("WAVE_LEDGER_EVIDENCE_COUNT="+str(len(d["wave_ledger_evidence"])))
print("CANDIDATE_COUNT="+str(d["candidate_count"]))
print("ELIGIBLE_CANDIDATE_COUNT="+str(d["eligible_candidate_count"]))
print("DIRECT_PATH_CANDIDATE_COUNT="+str(d["direct_path_candidate_count"]))
print("RESOLUTION_METHOD="+d["resolution_method"])
print(
    "CANDIDATE_LEDGER_RESOLVED="
    +str(bool(d["candidate_ledger_resolved"])).lower()
)

for row in d["dependency_trace"][:12]:
    print(
        "DEPENDENCY "
        f"name={row['name']} line={row['line']} "
        f"args_refs={','.join(row['args_refs'])} "
        f"wave_keys={','.join(row['wave_keys'])} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

selected=d.get("selected_candidate")
if isinstance(selected,dict):
    print("CANDIDATE_LEDGER="+selected["path"])
    print("CANDIDATE_LEDGER_SHA256="+selected["file_sha256"])
    print("CANDIDATE_LEDGER_ISSUED_COUNT="+str(selected["issued_count"]))
    print("CANDIDATE_LEDGER_ROOT_COUNT="+str(selected["root_count"]))
else:
    for row in d["candidate_rows"][:5]:
        print(
            "TOP_CANDIDATE "
            f"path={row['path']} sha={row['file_sha256']} "
            f"target_ok={str(bool(row['target_ok'])).lower()} "
            f"cycle_ok={str(bool(row['cycle_ok'])).lower()} "
            f"run_ok={str(bool(row['run_ok'])).lower()} "
            f"issued_count={row['issued_count']} "
            f"direct_path={str(bool(row['direct_source_path_match'])).lower()}"
        )

for row in d["wave_ledger_evidence"][:10]:
    print(
        "WAVE_LEDGER_EVIDENCE "
        f"key={row['key']} value={json.dumps(row['value'],sort_keys=True)}"
    )
PY

RESOLVED="$(
  grep '^CANDIDATE_LEDGER_RESOLVED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$RESOLVED" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R2_R1_R1_CANDIDATE_LEDGER_EXACTLY_RESOLVED"
  else
    echo "CLASSIFICATION=R46_R14_R2_R2_R1_R1_CANDIDATE_LEDGER_RESOLUTION_NOT_UNIQUE"
  fi

  echo "AUDIT_MODE=STATIC_RUNNER_LEDGER_PATH_TRACE_AND_EXACT_CONTRACT_SCAN_NO_SEARCH_NO_GPU_NO_WRITE"
  echo "IMPORTED_LEDGER_CONTRACT_RESOLUTION_FIXED=true"
  echo "EXPECTED_LEDGER_LOADER_LINE=259"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(LEDGER_CONTRACT|LEDGER_LOADER_LINE|LEDGER_LOADER_PATH_EXPR|LEDGER_CONTRACT_EXPR|LEDGER_CONTRACT_RESOLUTION_SOURCE|LOADER_START_NAMES|DEPENDENCY_TRACE_COUNT|WAVE_LEDGER_EVIDENCE_COUNT|CANDIDATE_COUNT|ELIGIBLE_CANDIDATE_COUNT|DIRECT_PATH_CANDIDATE_COUNT|RESOLUTION_METHOD|CANDIDATE_LEDGER_RESOLVED|DEPENDENCY|CANDIDATE_LEDGER|CANDIDATE_LEDGER_SHA256|CANDIDATE_LEDGER_ISSUED_COUNT|CANDIDATE_LEDGER_ROOT_COUNT|TOP_CANDIDATE|WAVE_LEDGER_EVIDENCE)' \
    "$DETAILS" || true

  if [ "$RESOLVED" = "true" ]; then
    echo "R46_R14_CANDIDATE_LEDGER_READY=true"
    echo "NEXT=R46_R14_R2_R2_R2_RESUME_RUNTIME_FREEZE_WITH_EXACT_PACKING_FEATURE_AND_LEDGER"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R2_R1_R1_STATUS=PASS"
  else
    echo "R46_R14_CANDIDATE_LEDGER_READY=false"
    echo "NEXT=R46_R14_R2_R2_R1_R2_READ_ONLY_FOLLOW_LEDGER_PATH_DEPENDENCY_OR_GENERATOR"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R2_R1_R1_STATUS=FAIL"
  fi

  echo "CANDIDATE_LEDGER_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$RESOLVED" = "true" ]
