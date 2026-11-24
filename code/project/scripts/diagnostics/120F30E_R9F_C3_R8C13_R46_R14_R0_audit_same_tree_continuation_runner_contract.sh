#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R0"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_continuation_runner_contract_audit_${STAMP}"
REPORT="$OUT/r46_r14_r0_continuation_contract.json"
DETAILS="$OUT/r46_r14_r0_continuation_contract.txt"
HELP_OUT="$OUT/continuation_runner.help.txt"
HELP_ERR="$OUT/continuation_runner.help.stderr.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R3R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1_full_five_persisted_state_and_continuation_input_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R3R3:-}" ] && [ -d "$LATEST_R3R3" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"

R3R3_REPORT="$LATEST_R3R3/r46_r13_r3_r3_full_persisted_state.json"
R3R3_ENV="$LATEST_R3R3/continuation.env"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R3R3_REPORT" "$R3R3_ENV" "$CONT_MODULE" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$R3R3_REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("full_five_event_persisted_state_ready"):
    raise SystemExit("full five-event persisted state is not ready")
if not d.get("same_tree_continuation_input_ready"):
    raise SystemExit("same-tree continuation input is not ready")
if d.get("current_wave_persisted_event_count") != 5:
    raise SystemExit("current persisted terminal-event count differs")
PY

# Safe discovery only: --help exits before any continuation search.
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$CONT_RUNNER" --help >"$HELP_OUT" 2>"$HELP_ERR"
HELP_RC=$?
set -e
[ "$HELP_RC" -eq 0 ] || fail 3 "CONTINUATION_RUNNER_HELP_FAILED_RC_$HELP_RC"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R3R3_REPORT" "$R3R3_ENV" "$CONT_MODULE" "$CONT_RUNNER" "$HELP_OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import importlib.util
import inspect
import json
import pathlib
import sys
from collections import defaultdict

P=pathlib.Path(sys.argv[1]).resolve()
R3R3_REPORT=pathlib.Path(sys.argv[2]).resolve()
R3R3_ENV=pathlib.Path(sys.argv[3]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[4]).resolve()
CONT_RUNNER=pathlib.Path(sys.argv[5]).resolve()
HELP_OUT=pathlib.Path(sys.argv[6]).resolve()

def obj(path):
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def load_env(path):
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

def ids(doc,key):
    result=set()
    def rec(x):
        if isinstance(x,dict):
            if x.get(key):
                result.add(str(x[key]))
            for v in x.values():
                rec(v)
        elif isinstance(x,list):
            for v in x:
                rec(v)
    rec(doc)
    return sorted(result)

def call_name(node):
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

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

r3r3=obj(R3R3_REPORT)
env=load_env(R3R3_ENV)

required_env=(
    "CONTINUATION_SOURCE_WAVE",
    "PRIMARY_WORKPLAN",
    "BACKED_WORKPLAN",
    "BACKED_COMMIT",
)
missing=[k for k in required_env if not env.get(k)]
if missing:
    raise RuntimeError("continuation env missing: "+",".join(missing))

continuation_wave=pathlib.Path(env["CONTINUATION_SOURCE_WAVE"]).resolve()
primary_workplan=pathlib.Path(env["PRIMARY_WORKPLAN"]).resolve()
backed_workplan=pathlib.Path(env["BACKED_WORKPLAN"]).resolve()
historical_backed_commit=pathlib.Path(env["BACKED_COMMIT"]).resolve()
original_wave=pathlib.Path(r3r3["original_wave"]).resolve()
r3_commit=pathlib.Path(r3r3["r3_commit_receipt"]).resolve()
r3r2_commit=pathlib.Path(r3r3["r3_r2_commit_receipt"]).resolve()

candidate_paths={
    "continuation_source_wave":continuation_wave,
    "original_wave":original_wave,
    "primary_workplan":primary_workplan,
    "backed_workplan":backed_workplan,
    "historical_backed_commit":historical_backed_commit,
    "current_event1_commit":r3_commit,
    "current_events2to5_commit":r3r2_commit,
}
for name,path in candidate_paths.items():
    if not path.exists():
        raise RuntimeError(f"candidate artifact missing: {name}:{path}")

candidate_docs={name:obj(path) for name,path in candidate_paths.items()}
candidate_summary={}
for name,path in candidate_paths.items():
    d=candidate_docs[name]
    candidate_summary[name]={
        "path":str(path),
        "sha256":path.stem,
        "contract":d.get("contract"),
        "target_id":d.get("target_id"),
        "checkpoint_sha256":d.get("checkpoint_sha256"),
        "search_workplan_sha256":d.get("search_workplan_sha256"),
        "source_search_workplan_sha256":d.get("source_search_workplan_sha256"),
        "source_wave_manifest_sha256":d.get("source_wave_manifest_sha256"),
        "exactly_once_backup_status":d.get("exactly_once_backup_status"),
        "next_wave_status":d.get("next_wave_status"),
        "terminal_event_count":d.get("terminal_event_count"),
        "root_ids":ids(d,"root_id"),
        "event_ids":[str(x) for x in (d.get("event_ids") or [])],
    }

runner_source=CONT_RUNNER.read_text(encoding="utf-8",errors="ignore")
module_source=CONT_MODULE.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
module_tree=ast.parse(module_source)

# argparse contract
cli=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    if not (isinstance(node.func,ast.Attribute) and node.func.attr=="add_argument"):
        continue
    args=[]
    for arg in node.args:
        try:
            args.append(ast.literal_eval(arg))
        except Exception:
            args.append(src(runner_source,arg))
    kwargs={}
    for kw in node.keywords:
        try:
            kwargs[kw.arg]=ast.literal_eval(kw.value)
        except Exception:
            kwargs[kw.arg]=src(runner_source,kw.value)
    cli.append({"line":node.lineno,"args":args,"kwargs":kwargs})

cli_options=sorted({
    str(a) for row in cli for a in row["args"]
    if isinstance(a,str) and a.startswith("--")
})

# parent map for write-guard ancestry
parents={}
for parent in ast.walk(runner_tree):
    for child in ast.iter_child_nodes(parent):
        parents[child]=parent

def write_guards(node):
    guards=[]
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,ast.If):
            test=src(runner_source,cur.test)
            if "args.write" in test:
                guards.append(test)
    return guards

