#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_corrected_canary_failure_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r1_failure_audit.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r1_details.txt"

COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$COMMAND_SHA"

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
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_execute_corrected_gpu3_canary_*'
)"
FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R5_prove_noop_and_freeze_corrected_canary_*'
)"

[ -n "${CANARY_DIR:-}" ] && [ -d "$CANARY_DIR" ] \
  || fail 2 "R6_R6_CANARY_DIR_NOT_FOUND"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R5_FREEZE_DIR_NOT_FOUND"

RUN_LOG="$CANARY_DIR/corrected_canary_execution.log"
PRESTATE="$CANARY_DIR/pre_execution_state.json"
STARTED="$GUARD/started.json"
FINISHED="$GUARD/finished.json"
COMMAND="$FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_command.sh"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_manifest.json"
WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

for f in "$PRESTATE" "$STARTED" "$FINISHED" "$COMMAND" \
         "$FREEZE_MANIFEST" "$WRAPPER" "$PATCHED_SOURCE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done
[ -e "$RUN_LOG" ] || fail 2 "RUN_LOG_NOT_FOUND:$RUN_LOG"

OBSERVED_COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$OBSERVED_COMMAND_SHA" = "$COMMAND_SHA" ] \
  || fail 2 "CORRECTED_COMMAND_SHA_DIFFERS:$OBSERVED_COMMAND_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$CANARY_DIR" "$RUN_LOG" "$PRESTATE" \
  "$STARTED" "$FINISHED" "$COMMAND" "$FREEZE_MANIFEST" \
  "$WRAPPER" "$PATCHED_SOURCE" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import datetime
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
CANARY_DIR=pathlib.Path(sys.argv[2]).resolve()
RUN_LOG=pathlib.Path(sys.argv[3]).resolve()
PRESTATE=pathlib.Path(sys.argv[4]).resolve()
STARTED=pathlib.Path(sys.argv[5]).resolve()
FINISHED=pathlib.Path(sys.argv[6]).resolve()
COMMAND=pathlib.Path(sys.argv[7]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[8]).resolve()
WRAPPER=pathlib.Path(sys.argv[9]).resolve()
PATCHED_SOURCE=pathlib.Path(sys.argv[10]).resolve()

COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def iso_ns(value:str)->int:
    return int(datetime.datetime.fromisoformat(value).timestamp()*1_000_000_000)

def parse_json_lines(text:str):
    rows=[]
    for idx,line in enumerate(text.splitlines(),1):
        stripped=line.strip()
        if not stripped.startswith("{"):
            continue
        try:
            value=json.loads(stripped)
        except Exception:
            continue
        if isinstance(value,dict):
            rows.append({
                "line":idx,
                "value":value,
            })
    return rows

