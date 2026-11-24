#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_command_and_write_mode_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r3_command_write_mode.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r3_details.txt"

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
FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R2_R1_build_latest_snapshot_canary_wrapper_*'
)"
R6R2_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R2_trace_real_canary_persistence_*'
)"

for pair in \
  "CANARY:$CANARY_DIR" \
  "FREEZE:$FREEZE_DIR" \
  "R6R2:$R6R2_DIR"; do
  label="${pair%%:*}"
  value="${pair#*:}"
  [ -n "$value" ] && [ -d "$value" ] \
    || fail 2 "${label}_DIR_NOT_FOUND"
done

COMMAND="$FREEZE_DIR/r46_r14_small_gpu3_canary_command.sh"
PRESTATE="$CANARY_DIR/pre_execution_state.json"
POSTSTATE="$CANARY_DIR/post_execution_state.json"
OUTER_RUN_LOG="$CANARY_DIR/canary_execution.log"
STARTED="$GUARD/started.json"
FINISHED="$GUARD/finished.json"
R6R2_REPORT="$R6R2_DIR/r46_r14_r4_r3_r3_r6_r2_real_persistence.json"

for f in "$COMMAND" "$PRESTATE" "$POSTSTATE" "$STARTED" "$FINISHED" \
         "$R6R2_REPORT" "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done
[ -e "$OUTER_RUN_LOG" ] || fail 2 "OUTER_RUN_LOG_NOT_FOUND:$OUTER_RUN_LOG"

COMMAND_OBSERVED_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$COMMAND_OBSERVED_SHA" = "$COMMAND_SHA" ] \
  || fail 2 "FROZEN_COMMAND_SHA_DIFFERS:$COMMAND_OBSERVED_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$COMMAND" "$PRESTATE" "$POSTSTATE" "$STARTED" \
  "$FINISHED" "$R6R2_REPORT" "$WRAPPER" "$FORMAL_RUNNER" \
  "$OUTER_RUN_LOG" \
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
import subprocess
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
COMMAND=pathlib.Path(sys.argv[2]).resolve()
PRESTATE=pathlib.Path(sys.argv[3]).resolve()
POSTSTATE=pathlib.Path(sys.argv[4]).resolve()
STARTED=pathlib.Path(sys.argv[5]).resolve()
FINISHED=pathlib.Path(sys.argv[6]).resolve()
R6R2_REPORT=pathlib.Path(sys.argv[7]).resolve()
WRAPPER=pathlib.Path(sys.argv[8]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[9]).resolve()
OUTER_RUN_LOG=pathlib.Path(sys.argv[10]).resolve()

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def source_contract(path:pathlib.Path):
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

    def ancestors(node):
        rows=[]
        cur=node
        while cur in parent:
            cur=parent[cur]
            if isinstance(cur,ast.If):
                rows.append({
                    "kind":"IF",
                    "line":cur.lineno,
                    "test":seg(cur.test),
                })
            elif isinstance(cur,ast.IfExp):
                rows.append({
                    "kind":"IFEXP",
                    "line":cur.lineno,
                    "test":seg(cur.test),
                })
        return rows

    parser_write=[]
    assignments=[]
    for node in ast.walk(tree):
        if isinstance(node,ast.Call):
            try:
                fn=ast.unparse(node.func)
            except Exception:
                fn=""
            if fn.endswith("add_argument"):
                args=[
                    arg.value
                    for arg in node.args
                    if isinstance(arg,ast.Constant)
                    and isinstance(arg.value,str)
                ]
                if "--write" in args:
                    parser_write.append({
                        "line":node.lineno,
                        "call":seg(node),
                    })

        if not isinstance(node,(ast.Assign,ast.AnnAssign)):
            continue
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        target_text=", ".join(seg(t) for t in targets)
        value_text="" if node.value is None else seg(node.value)

        if target_text=="wave_artifact":
            assignments.append({
                "role":"WAVE_ARTIFACT",
                "line":node.lineno,
                "target":target_text,
                "value":value_text,
                "ancestors":ancestors(node),
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(
                        max(1,node.lineno-5),
                        min(len(lines),node.end_lineno+7)+1,
                    )
                ),
            })

        if (
            "path" in target_text
            and "digest" in target_text
            and "_write" in value_text
            and "interleaved_mcts_continuations" in value_text
        ):
            assignments.append({
                "role":"CONTINUATION_WRITE",
                "line":node.lineno,
                "target":target_text,
                "value":value_text,
                "ancestors":ancestors(node),
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(
                        max(1,node.lineno-8),
                        min(len(lines),node.end_lineno+8)+1,
                    )
                ),
            })

    return {
        "path":str(path),
        "sha256":sha(path),
        "parser_write_arguments":parser_write,
        "assignments":assignments,
    }

