#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_trace_canary_post_state_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_post_state_trace.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_details.txt"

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

[ -n "${CANARY_DIR:-}" ] && [ -d "$CANARY_DIR" ] \
  || fail 2 "R46_R14_R4_R3_R3_R5_CANARY_DIR_NOT_FOUND"

PRESTATE="$CANARY_DIR/pre_execution_state.json"
POSTSTATE="$CANARY_DIR/post_execution_state.json"
RUN_LOG="$CANARY_DIR/canary_execution.log"
STARTED="$GUARD/started.json"
FINISHED="$GUARD/finished.json"

for f in "$PRESTATE" "$POSTSTATE" "$STARTED" "$FINISHED" \
         "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ -e "$RUN_LOG" ] \
  || fail 2 "RUN_LOG_FILE_NOT_FOUND:$RUN_LOG"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRESTATE" "$POSTSTATE" "$RUN_LOG" \
  "$STARTED" "$FINISHED" "$WRAPPER" "$FORMAL_RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import datetime
import hashlib
import json
import os
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
POSTSTATE=pathlib.Path(sys.argv[3]).resolve()
RUN_LOG=pathlib.Path(sys.argv[4]).resolve()
STARTED=pathlib.Path(sys.argv[5]).resolve()
FINISHED=pathlib.Path(sys.argv[6]).resolve()
WRAPPER=pathlib.Path(sys.argv[7]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[8]).resolve()

COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def root_node(document:dict):
    nodes=document.get("nodes")
    if isinstance(nodes,dict):
        rows=[row for row in nodes.values() if isinstance(row,dict)]
    elif isinstance(nodes,list):
        rows=[row for row in nodes if isinstance(row,dict)]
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