def classify_log(text:str,json_rows:list[dict]):
    fail_json=[
        row for row in json_rows
        if row["value"].get("status")=="FAIL"
    ]
    pass_json=[
        row for row in json_rows
        if row["value"].get("status")=="PASS"
    ]

    patterns=[
        (
            "ARGPARSE_OR_CLI_FAILURE",
            r"(?im)(unrecognized arguments|usage: .*\.py|error: argument|"
            r"the following arguments are required:)",
        ),
        (
            "PYTHON_IMPORT_OR_SYNTAX_FAILURE",
            r"(?im)(ModuleNotFoundError|ImportError|SyntaxError|"
            r"IndentationError|NameError:)",
        ),
        (
            "GPU_BINDING_OR_CUDA_FAILURE",
            r"(?im)(gpu binding|CUDA_VISIBLE_DEVICES|CUDA error|"
            r"no CUDA|device ordinal|invalid device|nvidia)",
        ),
        (
            "SNAPSHOT_OR_RESTORE_CONTRACT_FAILURE",
            r"(?im)(snapshot|restore_tree|post-backup snapshot binding|"
            r"checkpoint.*differs|workplan.*differs)",
        ),
        (
            "TASK_OR_CONTEXT_AUTHORITY_FAILURE",
            r"(?im)(task authority|context runtime|root/context|"
            r"continuation root/sample runtime|historical.*authority)",
        ),
        (
            "LEDGER_OR_TERMINAL_CONTRACT_FAILURE",
            r"(?im)(candidate ledger|ledger delta|terminal candidate|"
            r"terminal event|native.*backup)",
        ),
        (
            "PACKING_OR_GEOMETRY_RUNTIME_FAILURE",
            r"(?im)(packing|rotamer|geometry|BBDep|StaticGeometryResolver)",
        ),
        (
            "MCTS_SEARCH_RUNTIME_FAILURE",
            r"(?im)(execute_resumable_search_wave|PackingPUCT|"
            r"DynamicPackingSampleEncoder|select_leaf|expand\()",
        ),
        (
            "WRITE_OR_PERSISTENCE_FAILURE",
            r"(?im)(continuation artifact collision|artifact hash differs|"
            r"write_interleaved_wave_artifacts|write_bytes|cache_path)",
        ),
        (
            "PYTHON_TRACEBACK_UNCLASSIFIED",
            r"(?m)^Traceback \(most recent call last\):",
        ),
    ]

    matches=[]
    for label,pattern in patterns:
        hit=re.search(pattern,text)
        if hit:
            matches.append({
                "label":label,
                "match":hit.group(0)[:1000],
                "start":hit.start(),
            })

    if fail_json:
        reason=fail_json[-1]["value"].get("reason")
        classification="WRAPPER_EMITTED_FAIL_JSON"
        if isinstance(reason,str):
            low=reason.lower()
            if "snapshot" in low or "binding" in low:
                classification="WRAPPER_FAIL_SNAPSHOT_OR_BINDING_CONTRACT"
            elif "ledger" in low:
                classification="WRAPPER_FAIL_LEDGER_CONTRACT"
            elif "gpu" in low or "cuda" in low:
                classification="WRAPPER_FAIL_GPU_RUNTIME"
            elif "packing" in low or "rotamer" in low or "geometry" in low:
                classification="WRAPPER_FAIL_PACKING_OR_GEOMETRY_RUNTIME"
        return classification,fail_json,pass_json,matches

    if matches:
        return matches[0]["label"],fail_json,pass_json,matches

    if not text.strip():
        return "RC1_WITH_EMPTY_RUN_LOG",fail_json,pass_json,matches

    return "RC1_LOG_PRESENT_UNCLASSIFIED",fail_json,pass_json,matches

started=obj(STARTED)
finished=obj(FINISHED)
pre=obj(PRESTATE)
freeze=obj(FREEZE_MANIFEST)

if sha(COMMAND)!=COMMAND_SHA:
    raise RuntimeError("corrected command SHA differs")
if started.get("status")!="STARTED":
    raise RuntimeError("corrected guard STARTED absent")
if finished.get("status")!="FAILED":
    raise RuntimeError(
        "corrected guard expected FAILED status, got "
        +repr(finished.get("status"))
    )
if int(finished.get("return_code",-1))!=1:
    raise RuntimeError(
        "corrected guard return code differs: "
        +repr(finished.get("return_code"))
    )
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("corrected fingerprint rerun contract differs")
if str(pre.get("command_sha256"))!=COMMAND_SHA:
    raise RuntimeError("prestate command SHA differs")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("prestate root count differs")

log_text=RUN_LOG.read_text(encoding="utf-8",errors="ignore")
json_rows=parse_json_lines(log_text)
log_class,fail_json,pass_json,pattern_matches=classify_log(
    log_text,json_rows
)

# Extract concise error/traceback windows.
lines=log_text.splitlines()
interesting=[]
for idx,line in enumerate(lines,1):
    if re.search(
        r"(?i)(traceback|error|exception|fail|reason|usage:|"
        r"unrecognized|snapshot|binding|ledger|packing|gpu|cuda|"
        r"continuation|restore|workplan|checkpoint)",
        line,
    ):
        start=max(1,idx-3)
        end=min(len(lines),idx+8)
        interesting.append({
            "line":idx,
            "window":"\n".join(
                f"{n}:{lines[n-1]}"
                for n in range(start,end+1)
            ),
        })

# Exact execution window, looking for partial writes. Exclude this later audit
# by bounding to the corrected canary STARTED/FINISHED timestamps.
start_ns=iso_ns(started["started_at_utc"])-2_000_000_000
finish_ns=iso_ns(finished["finished_at_utc"])+2_000_000_000

scan_roots=[
    P/"cache",
    P/"outputs",
    P/"runs",
]
skip={".git","resources","data","__pycache__","node_modules"}