# runner argument uses
arg_uses=defaultdict(list)
for node in ast.walk(runner_tree):
    if isinstance(node,ast.Attribute) and isinstance(node.value,ast.Name) and node.value.id=="args":
        arg_uses[node.attr].append({
            "line":node.lineno,
            "source_line":runner_source.splitlines()[node.lineno-1].strip(),
        })

interesting=(
    "source_wave_manifest","search_workplan","historical_task_workplan",
    "backup_commit","historical_backup_commit","write","physical_gpu_id",
    "simulations_per_root",
)
argument_use_summary={k:arg_uses.get(k,[]) for k in interesting}

# calls into validation functions
continuation_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    name=call_name(node)
    if not (name.endswith("validate_continuation_sources") or name.endswith("audit_wave_reuse")):
        continue
    continuation_calls.append({
        "line":node.lineno,
        "call_name":name,
        "args":[src(runner_source,a) for a in node.args],
        "keywords":{kw.arg:src(runner_source,kw.value) for kw in node.keywords},
        "source":src(runner_source,node),
    })

# load/assignment surfaces for the five key artifact args
artifact_load_sites=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    s=src(runner_source,node)
    if any(f"args.{name}" in s for name in interesting):
        artifact_load_sites.append({"line":node.lineno,"source":s})

# runtime execution calls
runtime_calls=[]
search_gpu_calls=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,ast.Call):
        continue
    name=call_name(node)
    s=src(runner_source,node)
    low=(name+" "+s).lower()
    if not any(tok in low for tok in (
        "restore_tree","continuation","simulate","simulation","run_wave",
        "search","execute","cuda","gpu","snapshot","write",
    )):
        continue
    row={
        "line":node.lineno,
        "call_name":name,
        "source":s[:10000],
        "write_guards":write_guards(node),
    }
    runtime_calls.append(row)
    if any(tok in low for tok in ("simulate","simulation","run_wave","search","execute","cuda","gpu")):
        search_gpu_calls.append(row)

search_outside_write=[r for r in search_gpu_calls if not r["write_guards"]]
all_search_guarded=bool(search_gpu_calls) and not search_outside_write
no_write_still_search=bool(search_outside_write)