def shell_analysis(path:pathlib.Path):
    raw=path.read_text(encoding="utf-8",errors="ignore")
    logical=re.sub(r"\\\s*\n"," ",raw)
    tokens=shlex.split(logical,comments=True,posix=True)

    # Do not execute; only classify shell semantics.
    background=bool(re.search(r'(^|[;\s])&\s*($|\n)',raw))
    nohup=bool(re.search(r'(^|[\s;])nohup([\s]|$)',raw))
    disown=bool(re.search(r'(^|[\s;])disown([\s;]|$)',raw))
    wait_cmd=bool(re.search(r'(^|[\s;])wait([\s;]|$)',raw))

    redirections=[]
    # Capture ordinary stdout/stderr redirection targets.
    patterns=[
        r'(?<!\d)>\s*([^\s;&|]+)',
        r'1>\s*([^\s;&|]+)',
        r'2>\s*([^\s;&|]+)',
        r'>>\s*([^\s;&|]+)',
        r'1>>\s*([^\s;&|]+)',
        r'2>>\s*([^\s;&|]+)',
    ]
    for pattern in patterns:
        for match in re.finditer(pattern,raw):
            redirections.append(match.group(1).strip("'\""))
    redirections=sorted(set(redirections))

    flags=set()
    for token in tokens:
        if token.startswith("--"):
            flags.add(token.split("=",1)[0])

    return {
        "raw":raw,
        "tokens":tokens,
        "flags":sorted(flags),
        "write_flag_present":"--write" in flags,
        "background_operator_present":background,
        "nohup_present":nohup,
        "disown_present":disown,
        "wait_present":wait_cmd,
        "redirection_targets":redirections,
    }

def iso_ns(value):
    return int(datetime.datetime.fromisoformat(value).timestamp()*1e9)

pre=obj(PRESTATE)
post=obj(POSTSTATE)
started=obj(STARTED)
finished=obj(FINISHED)
r6r2=obj(R6R2_REPORT)

if sha(COMMAND)!=COMMAND_SHA:
    raise RuntimeError("command SHA differs")
if finished.get("status")!="SUCCEEDED":
    raise RuntimeError("guard finished status differs")