window_files=[]
visited=0
seen=set()
for base in scan_roots:
    if not base.is_dir():
        continue
    for dirpath,dirnames,filenames in os.walk(base):
        dirnames[:]=[d for d in dirnames if d not in skip]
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
            if not (start_ns <= stat.st_mtime_ns <= finish_ns):
                continue

            role="UNKNOWN"
            if path==RUN_LOG.resolve():
                role="RUN_LOG"
            elif path==PRESTATE.resolve():
                role="PRESTATE"
            elif path==STARTED.resolve():
                role="GUARD_STARTED"
            elif path==FINISHED.resolve():
                role="GUARD_FINISHED"
            elif CANARY_DIR in path.parents:
                role="CANARY_DIAGNOSTIC"
            elif "r46_r14_execution_guards" in path.parts:
                role="EXECUTION_GUARD"
            elif "interleaved_mcts_continuations" in path.parts:
                role="MCTS_CONTINUATION"
            elif "on_demand_packing_decisions" in path.parts:
                role="ON_DEMAND_PACKING_CACHE"
            elif "interleaved" in path.name.lower() and path.suffix==".json":
                role="INTERLEAVED_ARTIFACT"
            elif "snapshot" in path.name.lower() or "mcts" in path.name.lower():
                role="MCTS_SNAPSHOT_OR_ARTIFACT"
            elif "cache" in path.parts:
                role="OTHER_CACHE"
            elif "outputs" in path.parts:
                role="OTHER_OUTPUT"
            elif "runs" in path.parts:
                role="RUN_ARTIFACT"

            rec={
                "path":str(path),
                "role":role,
                "size":stat.st_size,
                "mtime_ns":stat.st_mtime_ns,
            }

            if path.is_file() and stat.st_size<=100_000_000:
                rec["sha256"]=sha(path)

            if path.suffix.lower()==".json" and stat.st_size<=80_000_000:
                try:
                    doc=obj(path)
                    rec.update({
                        "json":True,
                        "contract":doc.get("contract"),
                        "status":doc.get("status"),
                        "wave_index":doc.get("wave_index"),
                        "input_wave_index":doc.get("input_wave_index"),
                        "root_count":doc.get("root_count"),
                        "simulations_per_root":doc.get("simulations_per_root"),
                        "total_simulation_count":doc.get("total_simulation_count"),
                    })
                except Exception:
                    rec["json"]=False
            window_files.append(rec)

window_files.sort(key=lambda x:(x["mtime_ns"],x["path"]))

excluded_roles={
    "RUN_LOG","PRESTATE","GUARD_STARTED","GUARD_FINISHED",
    "CANARY_DIAGNOSTIC","EXECUTION_GUARD",
}
partial_real=[
    row for row in window_files
    if row["role"] not in excluded_roles
]

# Full cache search for any exact wave-3 continuation that may have been written
# before the wrapper subsequently failed.
continuation_dir=P/"cache"/"interleaved_mcts_continuations"
wave3_continuations=[]
if continuation_dir.is_dir():
    for path in continuation_dir.glob("*.json"):
        try:
            doc=obj(path)
        except Exception:
            continue
        if (
            int(doc.get("input_wave_index",-1))==2
            and int(doc.get("wave_index",-1))==3
            and int(doc.get("root_count",-1))==10
            and int(doc.get("simulations_per_root",-1))==1
        ):
            wave3_continuations.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "status":doc.get("status"),
                "total_simulation_count":doc.get("total_simulation_count"),
                "fresh_terminal_request_count":doc.get("fresh_terminal_request_count"),
                "wave_artifact":doc.get("wave_artifact"),
                "output_root_visit_counts":doc.get("output_root_visit_counts"),
            })

# Command contract is informational: confirm the corrected explicit exec remains.
raw=COMMAND.read_text(encoding="utf-8",errors="ignore")
joined=re.sub(r"\\[ \t]*\n"," ",raw)
statements=[]
for line in joined.splitlines():
    stripped=line.strip()
    if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
        continue
    statements.append(shlex.split(stripped,comments=True,posix=True))
exec_rows=[row for row in statements if row and row[0]=="exec"]
explicit_exec_exact=(
    len(exec_rows)==1
    and len(exec_rows[0])>=3
    and pathlib.Path(exec_rows[0][1]).resolve()
        ==pathlib.Path(
            "/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python"
        ).resolve()
    and pathlib.Path(exec_rows[0][2]).resolve()==WRAPPER
)

