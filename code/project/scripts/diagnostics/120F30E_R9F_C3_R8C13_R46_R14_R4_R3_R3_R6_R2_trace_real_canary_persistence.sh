#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_real_canary_persistence_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r2_real_persistence.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r2_details.txt"

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$COMMAND_SHA"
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

CANARY_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5_execute_small_gpu3_canary_*'
)"
R6R1_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R1_trace_canary_post_state_*'
)"

[ -n "${CANARY_DIR:-}" ] && [ -d "$CANARY_DIR" ] \
  || fail 2 "CANARY_DIR_NOT_FOUND"
[ -n "${R6R1_DIR:-}" ] && [ -d "$R6R1_DIR" ] \
  || fail 2 "R6_R1_DIR_NOT_FOUND"

PRESTATE="$CANARY_DIR/pre_execution_state.json"
POSTSTATE="$CANARY_DIR/post_execution_state.json"
RUN_LOG="$CANARY_DIR/canary_execution.log"
R6R1_REPORT="$R6R1_DIR/r46_r14_r4_r3_r3_r6_post_state_trace.json"
STARTED="$GUARD/started.json"
FINISHED="$GUARD/finished.json"

for f in "$PRESTATE" "$POSTSTATE" "$R6R1_REPORT" \
         "$STARTED" "$FINISHED" "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done
[ -e "$RUN_LOG" ] || fail 2 "RUN_LOG_NOT_FOUND:$RUN_LOG"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$CANARY_DIR" "$R6R1_DIR" "$PRESTATE" "$POSTSTATE" \
  "$RUN_LOG" "$R6R1_REPORT" "$STARTED" "$FINISHED" \
  "$WRAPPER" "$FORMAL_RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import datetime
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
CANARY_DIR=pathlib.Path(sys.argv[2]).resolve()
R6R1_DIR=pathlib.Path(sys.argv[3]).resolve()
PRESTATE=pathlib.Path(sys.argv[4]).resolve()
POSTSTATE=pathlib.Path(sys.argv[5]).resolve()
RUN_LOG=pathlib.Path(sys.argv[6]).resolve()
R6R1_REPORT=pathlib.Path(sys.argv[7]).resolve()
STARTED=pathlib.Path(sys.argv[8]).resolve()
FINISHED=pathlib.Path(sys.argv[9]).resolve()
WRAPPER=pathlib.Path(sys.argv[10]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[11]).resolve()

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def iso_ns(value:str)->int:
    dt=datetime.datetime.fromisoformat(value)
    return int(dt.timestamp()*1_000_000_000)

def root_node(document:dict):
    nodes=document.get("nodes")
    if isinstance(nodes,dict):
        rows=[x for x in nodes.values() if isinstance(x,dict)]
    elif isinstance(nodes,list):
        rows=[x for x in nodes if isinstance(x,dict)]
    else:
        rows=[]
    roots=[
        row for row in rows
        if row.get("parent_node_id") in (None,"","None","null")
    ]
    if len(roots)==1:
        return roots[0]
    zero=[
        row for row in rows
        if isinstance(row.get("mutation_history"),list)
        and len(row["mutation_history"])==0
    ]
    return zero[0] if len(zero)==1 else None

def child_count(node):
    if not isinstance(node,dict):
        return None
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

def recursive_root_count(value:Any,root_ids:set[str])->int:
    try:
        text=json.dumps(value,sort_keys=True)
    except Exception:
        return 0
    return sum(1 for root in root_ids if root in text)