if int(finished.get("return_code",-1))!=0:
    raise RuntimeError("guard return code differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("rerun contract differs")

shell=shell_analysis(COMMAND)
wrapper_contract=source_contract(WRAPPER)
formal_contract=source_contract(FORMAL_RUNNER)

wrapper_wave=next(
    (x for x in wrapper_contract["assignments"] if x["role"]=="WAVE_ARTIFACT"),
    None,
)
wrapper_cont=next(
    (x for x in wrapper_contract["assignments"] if x["role"]=="CONTINUATION_WRITE"),
    None,
)

if wrapper_wave is None:
    raise RuntimeError("wave_artifact assignment unresolved")
if wrapper_cont is None:
    raise RuntimeError("continuation _write assignment unresolved")

def args_write_gated(row):
    value=row["value"]
    if "args.write" in value:
        return True
    return any(
        "args.write" in str(ancestor.get("test",""))
        for ancestor in row["ancestors"]
    )

wave_gated=args_write_gated(wrapper_wave)
continuation_gated=args_write_gated(wrapper_cont)

# Inspect any explicit redirection targets and recent /tmp paths.
redirection_rows=[]
for raw in shell["redirection_targets"]:
    expanded=os.path.expandvars(raw)
    candidate=pathlib.Path(expanded)
    if not candidate.is_absolute():
        candidate=(P/candidate).resolve()
    else:
        candidate=candidate.resolve()
    redirection_rows.append({
        "raw":raw,
        "resolved":str(candidate),
        "exists":candidate.exists(),
        "is_file":candidate.is_file(),
        "size":candidate.stat().st_size if candidate.is_file() else None,
        "sha256":sha(candidate) if candidate.is_file() else None,
    })

started_ns=iso_ns(started["started_at_utc"])
now_ns=int(datetime.datetime.now(datetime.timezone.utc).timestamp()*1e9)

# Scan likely external log/output locations if shell command redirected or used nohup.
external_dirs=[]
for row in redirection_rows:
    path=pathlib.Path(row["resolved"])
    external_dirs.append(path.parent)
for candidate in (pathlib.Path("/tmp/a_x"), pathlib.Path("/tmp")):
    if candidate.is_dir():
        external_dirs.append(candidate.resolve())

external_files=[]
seen=set()
for base in external_dirs:
    if not base.is_dir():
        continue
    try:
        iterator=base.rglob("*")
    except Exception:
        continue
    count=0
    for path in iterator:
        count+=1
        if count>30000:
            break
        try:
            path=path.resolve()
            if path in seen or not path.is_file():
                continue
            seen.add(path)
            stat=path.stat()
            if stat.st_mtime_ns < started_ns:
                continue
            low=path.name.lower()
            if not any(token in low for token in (
                "r46","canary","continuation","mcts","wave","nohup"
            )):
                continue
            external_files.append({
                "path":str(path),
                "size":stat.st_size,
                "mtime_ns":stat.st_mtime_ns,
                "sha256":sha(path) if stat.st_size<=100_000_000 else None,
            })
        except Exception:
            continue
external_files.sort(key=lambda x:x["mtime_ns"],reverse=True)

# Process check is informational only.
ps_text=""
try:
    proc=subprocess.run(
        ["ps","-eo","pid,ppid,stat,lstart,args"],
        capture_output=True,text=True,timeout=5,
    )
    ps_text=proc.stdout
except Exception:
    ps_text=""
process_hits=[
    line for line in ps_text.splitlines()
    if (
        "run_gpu3_interleaved_continuation_latest_snapshot_canary.py" in line
        or COMMAND_SHA in line
    )
    and "ps -eo" not in line
]

# Exact on-project cache check for a wave-3 continuation, independent of mtime.
continuation_dir=P/"cache"/"interleaved_mcts_continuations"
continuations=[]
if continuation_dir.is_dir():
    for path in continuation_dir.glob("*.json"):
        try:
            document=obj(path)
        except Exception:
            continue
        if (
            int(document.get("wave_index",-1))==3
            and int(document.get("input_wave_index",-1))==2
            and int(document.get("simulations_per_root",-1))==1
            and int(document.get("root_count",-1))==10
        ):
            continuations.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "mtime_ns":path.stat().st_mtime_ns,
                "total_simulation_count":document.get("total_simulation_count"),
                "fresh_terminal_request_count":document.get("fresh_terminal_request_count"),
                "wave_artifact":document.get("wave_artifact"),
                "output_root_visit_counts":document.get("output_root_visit_counts"),
            })
continuations.sort(key=lambda x:x["mtime_ns"],reverse=True)

write_flag=shell["write_flag_present"]
background=(
    shell["background_operator_present"]
    or shell["nohup_present"]
)

# Resolve persistence mode.
if background:
    classification="FROZEN_COMMAND_HAS_BACKGROUND_OR_NOHUP_SEMANTICS_GUARD_WAS_LAUNCH_LEVEL"
    next_action="R46_R14_R4_R3_R3_R6_R4_AUDIT_BACKGROUND_RUNNER_COMPLETION_AND_OUTPUT"
elif not write_flag and wave_gated and continuation_gated:
    classification="CANARY_RAN_NO_WRITE_MODE_BOTH_WAVE_AND_CONTINUATION_PERSISTENCE_DISABLED"
    next_action="R46_R14_R4_R3_R3_R6_R4_FREEZE_NEW_WRITE_ENABLED_CANARY_WITH_NEW_FINGERPRINT"
elif not write_flag and wave_gated and not continuation_gated:
    classification="CANARY_NO_WRITE_DISABLED_TREE_SNAPSHOTS_BUT_CONTINUATION_SHOULD_PERSIST"
    next_action="R46_R14_R4_R3_R3_R6_R4_RESOLVE_MISSING_CONTINUATION_DESPITE_UNGATED_WRITE"
elif write_flag and continuations:
    classification="WRITE_ENABLED_CANARY_CONTINUATION_EXISTS_OUTSIDE_EXACT_WINDOW_ASSUMPTION"
    next_action="R46_R14_R4_R3_R3_R6_R4_DECODE_EXISTING_WAVE3_CONTINUATION_AND_TREE_ARTIFACTS"
elif write_flag:
    classification="WRITE_ENABLED_BUT_NO_WAVE3_CONTINUATION_FOUND_WRITER_EXECUTION_TRACE_REQUIRED"
    next_action="R46_R14_R4_R3_R3_R6_R4_TRACE_WRITE_BRANCH_RUNTIME_AND_OUTPUT"