# Determine next diagnostic route without rerunning.
if fail_json:
    reason=str(fail_json[-1]["value"].get("reason",""))
    if "post-backup snapshot binding differs" in reason.lower():
        classification="CORRECTED_CANARY_FAILED_AT_POST_BACKUP_SNAPSHOT_BINDING"
        next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_WRAPPER_LATEST_SNAPSHOT_OVERRIDE_ORDER"
    elif "candidate ledger" in reason.lower():
        classification="CORRECTED_CANARY_FAILED_AT_CANDIDATE_LEDGER_CONTRACT"
        next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_CANARY_LEDGER_BINDING"
    elif "gpu" in reason.lower() or "cuda" in reason.lower():
        classification="CORRECTED_CANARY_FAILED_AT_GPU_BINDING_OR_RUNTIME"
        next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_GPU_BINDING_FAILURE"
    elif any(x in reason.lower() for x in ("packing","rotamer","geometry")):
        classification="CORRECTED_CANARY_FAILED_AT_PACKING_OR_GEOMETRY_RUNTIME"
        next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_PACKING_RUNTIME_FAILURE"
    else:
        classification="CORRECTED_CANARY_WRAPPER_FAIL_JSON_REASON_CAPTURED"
        next_action="R46_R14_R4_R3_R3_R6_R6_R2_TRACE_WRAPPER_FAIL_REASON"
elif log_class=="ARGPARSE_OR_CLI_FAILURE":
    classification="CORRECTED_CANARY_FAILED_BEFORE_MAIN_AT_CLI_PARSE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_REPAIR_CORRECTED_COMMAND_ARGUMENTS"
elif log_class=="PYTHON_IMPORT_OR_SYNTAX_FAILURE":
    classification="CORRECTED_CANARY_FAILED_BEFORE_SEARCH_AT_PYTHON_LOAD"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_REPAIR_WRAPPER_IMPORT_OR_SYNTAX"
elif log_class=="GPU_BINDING_OR_CUDA_FAILURE":
    classification="CORRECTED_CANARY_FAILED_AT_GPU_BINDING_OR_RUNTIME"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_GPU_BINDING_FAILURE"
elif log_class=="SNAPSHOT_OR_RESTORE_CONTRACT_FAILURE":
    classification="CORRECTED_CANARY_FAILED_AT_SNAPSHOT_OR_RESTORE_CONTRACT"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_SNAPSHOT_OVERRIDE_RESTORE_ORDER"
elif log_class=="LEDGER_OR_TERMINAL_CONTRACT_FAILURE":
    classification="CORRECTED_CANARY_FAILED_AT_LEDGER_OR_TERMINAL_CONTRACT"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_CANARY_LEDGER_BINDING"
elif log_class=="PACKING_OR_GEOMETRY_RUNTIME_FAILURE":
    classification="CORRECTED_CANARY_FAILED_AT_PACKING_OR_GEOMETRY_RUNTIME"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_PACKING_RUNTIME_FAILURE"
elif log_class=="RC1_WITH_EMPTY_RUN_LOG":
    classification="CORRECTED_CANARY_RC1_WITH_EMPTY_LOG_ENTRYPOINT_OR_SHELL_FAILURE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_AUDIT_EXEC_ENTRYPOINT_AND_SHELL_RC"