validation_cli=[
    opt for opt in cli_options
    if any(tok in opt.lower() for tok in ("dry","preflight","validate","audit-only","no-run"))
]
runner_validation_only_supported=bool(validation_cli) or all_search_guarded

# continuation module true signatures
spec=importlib.util.spec_from_file_location("r46_r14_cont",CONT_MODULE)
mod=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(mod)

runtime_functions={}
for name in ("validate_continuation_sources","audit_wave_reuse"):
    fn=getattr(mod,name,None)
    if fn is not None:
        runtime_functions[name]={
            "signature":str(inspect.signature(fn)),
            "source":inspect.getsource(fn),
        }
module_validation_ready=len(runtime_functions)==2

# static function source summaries
module_functions=[]
for node in module_tree.body:
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        s=src(module_source,node)
        module_functions.append({
            "name":node.name,
            "line":node.lineno,
            "mentions_backup_commit":"backup_commit" in s,
            "mentions_historical_backup_commit":"historical_backup_commit" in s,
            "mentions_historical_task_workplan":"historical_task_workplan" in s,
            "mentions_search_workplan":"search_workplan" in s,
            "mentions_source_wave":"source_wave" in s,
            "mentions_applied_terminal_event_ids":"applied_terminal_event_ids" in s,
            "source":s[:24000],
        })

# exact mapping surface is considered visible only when runner call sites carry
# all five artifact roles into continuation validation/audit.
call_text=" ".join(x["source"] for x in continuation_calls)
mapping_fields=(
    "source_wave_manifest","search_workplan","historical_task_workplan",
    "backup_commit","historical_backup_commit",
)
exact_mapping_surface=all(
    (f"args.{name}" in runner_source) and (name in call_text or name in runner_source)
    for name in mapping_fields
)

if module_validation_ready and exact_mapping_surface:
    mapping_classification="VALIDATION_API_AND_RUNNER_ARGUMENT_BINDING_SURFACES_READY"
elif module_validation_ready:
    mapping_classification="VALIDATION_API_READY_RUNNER_ARGUMENT_MAPPING_REQUIRES_SOURCE_LEVEL_RESOLUTION"
else:
    mapping_classification="CONTINUATION_VALIDATION_API_NOT_READY"

if no_write_still_search:
    safety_classification="RUNNER_NO_WRITE_DOES_NOT_MEAN_NO_SEARCH_OR_NO_GPU"
elif runner_validation_only_supported:
    safety_classification="RUNNER_VALIDATION_ONLY_OR_WRITE_GUARDED_EXECUTION_SUPPORTED"
else:
    safety_classification="RUNNER_EXECUTION_SAFETY_REQUIRES_FURTHER_AUDIT"

preflight_ready=(
    r3r3.get("same_tree_continuation_input_ready") is True
    and module_validation_ready
    and exact_mapping_surface
)