def recursive_wave_values(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if "wave" in key.lower() and isinstance(child,(int,float,str)):
                rows.append({"path":p,"value":child})
            if isinstance(child,(dict,list)):
                rows.extend(recursive_wave_values(child,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(recursive_wave_values(child,f"{path}[{idx}]"))
    return rows

def recursive_paths(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if isinstance(child,str) and child.startswith("/"):
                rows.append({"field":p,"value":child})
            if isinstance(child,(dict,list)):
                rows.extend(recursive_paths(child,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(recursive_paths(child,f"{path}[{idx}]"))
    return rows

def source_trace(path:pathlib.Path):
    source=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(source)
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

    assignments=[]
    calls=[]
    for node in ast.walk(tree):
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            targets=node.targets if isinstance(node,ast.Assign) else [node.target]
            target_text=",".join(seg(t) for t in targets)
            value_text="" if node.value is None else seg(node.value)
            combined=(target_text+" "+value_text).lower()
            if any(token in combined for token in (
                "wave","snapshot","continuation","commit",
                "persist","output","artifact",
            )):
                assignments.append({
                    "line":node.lineno,
                    "function":fn_of(node),
                    "statement":seg(node),
                })
        elif isinstance(node,ast.Call):
            name=seg(node.func)
            low=(name+" "+seg(node)).lower()
            if any(token in low for token in (
                "snapshot","serialize","persist","write",
                "commit","continuation","save",
            )):
                calls.append({
                    "line":node.lineno,
                    "function":fn_of(node),
                    "call":seg(node),
                })
    return {
        "sha256":sha(path),
        "assignments":assignments,
        "calls":calls,
    }

pre=obj(PRESTATE)
post_auditor=obj(POSTSTATE)
started=obj(STARTED)
finished=obj(FINISHED)

if str(pre.get("command_sha256"))!=COMMAND_SHA:
    raise RuntimeError("prestate command fingerprint differs")
if started.get("status")!="STARTED":
    raise RuntimeError("exactly-once guard lacks STARTED")
if finished.get("status")!="SUCCEEDED" or int(finished.get("return_code",-1))!=0:
    raise RuntimeError("canary command was not process-successful")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("guard rerun contract differs")

pre_roots=pre.get("roots") or {}
if len(pre_roots)!=10:
    raise RuntimeError("prestate root count differs")

root_ids=set(pre_roots)
sequences=defaultdict(list)
node_ids={}
for root,row in pre_roots.items():
    if isinstance(row.get("sequence"),str):
        sequences[row["sequence"]].append(root)
    if row.get("node_id") is not None:
        node_ids[str(row["node_id"])]=root

# Source wave source is already frozen by canary prestate.
source_wave=int(pre["source_wave_index"])
expected_wave=int(pre["expected_canary_wave_index"])

started_dt=datetime.datetime.fromisoformat(started["started_at_utc"])
# 15 s tolerance handles filesystem timestamp granularity / setup before runner.
threshold_ns=int((started_dt-datetime.timedelta(seconds=15)).timestamp()*1e9)

# Verify the 10 immutable source snapshots were not overwritten by the canary.
source_snapshot_unchanged={}
for root,row in sorted(pre_roots.items()):
    path=pathlib.Path(row["path"]).resolve()
    source_snapshot_unchanged[root]=(
        path.is_file()
        and sha(path)==row["sha256"]
    )

log_text=RUN_LOG.read_text(encoding="utf-8",errors="ignore")
log_lines=log_text.splitlines()
interesting_log=[
    {
        "line":idx,
        "text":line[:5000],
    }
    for idx,line in enumerate(log_lines,1)
    if re.search(
        r"(?i)(wave|snapshot|continuation|commit|persist|artifact|"
        r"result|output|root_id|status|pass|fail|error)",
        line,
    )
]
absolute_paths=sorted(set(
    match.group(0)
    for match in re.finditer(
        r"/(?:[A-Za-z0-9_.:@+\-=]+/)*[A-Za-z0-9_.:@+\-=]+",
        log_text,
    )
    if pathlib.Path(match.group(0)).exists()
))

scan_dirs=set()
for row in pre_roots.values():
    path=pathlib.Path(row["path"]).resolve()
    scan_dirs.add(path.parent)
    scan_dirs.add(path.parent.parent)

for candidate in (
    P/"cache",
    P/"outputs"/"diagnostics",
    P/"runs",
    P/"runs"/"learning_cycles",
):
    if candidate.is_dir():
        scan_dirs.add(candidate.resolve())

# Also add existing absolute directories emitted by runner log.
for raw in absolute_paths:
    path=pathlib.Path(raw)
    if path.is_dir():
        scan_dirs.add(path.resolve())
    elif path.is_file():
        scan_dirs.add(path.resolve().parent)

# Avoid scanning massive immutable resources/data trees.
skip_names={
    ".git","resources","data","node_modules","__pycache__",
    "env","venv",".venv",
}

modified_files=[]
json_candidates=[]
matched_snapshots=defaultdict(list)
aggregate_candidates=[]

seen=set()
max_files=120000
visited=0

for base in sorted(scan_dirs):
    if not base.is_dir():
        continue
    for dirpath,dirnames,filenames in os.walk(base):
        dirnames[:]=[
            name for name in dirnames
            if name not in skip_names
        ]
        for filename in filenames:
            visited+=1
            if visited>max_files:
                break
            path=(pathlib.Path(dirpath)/filename).resolve()
            if path in seen:
                continue
            seen.add(path)
            try:
                stat=path.stat()
            except OSError:
                continue
            if stat.st_mtime_ns < threshold_ns:
                continue

            rec={
                "path":str(path),
                "mtime_ns":stat.st_mtime_ns,
                "size":stat.st_size,
            }
            modified_files.append(rec)

            if path.suffix.lower()!=".json" or stat.st_size>80_000_000:
                continue

            try:
                text=path.read_text(encoding="utf-8",errors="ignore")
                document=json.loads(text)
            except Exception:
                continue
            if not isinstance(document,dict):
                continue

            waves=recursive_wave_values(document)
            node=root_node(document)
            explicit_root_candidates=[
                document.get("root_id"),
                None if node is None else node.get("root_id"),
                None if node is None else node.get("node_id"),
            ]

            matched=None
            for candidate in explicit_root_candidates:
                if candidate is None:
                    continue
                key=str(candidate)
                if key in root_ids:
                    matched=key
                    break
                if key in node_ids:
                    matched=node_ids[key]
                    break

            if matched is None and node is not None:
                sequence=node.get("sequence")
                if isinstance(sequence,str):
                    roots=sequences.get(sequence,[])
                    if len(roots)==1:
                        matched=roots[0]

            record={
                "path":str(path),
                "sha256":sha(path),
                "mtime_ns":stat.st_mtime_ns,
                "size":stat.st_size,
                "top_level_wave_index":document.get("wave_index"),
                "wave_fields":waves[:100],
                "snapshot_fingerprint":document.get("snapshot_fingerprint"),
                "has_nodes":isinstance(document.get("nodes"),(dict,list)),
                "node_count":(
                    len(document["nodes"])
                    if isinstance(document.get("nodes"),(dict,list))
                    else None
                ),
                "matched_root_id":matched,
                "root_expanded":(
                    None if node is None
                    else bool(node.get("expanded",False))
                ),
                "root_child_count":child_count(node),
                "root_visits":None if node is None else node.get("visits"),
                "root_remaining_budget":
                    None if node is None else node.get("remaining_budget"),
                "absolute_paths":recursive_paths(document)[:100],
            }
            json_candidates.append(record)

            if matched is not None and node is not None:
                matched_snapshots[matched].append(record)

            root_text_count=sum(1 for root in root_ids if root in text)
            if root_text_count>=8:
                aggregate_candidates.append({
                    **record,
                    "root_id_text_count":root_text_count,
                })
        if visited>max_files:
            break
    if visited>max_files:
        break

# Deduplicate matched root state candidates by SHA, newest first.
for root,rows in list(matched_snapshots.items()):
    unique={}
    for row in sorted(rows,key=lambda x:x["mtime_ns"],reverse=True):
        unique.setdefault(row["sha256"],row)
    matched_snapshots[root]=list(unique.values())

# Summaries independent of assumed wave number.
root_post_summary={}
for root in sorted(root_ids):
    rows=matched_snapshots.get(root,[])
    root_post_summary[root]={
        "candidate_count":len(rows),
        "actual_wave_values":sorted(set(
            str(row["top_level_wave_index"])
            for row in rows
            if row["top_level_wave_index"] is not None
        )),
        "candidates":rows[:30],
    }

wave_distribution=defaultdict(int)
for row in json_candidates:
    value=row.get("top_level_wave_index")
    if value is not None:
        wave_distribution[str(value)]+=1

exact_expected_wave_root_count=sum(
    1 for root,summary in root_post_summary.items()
    if str(expected_wave) in summary["actual_wave_values"]
)
any_post_root_candidate_count=sum(
    1 for summary in root_post_summary.values()
    if summary["candidate_count"]>0
)

new_continuation_candidates=[
    row for row in json_candidates
    if (
        "continuation" in row["path"].lower()
        or any(
            "continuation" in item["field"].lower()
            for item in row["absolute_paths"]
        )
    )
]

# Inspect static writer/persistence contract.
wrapper_trace=source_trace(WRAPPER)
formal_trace=source_trace(FORMAL_RUNNER)

all_source_snapshots_unchanged=all(source_snapshot_unchanged.values())

# Classification focuses on the systematic nature of 10/10 missing expected
# wave-3 files and distinguishes auditor-discovery mismatch from no persistence.
if exact_expected_wave_root_count==10:
    classification="WAVE3_ROOT_SNAPSHOTS_EXIST_POST_AUDITOR_DISCOVERY_BUG_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R1_REPAIR_POST_CANARY_AUDITOR_AND_VERIFY_TREE_DELTAS"
elif any_post_root_candidate_count==10:
    classification="POST_ROOT_STATES_FOUND_WITH_DIFFERENT_WAVE_OR_LOCATION_CONTRACT"
    next_action="R46_R14_R4_R3_R3_R6_R1_RECONCILE_PERSISTED_WAVE_CONTRACT_AND_VERIFY_DELTAS"
elif new_continuation_candidates or aggregate_candidates:
    classification="CANARY_AGGREGATE_PERSISTENCE_FOUND_PER_ROOT_SNAPSHOT_ASSUMPTION_REJECTED"
    next_action="R46_R14_R4_R3_R3_R6_R1_DECODE_CANARY_AGGREGATE_POST_STATE"
else:
    classification="CANARY_RC0_NO_DISCOVERABLE_POST_STATE_ARTIFACT_PERSISTENCE_PATH_TRACE_REQUIRED"
    next_action="R46_R14_R4_R3_R3_R6_R1_TRACE_RUNNER_WRITER_AND_OUTPUT_PATH"

report={
    "contract":"r46-r14-r4-r3-r3-r6-canary-post-state-trace-v1",
    "audit_mode":"READ_ONLY_POST_CANARY_ARTIFACT_AND_PERSISTENCE_TRACE",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "canary_process_rc_zero":
            finished.get("status")=="SUCCEEDED"
            and int(finished.get("return_code",-1))==0,
        "exactly_once_guard_present":True,
        "rerun_forbidden":finished.get("rerun_permitted") is False,
        "source_wave_index_2":source_wave==2,
        "expected_canary_wave_index_3":expected_wave==3,
        "pre_source_snapshots_unchanged_all_10":
            all_source_snapshots_unchanged,
        "post_auditor_reported_no_wave3_all_10":
            len((post_auditor.get("errors") or {}))==10,
        "run_log_file_exists":RUN_LOG.exists(),
        "run_log_readable_even_if_empty":RUN_LOG.exists(),
        "expected_wave3_root_snapshot_count_10":
            exact_expected_wave_root_count==10,
        "any_post_root_state_candidate_count_10":
            any_post_root_candidate_count==10,
        "aggregate_or_continuation_candidate_found":
            bool(new_continuation_candidates or aggregate_candidates),
        "cuda_hidden":
            os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "source_wave_index":source_wave,
    "expected_canary_wave_index":expected_wave,
    "source_snapshot_unchanged_by_root":source_snapshot_unchanged,
    "run_log":{
        "path":str(RUN_LOG),
        "line_count":len(log_lines),
        "interesting_lines":interesting_log[-500:],
        "existing_absolute_paths":absolute_paths[:500],
    },
    "scan":{
        "directories":[str(x) for x in sorted(scan_dirs)],
        "threshold_ns":threshold_ns,
        "visited_file_count":visited,
        "modified_file_count":len(modified_files),
        "modified_files":sorted(
            modified_files,
            key=lambda x:x["mtime_ns"],
            reverse=True,
        )[:2000],
        "json_candidate_count":len(json_candidates),
        "top_level_wave_distribution":dict(sorted(wave_distribution.items())),
        "expected_wave3_root_match_count":exact_expected_wave_root_count,
        "any_post_root_candidate_count":any_post_root_candidate_count,
        "root_post_summary":root_post_summary,
        "aggregate_candidates":aggregate_candidates[:200],
        "continuation_candidates":new_continuation_candidates[:200],
    },
    "wrapper_source_trace":wrapper_trace,
    "formal_runner_source_trace":formal_trace,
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

scan=d["scan"]
print("VISITED_FILE_COUNT="+str(scan["visited_file_count"]))
print("MODIFIED_FILE_COUNT="+str(scan["modified_file_count"]))
print("JSON_CANDIDATE_COUNT="+str(scan["json_candidate_count"]))
print("EXPECTED_WAVE3_ROOT_MATCH_COUNT="+str(scan["expected_wave3_root_match_count"]))
print("ANY_POST_ROOT_CANDIDATE_COUNT="+str(scan["any_post_root_candidate_count"]))
print(
    "TOP_LEVEL_WAVE_DISTRIBUTION="
    +json.dumps(scan["top_level_wave_distribution"],sort_keys=True)
)
print(
    "AGGREGATE_CANDIDATE_COUNT="
    +str(len(scan["aggregate_candidates"]))
)
print(
    "CONTINUATION_CANDIDATE_COUNT="
    +str(len(scan["continuation_candidates"]))
)

for root,row in sorted(scan["root_post_summary"].items()):
    print(
        "ROOT_POST_TRACE "
        f"root_id={root} candidate_count={row['candidate_count']} "
        f"waves={','.join(row['actual_wave_values']) or 'NONE'}"
    )
    for cand in row["candidates"][:5]:
        print(
            "ROOT_POST_CANDIDATE "
            f"root_id={root} wave={cand['top_level_wave_index']} "
            f"children={cand['root_child_count']} "
            f"visits={cand['root_visits']} "
            f"budget={cand['root_remaining_budget']} "
            f"path={cand['path']} sha={cand['sha256']}"
        )

for row in scan["continuation_candidates"][:20]:
    print(
        "CONTINUATION_CANDIDATE "
        f"wave={row['top_level_wave_index']} "
        f"path={row['path']} sha={row['sha256']}"
    )

for row in scan["aggregate_candidates"][:20]:
    print(
        "AGGREGATE_CANDIDATE "
        f"root_text_count={row['root_id_text_count']} "
        f"wave={row['top_level_wave_index']} "
        f"path={row['path']} sha={row['sha256']}"
    )

for row in d["run_log"]["interesting_lines"][-80:]:
    text=row["text"].replace("\n"," ")
    print(f"RUN_LOG line={row['line']} text={text}")
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R1_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_POST_CANARY_ARTIFACT_AND_PERSISTENCE_TRACE"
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
  echo "PREVIOUS_R3_R6_FAILURE=EMPTY_RUN_LOG_REJECTED_BY_NONEMPTY_CHECK"
  echo "RUN_LOG_EMPTY_ALLOWED=true"
  echo "RUN_LOG_SIZE_BYTES=$(stat -c %s "$RUN_LOG" 2>/dev/null || echo UNKNOWN)"

  grep -E \
'^(NEXT_ACTION|CHECK |VISITED_FILE_COUNT|MODIFIED_FILE_COUNT|JSON_CANDIDATE_COUNT|EXPECTED_WAVE3_ROOT_MATCH_COUNT|ANY_POST_ROOT_CANDIDATE_COUNT|TOP_LEVEL_WAVE_DISTRIBUTION|AGGREGATE_CANDIDATE_COUNT|CONTINUATION_CANDIDATE_COUNT|ROOT_POST_TRACE |ROOT_POST_CANDIDATE |CONTINUATION_CANDIDATE |AGGREGATE_CANDIDATE |RUN_LOG )' \
    "$DETAILS" || true

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