else:
    classification="PERSISTENCE_MODE_STILL_AMBIGUOUS"
    next_action="R46_R14_R4_R3_R3_R6_R4_TRACE_EXACT_SOURCE_CONTROL_FLOW"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r3-command-write-mode-v1",
    "audit_mode":"READ_ONLY_FROZEN_COMMAND_AND_PERSISTENCE_CONTROL_FLOW_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "canary_guard_rc_zero":True,
        "rerun_forbidden":True,
        "command_sha_exact":sha(COMMAND)==COMMAND_SHA,
        "write_flag_present":write_flag,
        "wave_artifact_write_gated_by_args_write":wave_gated,
        "continuation_write_gated_by_args_write":continuation_gated,
        "background_or_nohup_present":background,
        "outer_run_log_empty":OUTER_RUN_LOG.stat().st_size==0,
        "r6_r2_real_candidate_count_zero":
            int(r6r2.get("filesystem",{}).get("real_candidate_count",-1))==0,
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "shell":{
        k:v for k,v in shell.items() if k!="raw"
    },
    "command_raw":shell["raw"],
    "redirection_targets":redirection_rows,
    "external_candidate_files":external_files[:500],
    "process_hits":process_hits,
    "wrapper_contract":wrapper_contract,
    "formal_runner_contract":formal_contract,
    "wave_artifact_assignment":wrapper_wave,
    "continuation_write_assignment":wrapper_cont,
    "wave3_continuation_candidates":continuations,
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

shell=d["shell"]
print("WRITE_FLAG_PRESENT="+str(bool(shell["write_flag_present"])).lower())
print("BACKGROUND_OPERATOR_PRESENT="+str(bool(shell["background_operator_present"])).lower())
print("NOHUP_PRESENT="+str(bool(shell["nohup_present"])).lower())
print("DISOWN_PRESENT="+str(bool(shell["disown_present"])).lower())
print("WAIT_PRESENT="+str(bool(shell["wait_present"])).lower())
print("REDIRECTION_TARGET_COUNT="+str(len(d["redirection_targets"])))
print("PROCESS_HIT_COUNT="+str(len(d["process_hits"])))
print("EXTERNAL_CANDIDATE_FILE_COUNT="+str(len(d["external_candidate_files"])))
print("WAVE3_CONTINUATION_CANDIDATE_COUNT="+str(len(d["wave3_continuation_candidates"])))

wa=d["wave_artifact_assignment"]
co=d["continuation_write_assignment"]
print(
    "WAVE_ARTIFACT_ASSIGN "
    f"line={wa['line']} value={wa['value'].replace(chr(10),' ')[:5000]}"
)
print(
    "CONTINUATION_WRITE_ASSIGN "
    f"line={co['line']} value={co['value'].replace(chr(10),' ')[:5000]}"
)

for row in d["redirection_targets"]:
    print(
        "REDIRECTION "
        f"raw={row['raw']} resolved={row['resolved']} "
        f"exists={str(bool(row['exists'])).lower()} "
        f"size={row['size']} sha={row['sha256']}"
    )

for line in d["process_hits"][:30]:
    print("PROCESS_HIT "+line[:5000])

for row in d["external_candidate_files"][:60]:
    print(
        "EXTERNAL_FILE "
        f"path={row['path']} size={row['size']} sha={row['sha256']}"
    )

for row in d["wave3_continuation_candidates"][:20]:
    print(
        "WAVE3_CONTINUATION "
        f"path={row['path']} sha={row['sha256']} "
        f"total_simulations={row['total_simulation_count']} "
        f"fresh={row['fresh_terminal_request_count']}"
    )

print("COMMAND_RAW_BEGIN")
print(d["command_raw"].rstrip())
print("COMMAND_RAW_END")
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R3_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_FROZEN_COMMAND_AND_PERSISTENCE_CONTROL_FLOW_AUDIT"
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
'^(NEXT_ACTION|CHECK |WRITE_FLAG_PRESENT|BACKGROUND_OPERATOR_PRESENT|NOHUP_PRESENT|DISOWN_PRESENT|WAIT_PRESENT|REDIRECTION_TARGET_COUNT|PROCESS_HIT_COUNT|EXTERNAL_CANDIDATE_FILE_COUNT|WAVE3_CONTINUATION_CANDIDATE_COUNT|WAVE_ARTIFACT_ASSIGN |CONTINUATION_WRITE_ASSIGN |REDIRECTION |PROCESS_HIT |EXTERNAL_FILE |WAVE3_CONTINUATION |COMMAND_RAW_BEGIN|COMMAND_RAW_END)' \
    "$DETAILS" || true

  # Preserve the command itself in details only; do not re-emit executable
  # command body in the short summary.
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