else:
    classification="CORRECTED_CANARY_RC1_FAILURE_LOG_REQUIRES_FOCUSED_TRACE"
    next_action="R46_R14_R4_R3_R3_R6_R6_R2_TRACE_FIRST_FAILURE_FRAME"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r1-corrected-canary-failure-audit-v1",
    "audit_mode":"READ_ONLY_CORRECTED_CANARY_FAILURE_AND_PARTIAL_ARTIFACT_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "corrected_command_sha_exact":sha(COMMAND)==COMMAND_SHA,
        "corrected_guard_started":started.get("status")=="STARTED",
        "corrected_guard_failed":finished.get("status")=="FAILED",
        "corrected_return_code_1":int(finished.get("return_code",-1))==1,
        "rerun_forbidden":finished.get("rerun_permitted") is False,
        "prestate_root_count_10":int(pre.get("root_count",-1))==10,
        "explicit_exec_python_wrapper_exact":explicit_exec_exact,
        "run_log_exists":RUN_LOG.exists(),
        "run_log_nonempty":RUN_LOG.stat().st_size>0,
        "wrapper_fail_json_found":bool(fail_json),
        "wrapper_pass_json_found":bool(pass_json),
        "wave3_continuation_found":bool(wave3_continuations),
        "partial_real_artifact_found":bool(partial_real),
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "log":{
        "path":str(RUN_LOG),
        "size":RUN_LOG.stat().st_size,
        "classification":log_class,
        "line_count":len(lines),
        "fail_json_rows":fail_json,
        "pass_json_rows":pass_json,
        "pattern_matches":pattern_matches,
        "interesting_windows":interesting[:100],
        "tail":lines[-300:],
    },
    "execution_window":{
        "started_at_utc":started["started_at_utc"],
        "finished_at_utc":finished["finished_at_utc"],
        "visited_file_count":visited,
        "window_file_count":len(window_files),
        "partial_real_artifact_count":len(partial_real),
        "files":window_files[:1000],
        "partial_real_artifacts":partial_real[:500],
    },
    "wave3_continuation_candidates":wave3_continuations,
    "command":{
        "path":str(COMMAND),
        "sha256":sha(COMMAND),
        "explicit_exec_python_wrapper_exact":explicit_exec_exact,
    },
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

log=d["log"]
print("RUN_LOG_SIZE_BYTES="+str(log["size"]))
print("RUN_LOG_LINE_COUNT="+str(log["line_count"]))
print("LOG_CLASSIFICATION="+str(log["classification"]))
print("FAIL_JSON_COUNT="+str(len(log["fail_json_rows"])))
print("PASS_JSON_COUNT="+str(len(log["pass_json_rows"])))
print("PATTERN_MATCH_COUNT="+str(len(log["pattern_matches"])))
print(
    "PARTIAL_REAL_ARTIFACT_COUNT="
    +str(d["execution_window"]["partial_real_artifact_count"])
)
print(
    "WAVE3_CONTINUATION_CANDIDATE_COUNT="
    +str(len(d["wave3_continuation_candidates"]))
)

for row in log["fail_json_rows"]:
    print(
        "WRAPPER_FAIL_JSON "
        f"line={row['line']} "
        f"payload={json.dumps(row['value'],sort_keys=True)}"
    )

for row in log["pattern_matches"][:20]:
    print(
        "LOG_PATTERN "
        f"label={row['label']} match={row['match'].replace(chr(10),' ')[:3000]}"
    )

for row in log["interesting_windows"][:30]:
    print(
        "LOG_WINDOW "
        f"line={row['line']} text={row['window'].replace(chr(10),' | ')[:6000]}"
    )

for row in d["execution_window"]["partial_real_artifacts"][:50]:
    print(
        "PARTIAL_ARTIFACT "
        f"role={row['role']} size={row['size']} "
        f"contract={row.get('contract')} status={row.get('status')} "
        f"input_wave={row.get('input_wave_index')} "
        f"wave={row.get('wave_index')} "
        f"root_count={row.get('root_count')} "
        f"sims={row.get('simulations_per_root')} "
        f"path={row['path']} sha={row.get('sha256')}"
    )

for row in d["wave3_continuation_candidates"][:20]:
    print(
        "WAVE3_CONTINUATION "
        f"path={row['path']} sha={row['sha256']} "
        f"total={row['total_simulation_count']} "
        f"fresh={row['fresh_terminal_request_count']}"
    )

print("RUN_LOG_TAIL_BEGIN")
for line in log["tail"][-120:]:
    print(line)
print("RUN_LOG_TAIL_END")
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R1_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_CORRECTED_CANARY_FAILURE_AND_PARTIAL_ARTIFACT_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "CORRECTED_CANARY_ALREADY_CLAIMED=true"
  echo "CORRECTED_CANARY_RC=1"
  echo "RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |RUN_LOG_SIZE_BYTES|RUN_LOG_LINE_COUNT|LOG_CLASSIFICATION|FAIL_JSON_COUNT|PASS_JSON_COUNT|PATTERN_MATCH_COUNT|PARTIAL_REAL_ARTIFACT_COUNT|WAVE3_CONTINUATION_CANDIDATE_COUNT|WRAPPER_FAIL_JSON |LOG_PATTERN |LOG_WINDOW |PARTIAL_ARTIFACT |WAVE3_CONTINUATION )' \
    "$DETAILS" || true

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
