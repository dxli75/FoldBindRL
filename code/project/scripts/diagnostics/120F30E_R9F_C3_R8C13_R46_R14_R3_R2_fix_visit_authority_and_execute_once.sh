#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_same_tree_continuation_${STAMP}"
PRE="$OUT/preflight.json"
POST="$OUT/post_execution_audit.json"
STDOUT_LOG="$OUT/runner.stdout.log"
STDERR_LOG="$OUT/runner.stderr.log"
BEFORE_PATHS="$OUT/json_paths.before.txt"
AFTER_PATHS="$OUT/json_paths.after.txt"
NEW_PATHS="$OUT/json_paths.new.txt"
SUMMARY="$OUT/summary.txt"
GUARD_ROOT="$PROJECT/outputs/diagnostics/r46_r14_execution_guards"

mkdir -p "$OUT" "$GUARD_ROOT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*" | tee -a "$SUMMARY"
    exit "$rc"
}

LATEST_RUNTIME="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_freeze_gpu_continuation_runtime_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_REPAIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1_patch_continuation_restore_binding_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_MAPPING="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R1_R1_resolve_intermediate_wave_and_inventory_semantics_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_FINAL="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1_full_five_persisted_state_and_continuation_input_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R3_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_REPAIR:-}" ] && [ -d "$LATEST_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_MAPPING:-}" ] && [ -d "$LATEST_MAPPING" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_FINAL:-}" ] && [ -d "$LATEST_FINAL" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"

RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r3_r3_runtime_preflight.json"
RUNTIME_ENV="$LATEST_RUNTIME/r46_r14_runtime.env"
FROZEN_COMMAND="$LATEST_RUNTIME/r46_r14_frozen_execution_command.sh"
REPAIR_REPORT="$LATEST_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
MAPPING_ENV="$LATEST_MAPPING/r46_r14_exact_runner_mapping.env"
FINAL_REPORT="$LATEST_FINAL/r46_r13_r3_r3_full_persisted_state.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$RUNTIME_REPORT" "$RUNTIME_ENV" "$FROZEN_COMMAND" \
         "$REPAIR_REPORT" "$MAPPING_ENV" "$FINAL_REPORT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

bash -n "$FROZEN_COMMAND"

# Preflight is strict and also computes the one-time execution fingerprint.
"$PYTHON" - \
  "$PROJECT" "$RUNTIME_REPORT" "$RUNTIME_ENV" "$FROZEN_COMMAND" \
  "$REPAIR_REPORT" "$MAPPING_ENV" "$FINAL_REPORT" "$RUNNER" \
  >"$PRE" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_ENV=pathlib.Path(sys.argv[3]).resolve()
FROZEN_COMMAND=pathlib.Path(sys.argv[4]).resolve()
REPAIR_REPORT=pathlib.Path(sys.argv[5]).resolve()
MAPPING_ENV=pathlib.Path(sys.argv[6]).resolve()
FINAL_REPORT=pathlib.Path(sys.argv[7]).resolve()
RUNNER=pathlib.Path(sys.argv[8]).resolve()

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def canonical_sha(value:Any)->str:
    blob=json.dumps(
        value,sort_keys=True,separators=(",",":"),ensure_ascii=False
    ).encode("utf-8")
    return hashlib.sha256(blob).hexdigest()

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

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for value in x.values():
            yield from walk(value)
    elif isinstance(x,list):
        for value in x:
            yield from walk(value)

def inventory_rows(doc:dict):
    rows=doc.get("output_tree_snapshots")
    if not isinstance(rows,list):
        raise RuntimeError("output_tree_snapshots absent")
    result={}
    for row in rows:
        root=str(row["root_id"])
        if root in result:
            raise RuntimeError(f"duplicate root in inventory: {root}")
        result[root]=row
    return result

runtime=obj(RUNTIME_REPORT)
repair=obj(REPAIR_REPORT)
final=obj(FINAL_REPORT)
renv=load_env(RUNTIME_ENV)
menv=load_env(MAPPING_ENV)

if runtime.get("continuation_execution_input_ready") is not True:
    raise RuntimeError("post-repair runtime is not execution-ready")
if runtime.get("old_pre_repair_frozen_command_invalidated") is not True:
    raise RuntimeError("post-repair runtime does not invalidate old command")

runner_sha=sha(RUNNER)
repair_runner_sha=str(repair.get("runner_sha256_after") or "")
runtime_runner_sha=str(
    runtime["artifact_inventory"]["runner"]["sha256"]
)
if not (
    runner_sha==repair_runner_sha==runtime_runner_sha
    =="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
):
    raise RuntimeError(
        "runner SHA authority differs: "
        +json.dumps({
            "actual":runner_sha,
            "repair":repair_runner_sha,
            "runtime":runtime_runner_sha,
        },sort_keys=True)
    )

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_patch_checks={
    "overlay_marker_exact":
        runner_source.count("R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1")==1,
    "merged_snapshot_map_present":
        "merged_snapshot_by_root" in runner_source,
    "historical_snapshot_map_present":
        "historical_snapshot_by_root" in runner_source,
    "per_root_workplan_present":
        "expected_restore_workplan_sha256" in runner_source,
    "old_global_binding_absent":
        "expected_search_workplan_sha256=workplan_path.stem"
        not in runner_source,
}
if not all(runner_patch_checks.values()):
    raise RuntimeError(
        "runner patch contract differs: "
        +json.dumps(runner_patch_checks,sort_keys=True)
    )