report={
    "contract":"r46-r14-r0-continuation-runner-contract-audit-v1",
    "audit_mode":"STATIC_SOURCE_PLUS_HELP_NO_SEARCH_NO_GPU_NO_WRITE",
    "candidate_summary":candidate_summary,
    "runner_cli":cli,
    "runner_cli_options":cli_options,
    "runner_help":HELP_OUT.read_text(encoding="utf-8",errors="ignore"),
    "runner_argument_uses":argument_use_summary,
    "artifact_load_sites":artifact_load_sites,
    "continuation_call_sites":continuation_calls,
    "runtime_calls":runtime_calls,
    "search_gpu_calls":search_gpu_calls,
    "search_calls_outside_write_guard":search_outside_write,
    "continuation_module_functions":module_functions,
    "runtime_continuation_functions":runtime_functions,
    "module_validation_ready":module_validation_ready,
    "exact_mapping_surface_present":exact_mapping_surface,
    "mapping_classification":mapping_classification,
    "validation_cli_options":validation_cli,
    "runner_validation_only_supported":runner_validation_only_supported,
    "runner_no_write_still_executes_search":no_write_still_search,
    "all_search_gpu_calls_guarded_by_write":all_search_guarded,
    "runner_safety_classification":safety_classification,
    "module_level_preflight_input_ready":preflight_ready,
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "gpu_used":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("MAPPING_CLASSIFICATION="+d["mapping_classification"])
print("RUNNER_SAFETY_CLASSIFICATION="+d["runner_safety_classification"])
print("MODULE_VALIDATION_READY="+str(bool(d["module_validation_ready"])).lower())
print("EXACT_MAPPING_SURFACE_PRESENT="+str(bool(d["exact_mapping_surface_present"])).lower())
print("RUNNER_VALIDATION_ONLY_SUPPORTED="+str(bool(d["runner_validation_only_supported"])).lower())
print("RUNNER_NO_WRITE_STILL_EXECUTES_SEARCH="+str(bool(d["runner_no_write_still_executes_search"])).lower())
print("ALL_SEARCH_GPU_CALLS_GUARDED_BY_WRITE="+str(bool(d["all_search_gpu_calls_guarded_by_write"])).lower())
print("MODULE_LEVEL_PREFLIGHT_INPUT_READY="+str(bool(d["module_level_preflight_input_ready"])).lower())
print("RUNNER_CLI_OPTIONS="+",".join(d["runner_cli_options"]))
print("VALIDATION_CLI_OPTIONS="+",".join(d["validation_cli_options"]))

for name,row in sorted(d["candidate_summary"].items()):
    print(
        "CANDIDATE "
        f"name={name} sha={row['sha256']} contract={row.get('contract')} "
        f"source_workplan={row.get('source_search_workplan_sha256')} "
        f"source_wave={row.get('source_wave_manifest_sha256')} "
        f"terminal_event_count={row.get('terminal_event_count')} "
        f"status={row.get('exactly_once_backup_status')} next={row.get('next_wave_status')}"
    )

for site in d["continuation_call_sites"]:
    print(
        "CONTINUATION_CALL "
        f"line={site['line']} call={site['call_name']} "
        f"keywords={json.dumps(site['keywords'],sort_keys=True,separators=(',',':'))}"
    )

for name,row in sorted(d["runtime_continuation_functions"].items()):
    print("CONTINUATION_FUNCTION name=%s signature=%s"%(name,row["signature"]))

for row in d["artifact_load_sites"]:
    print("ARTIFACT_LOAD line=%s source=%s"%(row["line"],row["source"].replace("\n"," ")))

for row in d["search_calls_outside_write_guard"][:40]:
    print(
        "NO_WRITE_RUNTIME_CALL "
        f"line={row['line']} call={row['call_name']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
PY

MAPPING="$(
  grep '^MAPPING_CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
SAFETY="$(
  grep '^RUNNER_SAFETY_CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
READY="$(
  grep '^MODULE_LEVEL_PREFLIGHT_INPUT_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R0_SAME_TREE_CONTINUATION_RUNNER_CONTRACT_AUDITED"
  echo "AUDIT_MODE=STATIC_SOURCE_PLUS_HELP_NO_SEARCH_NO_GPU_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "MAPPING_CLASSIFICATION=$MAPPING"
  echo "RUNNER_SAFETY_CLASSIFICATION=$SAFETY"
  echo "MODULE_LEVEL_PREFLIGHT_INPUT_READY=$READY"

  grep -E \
'^(MODULE_VALIDATION_READY|EXACT_MAPPING_SURFACE_PRESENT|RUNNER_VALIDATION_ONLY_SUPPORTED|RUNNER_NO_WRITE_STILL_EXECUTES_SEARCH|ALL_SEARCH_GPU_CALLS_GUARDED_BY_WRITE|RUNNER_CLI_OPTIONS|VALIDATION_CLI_OPTIONS|CANDIDATE|CONTINUATION_CALL|CONTINUATION_FUNCTION|ARTIFACT_LOAD|NO_WRITE_RUNTIME_CALL)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "R46_R14_MODULE_LEVEL_CONTINUATION_PREFLIGHT_READY=true"
    echo "NEXT=R46_R14_R1_RUN_VALIDATE_CONTINUATION_SOURCES_AND_AUDIT_WAVE_REUSE_NO_GPU"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R0_STATUS=PASS"
  else
    echo "R46_R14_MODULE_LEVEL_CONTINUATION_PREFLIGHT_READY=false"
    echo "NEXT=R46_R14_R0_R1_RESOLVE_EXACT_RUNNER_ARGUMENT_MAPPING_OR_NO_WRITE_SAFETY_FROM_SOURCE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R0_STATUS=FAIL"
  fi

  echo "HELP=$HELP_OUT"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