def parse_command(path:pathlib.Path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    merged=re.sub(r"\\\s*\n"," ",text)
    return shlex.split(merged,comments=True,posix=True)

def option_map(tokens):
    out={}
    i=0
    while i<len(tokens):
        token=tokens[i]
        if token.startswith("--"):
            if "=" in token:
                key,value=token.split("=",1)
                out[key]=value
            elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
                out[token]=tokens[i+1]
                i+=1
            else:
                out[token]=True
        i+=1
    return out

def source_writer_trace(path:pathlib.Path):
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
                return cur.name
        return None

    rows=[]
    for node in ast.walk(tree):
        hit=False
        kind=None
        text=""
        if isinstance(node,ast.Call):
            call=seg(node)
            low=call.lower()
            if any(token in low for token in (
                "snapshot_tree",
                "serialize",
                "persist",
                "commit",
                "continuation",
                "write_text",
                "write_bytes",
                "json.dump",
                "json.dumps",
                "open(",
                "save",
            )):
                hit=True
                kind="CALL"
                text=call
        elif isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            stmt=seg(node)
            low=stmt.lower()
            if any(token in low for token in (
                "snapshot",
                "continuation",
                "commit",
                "output",
                "artifact",
                "persist",
                "wave_index",
            )):
                hit=True
                kind="ASSIGN"
                text=stmt

        if not hit:
            continue

        start=max(1,node.lineno-8)
        end=min(len(lines),getattr(node,"end_lineno",node.lineno)+10)
        excerpt="\n".join(
            f"{lineno}:{lines[lineno-1]}"
            for lineno in range(start,end+1)
        )
        rows.append({
            "line":node.lineno,
            "function":fn_of(node),
            "kind":kind,
            "text":text[:12000],
            "excerpt":excerpt[:30000],
        })
    return {
        "path":str(path),
        "sha256":sha(path),
        "rows":rows,
    }

pre=obj(PRESTATE)
post=obj(POSTSTATE)
r6r1=obj(R6R1_REPORT)
started=obj(STARTED)
finished=obj(FINISHED)

if str(pre.get("command_sha256"))!=COMMAND_SHA:
    raise RuntimeError("prestate command SHA differs")
if finished.get("status")!="SUCCEEDED" or int(finished.get("return_code",-1))!=0:
    raise RuntimeError("canary command did not complete RC=0")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("rerun contract differs")

pre_roots=pre.get("roots") or {}
if len(pre_roots)!=10:
    raise RuntimeError("prestate root count differs")
root_ids=set(pre_roots)

# Confirm R6_R1's two "aggregate" hits were its own diagnostic artifacts.
aggregate=r6r1.get("scan",{}).get("aggregate_candidates") or []
aggregate_paths={pathlib.Path(row["path"]).resolve() for row in aggregate}
self_aggregate_false_positive=(
    aggregate_paths
    and aggregate_paths.issubset({PRESTATE.resolve(),POSTSTATE.resolve()})
)

# Exact canary execution window. Runner output must be created/modified between
# STARTED and FINISHED; use a narrow +/-2 s tolerance only for filesystem clocks.
started_ns=iso_ns(started["started_at_utc"])
finished_ns=iso_ns(finished["finished_at_utc"])
window_start=started_ns-2_000_000_000
window_end=finished_ns+2_000_000_000

scan_roots=[
    P/"cache",
    P/"outputs",
    P/"runs",
]
skip_names={".git","resources","data","__pycache__","node_modules"}

files=[]
visited=0
seen=set()
for base in scan_roots:
    if not base.is_dir():
        continue
    for dirpath,dirnames,filenames in os.walk(base):
        dirnames[:]=[name for name in dirnames if name not in skip_names]
        for filename in filenames:
            visited+=1
            path=(pathlib.Path(dirpath)/filename).resolve()
            if path in seen:
                continue
            seen.add(path)
            try:
                stat=path.stat()
            except OSError:
                continue
            if not (window_start <= stat.st_mtime_ns <= window_end):
                continue

            role="UNKNOWN"
            if path==RUN_LOG.resolve():
                role="CANARY_RUN_LOG"
            elif path==PRESTATE.resolve():
                role="DIAGNOSTIC_PRESTATE"
            elif path==POSTSTATE.resolve():
                role="DIAGNOSTIC_POSTSTATE"
            elif path==STARTED.resolve():
                role="EXECUTION_GUARD_STARTED"
            elif path==FINISHED.resolve():
                role="EXECUTION_GUARD_FINISHED"
            elif CANARY_DIR in path.parents:
                role="CANARY_DIAGNOSTIC_OUTPUT"
            elif "r46_r14_execution_guards" in path.parts:
                role="EXECUTION_GUARD_OTHER"
            elif "on_demand_packing_decisions" in path.parts:
                role="ON_DEMAND_PACKING_CACHE"
            elif "interleaved_mcts_continuations" in path.parts:
                role="MCTS_CONTINUATION_CACHE"
            elif "mcts" in path.name.lower() or "snapshot" in path.name.lower():
                role="MCTS_SNAPSHOT_OR_OUTPUT"
            elif "cache" in path.parts:
                role="OTHER_CACHE"
            elif "outputs" in path.parts:
                role="OTHER_OUTPUT"
            elif "runs" in path.parts:
                role="RUN_ARTIFACT"

            record={
                "path":str(path),
                "sha256":sha(path),
                "size":stat.st_size,
                "mtime_ns":stat.st_mtime_ns,
                "role":role,
                "suffix":path.suffix.lower(),
            }

            if path.suffix.lower()==".json" and stat.st_size<=80_000_000:
                try:
                    document=obj(path)
                    node=root_node(document)
                    record.update({
                        "json":True,
                        "top_level_wave_index":document.get("wave_index"),
                        "root_id_text_count":
                            recursive_root_count(document,root_ids),
                        "has_nodes":
                            isinstance(document.get("nodes"),(dict,list)),
                        "node_count":(
                            len(document["nodes"])
                            if isinstance(document.get("nodes"),(dict,list))
                            else None
                        ),
                        "root_child_count":child_count(node),
                        "root_visits":
                            None if node is None else node.get("visits"),
                    })
                except Exception:
                    record["json"]=False
            files.append(record)

files.sort(key=lambda row:(row["mtime_ns"],row["path"]))

# "Real" post-search persistence excludes diagnostic/guard/log products.
excluded_roles={
    "CANARY_RUN_LOG",
    "DIAGNOSTIC_PRESTATE",
    "DIAGNOSTIC_POSTSTATE",
    "CANARY_DIAGNOSTIC_OUTPUT",
    "EXECUTION_GUARD_STARTED",
    "EXECUTION_GUARD_FINISHED",
    "EXECUTION_GUARD_OTHER",
}
real_candidates=[
    row for row in files
    if row["role"] not in excluded_roles
]

# The old command itself can reveal output roots/artifact paths.
command_path=pathlib.Path(started["command_path"]).resolve()
tokens=parse_command(command_path)
options=option_map(tokens)
path_options={
    key:value
    for key,value in options.items()
    if isinstance(value,str) and value.startswith("/")
}

# Static writer tracing identifies whether the runner writes trees at all and
# which path variables control that write.
wrapper_trace=source_writer_trace(WRAPPER)
formal_trace=source_writer_trace(FORMAL_RUNNER)

write_like_rows=[
    row for row in wrapper_trace["rows"]
    if (
        row["kind"]=="CALL"
        and any(token in row["text"].lower() for token in (
            "write_text","write_bytes","json.dump","open(",
            "snapshot_tree","persist","save","commit","continuation",
        ))
    )
]

# Classify without treating our own pre/post audit JSON as model persistence.
if real_candidates:
    classification="REAL_CANARY_WINDOW_PERSISTENCE_CANDIDATES_FOUND"
    next_action="R46_R14_R4_R3_R3_R6_R3_DECODE_REAL_CANARY_WINDOW_PERSISTENCE"
elif write_like_rows:
    classification="RUNNER_WRITER_CONTRACT_FOUND_BUT_NO_REAL_FILE_IN_CANARY_WINDOW"
    next_action="R46_R14_R4_R3_R3_R6_R3_RESOLVE_WRITER_PATH_AND_PERSISTENCE_MODE"
else:
    classification="NO_RUNNER_PERSISTENCE_WRITER_FOUND_CANARY_WAS_IN_MEMORY_ONLY"
    next_action="R46_R14_R4_R3_R3_R6_R3_BUILD_READ_ONLY_IN_MEMORY_RESULT_RECOVERY_AUDIT"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r2-real-canary-persistence-trace-v1",
    "audit_mode":"READ_ONLY_EXACT_CANARY_WINDOW_AND_RUNNER_WRITER_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "canary_process_rc_zero":True,
        "rerun_forbidden":True,
        "r6_r1_aggregate_hits_are_diagnostic_self_artifacts":
            self_aggregate_false_positive,
        "pre_source_snapshot_count_10":len(pre_roots)==10,
        "run_log_exists":RUN_LOG.exists(),
        "run_log_empty":RUN_LOG.stat().st_size==0,
        "exact_canary_window_valid":finished_ns>=started_ns,
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "canary_window":{
        "started_at_utc":started["started_at_utc"],
        "finished_at_utc":finished["finished_at_utc"],
        "window_start_ns":window_start,
        "window_end_ns":window_end,
    },
    "r6_r1_false_positive":{
        "aggregate_candidate_paths":[str(x) for x in sorted(aggregate_paths)],
        "diagnostic_self_artifact_only":self_aggregate_false_positive,
    },
    "command":{
        "path":str(command_path),
        "sha256":sha(command_path),
        "path_valued_options":path_options,
    },
    "filesystem":{
        "visited_file_count":visited,
        "exact_window_file_count":len(files),
        "exact_window_files":files,
        "real_candidate_count":len(real_candidates),
        "real_candidates":real_candidates,
    },
    "wrapper_writer_trace":wrapper_trace,
    "formal_runner_writer_trace":formal_trace,
    "write_like_row_count":len(write_like_rows),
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

fs=d["filesystem"]
print("VISITED_FILE_COUNT="+str(fs["visited_file_count"]))
print("EXACT_WINDOW_FILE_COUNT="+str(fs["exact_window_file_count"]))
print("REAL_CANDIDATE_COUNT="+str(fs["real_candidate_count"]))
print("WRITE_LIKE_ROW_COUNT="+str(d["write_like_row_count"]))

for row in fs["exact_window_files"]:
    print(
        "WINDOW_FILE "
        f"role={row['role']} size={row['size']} "
        f"wave={row.get('top_level_wave_index')} "
        f"roots={row.get('root_id_text_count')} "
        f"nodes={row.get('node_count')} "
        f"children={row.get('root_child_count')} "
        f"visits={row.get('root_visits')} "
        f"path={row['path']} sha={row['sha256']}"
    )

for key,value in sorted(d["command"]["path_valued_options"].items()):
    print(f"COMMAND_PATH_OPTION key={key} value={value}")

for row in d["wrapper_writer_trace"]["rows"]:
    print(
        "WRAPPER_SOURCE "
        f"line={row['line']} function={row['function']} "
        f"kind={row['kind']} text={row['text'].replace(chr(10),' ')[:4000]}"
    )

for row in d["formal_runner_writer_trace"]["rows"]:
    print(
        "FORMAL_SOURCE "
        f"line={row['line']} function={row['function']} "
        f"kind={row['kind']} text={row['text'].replace(chr(10),' ')[:4000]}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R2_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_EXACT_CANARY_WINDOW_AND_RUNNER_WRITER_TRACE"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "CANARY_ALREADY_EXECUTED=true"
  echo "CANARY_RC=0"
  echo "RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |VISITED_FILE_COUNT|EXACT_WINDOW_FILE_COUNT|REAL_CANDIDATE_COUNT|WRITE_LIKE_ROW_COUNT|WINDOW_FILE |COMMAND_PATH_OPTION |WRAPPER_SOURCE |FORMAL_SOURCE )' \
    "$DETAILS" || true

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