if pathlib.Path(runtime["frozen_command"]).resolve()!=FROZEN_COMMAND:
    raise RuntimeError("runtime report frozen command path differs")
if sha(FROZEN_COMMAND)!=runtime["frozen_command_sha256"]:
    raise RuntimeError("frozen command SHA differs")
if pathlib.Path(runtime["frozen_runtime_env"]).resolve()!=RUNTIME_ENV:
    raise RuntimeError("runtime report env path differs")
if sha(RUNTIME_ENV)!=runtime["frozen_runtime_env_sha256"]:
    raise RuntimeError("frozen runtime env SHA differs")

command_text=FROZEN_COMMAND.read_text(encoding="utf-8",errors="ignore")
command_checks={
    "cuda_visible_devices_3":
        "CUDA_VISIBLE_DEVICES=3" in command_text,
    "write_exactly_once":
        command_text.count("--write")==1,
    "runner_path_present":
        str(RUNNER) in command_text,
    "project_root_present":
        str(P) in command_text,
    "simulations_32":
        re.search(r"--simulations-per-root(?:\s+|=)32(?:\s|$)",command_text)
        is not None,
    "inference_batch_16":
        re.search(r"--inference-batch-size(?:\s+|=)16(?:\s|$)",command_text)
        is not None,
    "terminal_budget_16":
        re.search(r"--terminal-candidate-budget(?:\s+|=)16(?:\s|$)",command_text)
        is not None,
    "max_candidates_2":
        re.search(r"--maximum-candidates-per-root(?:\s+|=)2(?:\s|$)",command_text)
        is not None,
    "physical_gpu_3":
        re.search(r"--physical-gpu-id(?:\s+|=)3(?:\s|$)",command_text)
        is not None,
}
if not all(command_checks.values()):
    raise RuntimeError(
        "frozen command contract differs: "
        +json.dumps(command_checks,sort_keys=True)
    )

expected_scalars={
    "physical_gpu_id":3,
    "simulations_per_root":32,
    "inference_batch_size":16,
    "terminal_candidate_budget":16,
    "maximum_candidates_per_root":2,
}
for key,value in expected_scalars.items():
    if int(runtime["runtime_scalars"][key])!=value:
        raise RuntimeError(
            f"runtime scalar differs: {key}={runtime['runtime_scalars'][key]}"
        )
if int(runtime["on_demand_candidate_limit"])!=8:
    raise RuntimeError("on-demand candidate limit differs")
if abs(float(runtime["on_demand_cumulative_probability"])-0.95)>1e-12:
    raise RuntimeError("on-demand cumulative probability differs")

# Re-hash every frozen file artifact before execution.
artifact_checks={}
for label,row in runtime["artifact_inventory"].items():
    path=pathlib.Path(row["path"]).resolve()
    if not path.exists():
        raise RuntimeError(f"frozen artifact missing: {label}:{path}")
    actual=sha(path)
    expected=str(row["sha256"])
    artifact_checks[label]=actual==expected
    if actual!=expected:
        raise RuntimeError(
            f"frozen artifact changed: {label}:{actual}!={expected}"
        )

# Reconstruct correct 8+2 input snapshot authority and capture the exact
# pre-search event guards for the post-execution audit.
backup_commit=obj(pathlib.Path(menv["R14_BACKUP_COMMIT"]).resolve())
historical_commit=obj(
    pathlib.Path(menv["R14_HISTORICAL_BACKUP_COMMIT"]).resolve()
)
current=inventory_rows(backup_commit)
historical_all=inventory_rows(historical_commit)

# Root-set authority comes from the validated runner-repair report. The
# R13 final report is the snapshot inventory authority, but it does not expose
# historical_root_ids / primary_root_ids as top-level fields.
historical_roots={
    str(value) for value in repair.get("historical_root_ids",[])
}
primary_roots={
    str(value) for value in repair.get("primary_root_ids",[])
}
if len(historical_roots)!=2:
    raise RuntimeError(
        f"repair-report historical root count={len(historical_roots)}"
    )
if len(primary_roots)!=8:
    raise RuntimeError(
        f"repair-report primary root count={len(primary_roots)}"
    )
if not primary_roots.isdisjoint(historical_roots):
    raise RuntimeError("repair-report primary/historical roots overlap")

final_snapshot_rows=final.get("final_snapshot_inventory")
if not isinstance(final_snapshot_rows,list) or len(final_snapshot_rows)!=10:
    raise RuntimeError(
        "R13 final_snapshot_inventory is absent or not 10 roots"
    )
final_root_ids={
    str(row["root_id"])
    for row in final_snapshot_rows
    if isinstance(row,dict) and row.get("root_id") is not None
}
if final_root_ids != primary_roots | historical_roots:
    raise RuntimeError(
        "repair-report root partition differs from R13 final inventory"
    )

historical={
    root:row for root,row in historical_all.items()
    if root in historical_roots
}
merged=dict(current)
for root in historical_roots:
    merged[root]=historical[root]

if len(merged)!=10 or set(merged)!=primary_roots|historical_roots:
    raise RuntimeError("effective 10-root snapshot inventory differs")

input_snapshots={}
all_event_ids=set()
total_events=0
for root,row in sorted(merged.items()):
    path=pathlib.Path(str(row["cache_path"])).resolve()
    document=obj(path)
    events=document.get("applied_terminal_event_ids")
    if not isinstance(events,list):
        raise RuntimeError(f"input snapshot events absent for root {root}")
    event_ids={str(value) for value in events}
    if len(event_ids)!=len(events):
        raise RuntimeError(f"input snapshot duplicate event ids for root {root}")
    all_event_ids.update(event_ids)
    total_events+=len(event_ids)
    root_visits_value=row.get("root_visits")
    if not isinstance(root_visits_value,int) or isinstance(root_visits_value,bool):
        raise RuntimeError(
            f"commit inventory root_visits is not an integer for {root}: "
            f"{root_visits_value!r}"
        )
    if root_visits_value < 0:
        raise RuntimeError(
            f"commit inventory root_visits is negative for {root}: "
            f"{root_visits_value}"
        )

    input_snapshots[root]={
        "path":str(path),
        "sha256":sha(path),
        "root_visits":int(root_visits_value),
        "root_visits_authority":"COMMIT_INVENTORY_ROW_ROOT_VISITS",
        "applied_terminal_event_ids":sorted(event_ids),
        "search_workplan_sha256":
            str(document.get("search_workplan_sha256")),
    }

if total_events!=7 or len(all_event_ids)!=7:
    raise RuntimeError(
        f"input applied terminal events total={total_events} unique={len(all_event_ids)}"
    )

source_wave=obj(pathlib.Path(menv["R14_SOURCE_WAVE_MANIFEST"]).resolve())
source_wave_index=int(source_wave["wave_index"])
ledger_before=obj(pathlib.Path(renv["R14_CANDIDATE_LEDGER"]).resolve())

execution_identity={
    "stage":"R46_R14_R3",
    "runtime_report_sha256":sha(RUNTIME_REPORT),
    "runtime_env_sha256":sha(RUNTIME_ENV),
    "frozen_command_sha256":sha(FROZEN_COMMAND),
    "runner_sha256":runner_sha,
    "checkpoint_sha256":runtime["checkpoint_sha256"],
    "source_wave_sha256":runtime["exact_lineage_mapping"]["source_wave_sha256"],
    "backup_commit_sha256":runtime["exact_lineage_mapping"]["backup_commit_sha256"],
    "historical_backup_commit_sha256":
        runtime["exact_lineage_mapping"]["historical_backup_commit_sha256"],
    "candidate_ledger_sha256":runtime["candidate_ledger_sha256"],
    "simulations_per_root":32,
    "root_count":10,
}
execution_fingerprint=canonical_sha(execution_identity)

preflight={
    "contract":"r46-r14-r3-one-time-execution-preflight-v1",
    "execution_identity":execution_identity,
    "execution_fingerprint":execution_fingerprint,
    "runtime_report":str(RUNTIME_REPORT),
    "runtime_env":str(RUNTIME_ENV),
    "frozen_command":str(FROZEN_COMMAND),
    "runner":str(RUNNER),
    "runner_patch_checks":runner_patch_checks,
    "command_checks":command_checks,
    "artifact_checks":artifact_checks,
    "root_set_authority":
        "R46_R14_R2_R3_R2_R1_RUNNER_REPAIR_REPORT",
    "input_root_visit_authority":
        "MERGED_COMMIT_INVENTORY_ROW_ROOT_VISITS",
    "historical_root_ids":sorted(historical_roots),
    "primary_root_ids":sorted(primary_roots),
    "final_inventory_root_ids":sorted(final_root_ids),
    "input_snapshots":input_snapshots,
    "input_applied_terminal_event_ids":sorted(all_event_ids),
    "input_applied_terminal_event_count":total_events,
    "source_wave_index":source_wave_index,
    "candidate_ledger_path_before":renv["R14_CANDIDATE_LEDGER"],
    "candidate_ledger_sha256_before":renv["R14_CANDIDATE_LEDGER_SHA256"],
    "candidate_ledger_document_before":ledger_before,
    "expected_total_simulations":320,
    "one_time_execution_ready":True,
}
print(json.dumps(preflight,indent=2,sort_keys=True))
PY

EXECUTION_FINGERPRINT="$(
  "$PYTHON" - "$PRE" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))["execution_fingerprint"])
PY
)"
[ -n "$EXECUTION_FINGERPRINT" ] || fail 2 "EXECUTION_FINGERPRINT_EMPTY"

GUARD_DIR="$GUARD_ROOT/$EXECUTION_FINGERPRINT"
if ! mkdir "$GUARD_DIR" 2>/dev/null; then
  echo "CLASSIFICATION=R46_R14_R3_R2_ONE_TIME_EXECUTION_ALREADY_STARTED_OR_COMPLETED"
  echo "EXECUTION_FINGERPRINT=$EXECUTION_FINGERPRINT"
  echo "GUARD_DIR=$GUARD_DIR"
  echo "AUTOMATIC_RETRY_BLOCKED=true"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R2_STATUS=BLOCKED_DUPLICATE"
  exit 90
fi

"$PYTHON" - "$PRE" "$GUARD_DIR/started.json" <<'PY'
import datetime,json,pathlib,socket,sys,os
pre=json.load(open(sys.argv[1]))
out=pathlib.Path(sys.argv[2])
doc={
    "contract":"r46-r14-r3-one-time-execution-guard-v1",
    "execution_fingerprint":pre["execution_fingerprint"],
    "execution_identity":pre["execution_identity"],
    "started_at_utc":datetime.datetime.now(
        datetime.timezone.utc
    ).isoformat(),
    "host":socket.gethostname(),
    "wrapper_pid":os.getppid(),
    "status":"STARTED",
    "automatic_retry_allowed":False,
}
out.write_text(json.dumps(doc,indent=2,sort_keys=True),encoding="utf-8")
PY

# Capture all pre-existing JSON paths outside this execution's own report dir.
"$PYTHON" - "$PROJECT" "$OUT" "$GUARD_ROOT" >"$BEFORE_PATHS" <<'PY'
import pathlib,sys
project=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()
guard=pathlib.Path(sys.argv[3]).resolve()
paths=[]
for path in project.rglob("*.json"):
    path=path.resolve()
    if out in path.parents or guard in path.parents:
        continue
    paths.append(str(path))
print("\n".join(sorted(set(paths))))
PY

START_NS="$(date +%s%N)"

# EXACTLY ONE execution. No retry, no loop, no fallback invocation.
set +e
"$FROZEN_COMMAND" >"$STDOUT_LOG" 2>"$STDERR_LOG"
RUNNER_RC=$?
set -e

END_NS="$(date +%s%N)"

"$PYTHON" - "$GUARD_DIR/started.json" "$GUARD_DIR/finished.json" \
  "$RUNNER_RC" "$START_NS" "$END_NS" <<'PY'
import datetime,json,pathlib,sys
started=json.load(open(sys.argv[1]))
doc={
    **started,
    "status":"FINISHED",
    "runner_rc":int(sys.argv[3]),
    "start_time_ns":int(sys.argv[4]),
    "end_time_ns":int(sys.argv[5]),
    "finished_at_utc":datetime.datetime.now(
        datetime.timezone.utc
    ).isoformat(),
    "automatic_retry_allowed":False,
}
pathlib.Path(sys.argv[2]).write_text(
    json.dumps(doc,indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

"$PYTHON" - "$PROJECT" "$OUT" "$GUARD_ROOT" >"$AFTER_PATHS" <<'PY'
import pathlib,sys
project=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()
guard=pathlib.Path(sys.argv[3]).resolve()
paths=[]
for path in project.rglob("*.json"):
    path=path.resolve()
    if out in path.parents or guard in path.parents:
        continue
    paths.append(str(path))
print("\n".join(sorted(set(paths))))
PY

comm -13 "$BEFORE_PATHS" "$AFTER_PATHS" >"$NEW_PATHS" || true

# Post execution audit uses real written artifacts. It runs even when runner RC
# is nonzero so partial writes are documented, but it never retries execution.
set +e
"$PYTHON" - \
  "$PROJECT" "$PRE" "$RUNTIME_REPORT" "$RUNTIME_ENV" "$MAPPING_ENV" \
  "$FINAL_REPORT" "$RUNNER" "$RUNNER_RC" "$START_NS" \
  "$NEW_PATHS" "$STDOUT_LOG" "$STDERR_LOG" \
  >"$POST" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRE=pathlib.Path(sys.argv[2]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[3]).resolve()
RUNTIME_ENV=pathlib.Path(sys.argv[4]).resolve()
MAPPING_ENV=pathlib.Path(sys.argv[5]).resolve()
FINAL_REPORT=pathlib.Path(sys.argv[6]).resolve()
RUNNER=pathlib.Path(sys.argv[7]).resolve()
RUNNER_RC=int(sys.argv[8])
START_NS=int(sys.argv[9])
NEW_PATHS_FILE=pathlib.Path(sys.argv[10]).resolve()
STDOUT_LOG=pathlib.Path(sys.argv[11]).resolve()
STDERR_LOG=pathlib.Path(sys.argv[12]).resolve()

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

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

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for value in x.values():
            yield from walk(value)
    elif isinstance(x,list):
        for value in x:
            yield from walk(value)

def recursive_values(doc:Any,key:str):
    return [
        row[key]
        for row in walk(doc)
        if isinstance(row,dict) and row.get(key) is not None
    ]

def candidate_ids(doc:Any)->set[str]:
    ids=set()
    for row in walk(doc):
        if not isinstance(row,dict):
            continue
        for key,value in row.items():
            low=str(key).lower()
            if low=="candidate_id" and isinstance(value,str):
                ids.add(value)
            elif low in {
                "candidate_ids","issued_candidate_ids",
                "issued_ids","terminal_candidate_ids",
            } and isinstance(value,list):
                ids.update(str(x) for x in value)
    return ids

def find_snapshot_lists(doc:Any):
    found=[]
    for row in walk(doc):
        if not isinstance(row,dict):
            continue
        for key,value in row.items():
            if not isinstance(value,list) or not value:
                continue
            if not all(isinstance(x,dict) for x in value):
                continue
            roots=[
                str(x.get("root_id"))
                for x in value
                if x.get("root_id") is not None
            ]
            if len(roots)!=len(value):
                continue
            if len(set(roots))!=len(roots):
                continue
            if all(
                isinstance(x.get("cache_path"),str)
                or isinstance(x.get("artifact_sha256"),str)
                or isinstance(x.get("tree_snapshot_sha256"),str)
                for x in value
            ):
                found.append((str(key),value))
    return found

pre=obj(PRE)
runtime=obj(RUNTIME_REPORT)
renv=load_env(RUNTIME_ENV)
menv=load_env(MAPPING_ENV)
final=obj(FINAL_REPORT)

new_paths=[
    pathlib.Path(line.strip()).resolve()
    for line in NEW_PATHS_FILE.read_text(
        encoding="utf-8",errors="ignore"
    ).splitlines()
    if line.strip()
]

# Include all JSON files created/modified after start, because some output
# locations may already contain a content-addressed path discovered by another
# code path. Content matching below remains strict.
recent_paths=set(new_paths)
for root in (P/"cache",P/"outputs"):
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            if path.stat().st_mtime_ns>=START_NS:
                recent_paths.add(path.resolve())
        except FileNotFoundError:
            pass

recent_docs=[]
parse_errors=[]
for path in sorted(recent_paths):
    try:
        d=obj(path)
    except Exception as exc:
        parse_errors.append({"path":str(path),"error":str(exc)})
        continue
    recent_docs.append((path,d))

source_wave_sha=runtime["exact_lineage_mapping"]["source_wave_sha256"]
backup_commit_sha=runtime["exact_lineage_mapping"]["backup_commit_sha256"]
historical_workplan_sha=runtime[
    "exact_lineage_mapping"
]["historical_task_workplan_sha256"]
historical_commit_sha=runtime[
    "exact_lineage_mapping"
]["historical_backup_commit_sha256"]
checkpoint_sha=runtime["checkpoint_sha256"]

def is_continuation_result(doc):
    return (
        str(doc.get("source_wave_manifest_sha256"))==source_wave_sha
        and str(doc.get("source_native_backup_commit_sha256"))
            ==backup_commit_sha
        and str(doc.get("source_historical_task_workplan_sha256"))
            ==historical_workplan_sha
        and str(doc.get("source_historical_backup_commit_sha256"))
            ==historical_commit_sha
        and str(doc.get("checkpoint_sha256"))==checkpoint_sha
        and int(doc.get("root_count",-1))==10
        and int(doc.get("simulations_per_root",-1))==32
    )

continuation_candidates=[
    (path,d) for path,d in recent_docs
    if is_continuation_result(d)
]
if len(continuation_candidates)!=1:
    # Fallback to all project JSONs only if recent-diff discovery was
    # insufficient; require a unique matching result with wave_index greater
    # than the source.
    all_matches=[]
    for root in (P/"cache",P/"outputs"):
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            try:
                d=obj(path)
            except Exception:
                continue
            if is_continuation_result(d):
                try:
                    if int(d.get("wave_index",-1))>int(pre["source_wave_index"]):
                        all_matches.append((path.resolve(),d))
                except Exception:
                    pass
    # dedupe by path
    unique={}
    for path,d in all_matches:
        unique[str(path)]=(path,d)
    continuation_candidates=list(unique.values())

if len(continuation_candidates)!=1:
    result_doc=None
    result_path=None
    continuation_resolution_error=(
        f"continuation result candidate count={len(continuation_candidates)}"
    )
else:
    result_path,result_doc=continuation_candidates[0]
    continuation_resolution_error=None

checks={
    "runner_rc_zero":RUNNER_RC==0,
    "continuation_result_unique":result_doc is not None,
}
details={}

if result_doc is not None:
    input_visits=result_doc.get("input_root_visit_counts")
    output_visits=result_doc.get("output_root_visit_counts")
    visit_checks={}
    if isinstance(input_visits,dict) and isinstance(output_visits,dict):
        for root,value in input_visits.items():
            if root not in output_visits:
                visit_checks[root]=False
                continue
            visit_checks[root]=(
                int(output_visits[root])-int(value)==32
            )
    checks.update({
        "total_simulations_320":
            int(result_doc.get("total_simulation_count",-1))==320,
        "root_count_10":
            int(result_doc.get("root_count",-1))==10,
        "visit_maps_cover_10":
            isinstance(input_visits,dict)
            and isinstance(output_visits,dict)
            and len(input_visits)==10
            and len(output_visits)==10
            and set(input_visits)==set(output_visits),
        "every_root_visit_delta_32":
            len(visit_checks)==10 and all(visit_checks.values()),
        "preserved_terminal_events_7":
            int(result_doc.get("preserved_terminal_event_count",-1))==7,
        "preserved_native_backups_7":
            int(result_doc.get("preserved_native_terminal_backup_count",-1))==7,
        "candidate_ledger_reset_false":
            result_doc.get("candidate_ledger_reset") is False,
        "candidate_ledger_before_7":
            int(result_doc.get("candidate_ledger_issued_count_before",-1))==7,
        "candidate_ledger_after_not_less_than_before":
            int(result_doc.get("candidate_ledger_issued_count_after",-1))>=7,
        "same_run_q_visit_reuse_verified":
            result_doc.get("same_run_q_visit_reuse_verified") is True,
        "fresh_candidate_exclusion_verified":
            result_doc.get("fresh_candidate_exclusion_verified") is True,
        "model_checkpoint_unchanged":
            result_doc.get("model_and_checkpoint_unchanged") is True,
        "physical_gpu_3":
            int(result_doc.get("physical_gpu_id",-1))==3,
        "gpu_binding_verified":
            result_doc.get("gpu_binding_verified") is True,
        "next_wave_index_exact":
            int(result_doc.get("wave_index",-1))
            ==int(pre["source_wave_index"])+1,
    })

    fresh=int(result_doc.get("fresh_terminal_request_count",0))
    ledger_before=int(result_doc.get("candidate_ledger_issued_count_before",0))
    ledger_after=int(result_doc.get("candidate_ledger_issued_count_after",0))
    checks["ledger_growth_equals_fresh_terminal_requests"]=(
        ledger_after-ledger_before==fresh
    )

    # Resolve new candidate ledger from the output wave/result if path/SHA is
    # emitted. If only SHA is emitted, resolve uniquely in the project.
    ledger_paths=[]
    for key in (
        "terminal_candidate_ledger_cache_path",
        "candidate_ledger_cache_path",
    ):
        for value in recursive_values(result_doc,key):
            if isinstance(value,str):
                p=pathlib.Path(value)
                if p.is_absolute() and p.exists():
                    ledger_paths.append(p.resolve())
    ledger_shas=[]
    for key in (
        "terminal_candidate_ledger_artifact_sha256",
        "candidate_ledger_artifact_sha256",
        "candidate_ledger_sha256",
    ):
        for value in recursive_values(result_doc,key):
            if isinstance(value,str) and re.fullmatch(r"[0-9a-f]{64}",value):
                ledger_shas.append(value)
    ledger_paths=list(dict.fromkeys(ledger_paths))
    ledger_shas=list(dict.fromkeys(ledger_shas))
    if not ledger_paths and len(ledger_shas)==1:
        ledger_paths=[
            p.resolve() for p in P.rglob(f"{ledger_shas[0]}.json")
            if p.is_file()
        ]
        ledger_paths=list(dict.fromkeys(ledger_paths))

    new_ledger=None
    new_ledger_path=None
    if len(ledger_paths)==1:
        new_ledger_path=ledger_paths[0]
        try:
            new_ledger=obj(new_ledger_path)
        except Exception:
            new_ledger=None

    if new_ledger is not None:
        old_ledger=obj(
            pathlib.Path(pre["candidate_ledger_path_before"]).resolve()
        )
        old_ids=candidate_ids(old_ledger)
        new_ids=candidate_ids(new_ledger)
        checks.update({
            "new_ledger_contract_exact":
                new_ledger.get("contract")
                =="interleaved-terminal-candidate-ledger-v1",
            "new_ledger_content_addressed":
                sha(new_ledger_path)==new_ledger_path.stem,
            "old_ledger_ids_preserved":
                old_ids<=new_ids,
            "new_ledger_candidate_id_growth_matches_fresh_when_ids_available":
                (
                    len(new_ids-old_ids)==fresh
                    if old_ids or new_ids
                    else True
                ),
        })
    else:
        # The core result itself is authoritative for ledger reuse; absence of
        # an independently resolvable path is recorded rather than guessed.
        checks["new_ledger_resolved"]=False

    # Resolve output snapshot references from the result/wave artifact.
    snapshot_lists=find_snapshot_lists(result_doc)
    exact_snapshot_lists=[]
    output_root_keys=(
        set(output_visits)
        if isinstance(output_visits,dict)
        else set()
    )
    for key,rows in snapshot_lists:
        roots={str(x["root_id"]) for x in rows}
        if len(rows)==10 and roots==output_root_keys:
            exact_snapshot_lists.append((key,rows))

    if len(exact_snapshot_lists)==1:
        snapshot_key,snapshot_rows=exact_snapshot_lists[0]
        output_snapshots={}
        output_event_ids=set()
        per_root_event_guard_exact={}
        per_root_visit_exact={}
        for row in snapshot_rows:
            root=str(row["root_id"])
            cache_path=row.get("cache_path")
            sha_value=(
                row.get("artifact_sha256")
                or row.get("tree_snapshot_sha256")
                or row.get("snapshot_sha256")
            )
            path=None
            if isinstance(cache_path,str):
                p=pathlib.Path(cache_path)
                if p.is_absolute() and p.exists():
                    path=p.resolve()
            if path is None and isinstance(sha_value,str):
                matches=[
                    p.resolve() for p in P.rglob(f"{sha_value}.json")
                    if p.is_file()
                ]
                if len(matches)==1:
                    path=matches[0]
            if path is None:
                raise RuntimeError(
                    f"cannot resolve output snapshot for root {root}"
                )
            document=obj(path)
            events={
                str(x)
                for x in document.get("applied_terminal_event_ids",[])
            }
            output_event_ids.update(events)
            expected_events=set(
                pre["input_snapshots"][root][
                    "applied_terminal_event_ids"
                ]
            )
            per_root_event_guard_exact[root]=(events==expected_events)
            observed_visits=None
            observed_visit_source=None
            for visit_key in ("root_visit_count","root_visits"):
                visit_value=document.get(visit_key)
                if isinstance(visit_value,int) and not isinstance(visit_value,bool):
                    observed_visits=int(visit_value)
                    observed_visit_source=f"SNAPSHOT_DOCUMENT:{visit_key}"
                    break

            # Some packing-puct-tree-snapshot-v1 serializations do not expose
            # root visits at document top-level. In that case we do not invent
            # a value; the authoritative +32 proof remains the runner's
            # input_root_visit_counts/output_root_visit_counts together with
            # production audit_wave_reuse().
            if observed_visits is None:
                per_root_visit_exact[root]=None
            else:
                per_root_visit_exact[root]=(
                    observed_visits==int(output_visits[root])
                )

            output_snapshots[root]={
                "path":str(path),
                "sha256":sha(path),
                "root_visits":observed_visits,
                "root_visits_source":observed_visit_source,
                "applied_terminal_event_ids":sorted(events),
            }

        checks.update({
            "output_snapshot_list_unique":True,
            "all_input_terminal_event_guards_preserved":
                all(per_root_event_guard_exact.values())
                and len(per_root_event_guard_exact)==10,
            "output_terminal_event_union_exact_7":
                output_event_ids
                ==set(pre["input_applied_terminal_event_ids"]),
            "output_snapshot_visit_crosscheck_no_conflicts":
                len(per_root_visit_exact)==10
                and all(
                    value is not False
                    for value in per_root_visit_exact.values()
                ),
        })
        details["output_snapshot_reference_key"]=snapshot_key
        details["output_snapshots"]=output_snapshots
        details["per_root_event_guard_exact"]=per_root_event_guard_exact
        details["per_root_visit_exact"]=per_root_visit_exact
    else:
        checks["output_snapshot_list_unique"]=False
        details["snapshot_list_candidate_count"]=len(exact_snapshot_lists)

    details.update({
        "continuation_result_path":str(result_path),
        "continuation_result_sha256":sha(result_path),
        "visit_checks":visit_checks,
        "fresh_terminal_request_count":fresh,
        "candidate_ledger_issued_count_before":ledger_before,
        "candidate_ledger_issued_count_after":ledger_after,
        "new_candidate_ledger_path":
            None if new_ledger_path is None else str(new_ledger_path),
        "new_candidate_ledger_sha256":
            None if new_ledger_path is None else sha(new_ledger_path),
    })

# Verify frozen immutable inputs remain unchanged after execution. Output
# artifacts are separate content-addressed files, so source authorities should
# not be mutated.
immutable_post_checks={}
for label,row in runtime["artifact_inventory"].items():
    path=pathlib.Path(row["path"]).resolve()
    actual=sha(path)
    expected=str(row["sha256"])
    immutable_post_checks[label]=(actual==expected)
checks["all_frozen_input_artifacts_unchanged"]=all(
    immutable_post_checks.values()
)

required_true_keys=[
    "runner_rc_zero",
    "continuation_result_unique",
    "all_frozen_input_artifacts_unchanged",
]
if result_doc is not None:
    required_true_keys.extend([
        "total_simulations_320",
        "root_count_10",
        "visit_maps_cover_10",
        "every_root_visit_delta_32",
        "preserved_terminal_events_7",
        "preserved_native_backups_7",
        "candidate_ledger_reset_false",
        "candidate_ledger_before_7",
        "candidate_ledger_after_not_less_than_before",
        "same_run_q_visit_reuse_verified",
        "fresh_candidate_exclusion_verified",
        "model_checkpoint_unchanged",
        "physical_gpu_3",
        "gpu_binding_verified",
        "next_wave_index_exact",
        "ledger_growth_equals_fresh_terminal_requests",
        "output_snapshot_list_unique",
        "all_input_terminal_event_guards_preserved",
        "output_terminal_event_union_exact_7",
        "output_snapshot_visit_crosscheck_no_conflicts",
    ])

post_pass=all(checks.get(key) is True for key in required_true_keys)

report={
    "contract":"r46-r14-r3-real-same-tree-continuation-audit-v1",
    "runner_rc":RUNNER_RC,
    "post_execution_pass":post_pass,
    "checks":checks,
    "required_true_keys":required_true_keys,
    "details":details,
    "new_json_path_count":len(new_paths),
    "new_json_paths":[str(x) for x in new_paths],
    "recent_json_parse_errors":parse_errors,
    "continuation_resolution_error":continuation_resolution_error,
    "immutable_post_checks":immutable_post_checks,
    "stdout_log":str(STDOUT_LOG),
    "stderr_log":str(STDERR_LOG),
    "execution_fingerprint":pre["execution_fingerprint"],
    "automatic_retry_allowed":False,
    "execution_invocation_count":1,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY
POST_AUDIT_RC=$?
set -e

"$PYTHON" - "$GUARD_DIR/finished.json" "$POST" "$GUARD_DIR/final.json" \
  "$POST_AUDIT_RC" <<'PY'
import json,pathlib,sys
finished=json.load(open(sys.argv[1]))
post_path=pathlib.Path(sys.argv[2])
post=None
if post_path.exists():
    try:
        post=json.load(open(post_path))
    except Exception:
        post=None
final={
    **finished,
    "post_audit_rc":int(sys.argv[4]),
    "post_execution_pass":
        bool(post and post.get("post_execution_pass")),
    "status":
        "PASS"
        if post and post.get("post_execution_pass")
        else "FAIL_NO_AUTOMATIC_RETRY",
    "automatic_retry_allowed":False,
}
pathlib.Path(sys.argv[3]).write_text(
    json.dumps(final,indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

# Quiet terminal summary.
if [ -s "$POST" ]; then
  "$PYTHON" - "$POST" >"$OUT/post_summary.txt" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("POST_EXECUTION_PASS="+str(bool(d["post_execution_pass"])).lower())
print("RUNNER_RC="+str(d["runner_rc"]))
print("EXECUTION_INVOCATION_COUNT="+str(d["execution_invocation_count"]))
print("AUTOMATIC_RETRY_ALLOWED="+str(bool(d["automatic_retry_allowed"])).lower())
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
details=d.get("details") or {}
for key in (
    "continuation_result_path",
    "continuation_result_sha256",
    "fresh_terminal_request_count",
    "candidate_ledger_issued_count_before",
    "candidate_ledger_issued_count_after",
    "new_candidate_ledger_path",
    "new_candidate_ledger_sha256",
):
    if key in details:
        print("%s=%s"%(key.upper(),details[key]))
print("NEW_JSON_PATH_COUNT="+str(d["new_json_path_count"]))
PY
else
  {
    echo "POST_EXECUTION_PASS=false"
    echo "RUNNER_RC=$RUNNER_RC"
    echo "EXECUTION_INVOCATION_COUNT=1"
    echo "AUTOMATIC_RETRY_ALLOWED=false"
  } >"$OUT/post_summary.txt"
fi

POST_PASS="$(
  grep '^POST_EXECUTION_PASS=' "$OUT/post_summary.txt" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$POST_PASS" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R3_R2_REAL_SAME_TREE_CONTINUATION_EXECUTED_AND_WAVE_REUSE_AUDITED"
  else
    echo "CLASSIFICATION=R46_R14_R3_R2_EXECUTION_OR_POST_AUDIT_FAILED_NO_AUTOMATIC_RETRY"
  fi

  echo "EXECUTION_MODE=ONE_TIME_FROZEN_POST_REPAIR_COMMAND_GPU3"
  echo "PREFLIGHT_ROOT_SET_AUTHORITY=R46_R14_R2_R3_R2_R1_RUNNER_REPAIR_REPORT"
  echo "INPUT_ROOT_VISIT_AUTHORITY=MERGED_COMMIT_INVENTORY_ROW_ROOT_VISITS"
  echo "SNAPSHOT_DOCUMENT_VISIT_FIELD_OPTIONAL=true"
  echo "PREVIOUS_R14_R3_R1_EXECUTION_INVOCATION_COUNT=0"
  echo "EXECUTION_FINGERPRINT=$EXECUTION_FINGERPRINT"
  echo "EXECUTION_INVOCATION_COUNT=1"
  echo "AUTOMATIC_RETRY_ALLOWED=false"
  echo "FROZEN_COMMAND=$FROZEN_COMMAND"
  echo "RUNNER=$RUNNER"
  echo "GPU_PHYSICAL_ID=3"
  echo "SIMULATIONS_PER_ROOT=32"
  echo "ROOT_COUNT=10"
  echo "EXPECTED_TOTAL_SIMULATIONS=320"

  grep -E \
'^(POST_EXECUTION_PASS|RUNNER_RC|CHECK |CONTINUATION_RESULT_PATH|CONTINUATION_RESULT_SHA256|FRESH_TERMINAL_REQUEST_COUNT|CANDIDATE_LEDGER_ISSUED_COUNT_BEFORE|CANDIDATE_LEDGER_ISSUED_COUNT_AFTER|NEW_CANDIDATE_LEDGER_PATH|NEW_CANDIDATE_LEDGER_SHA256|NEW_JSON_PATH_COUNT)' \
    "$OUT/post_summary.txt" || true

  if [ "$POST_PASS" = "true" ]; then
    echo "SAME_TREE_CONTINUATION_EXECUTED=true"
    echo "REAL_WAVE_REUSE_AUDIT_PASS=true"
    echo "NEXT=R46_R14_R4_ROUTE_REAL_FRESH_TERMINAL_REQUESTS_THROUGH_EXISTING_TERMINAL_CHAIN"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R2_STATUS=PASS"
  else
    echo "SAME_TREE_CONTINUATION_EXECUTED=true"
    echo "REAL_WAVE_REUSE_AUDIT_PASS=false"
    echo "NEXT=R46_R14_R3_R3_READ_ONLY_AUDIT_EXECUTION_FAILURE_OR_REAL_OUTPUT_SCHEMA"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R2_STATUS=FAIL_NO_AUTOMATIC_RETRY"
  fi

  echo "GUARD_DIR=$GUARD_DIR"
  echo "PREFLIGHT=$PRE"
  echo "POST_AUDIT=$POST"
  echo "RUNNER_STDOUT=$STDOUT_LOG"
  echo "RUNNER_STDERR=$STDERR_LOG"
  echo "NEW_PATHS=$NEW_PATHS"
  echo "REPORT_DIR=$OUT"
} | tee "$SUMMARY"

[ "$POST_PASS" = "true" ]
