#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_small_gpu3_canary_${STAMP}"
RUN_LOG="$OUT/canary_execution.log"
PRESTATE="$OUT/pre_execution_state.json"
POSTSTATE="$OUT/post_execution_state.json"
SUMMARY="$OUT/summary.txt"

EXPECTED_SOURCE_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"
EXPECTED_COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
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

FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R4_R2_R1_build_latest_snapshot_canary_wrapper_*'
)"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R46_R14_R4_R3_R3_R4_R2_R1_FREEZE_DIR_NOT_FOUND"

FREEZE_REPORT="$FREEZE_DIR/r46_r14_r4_r3_r3_r4_r2_wrapper_build.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_small_gpu3_canary_freeze_manifest.json"
SNAPSHOT_MANIFEST="$FREEZE_DIR/r46_r14_latest_snapshot_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_small_gpu3_canary_command.sh"
WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"

for f in "$PATCHED_SOURCE" "$FORMAL_RUNNER" "$FREEZE_REPORT" \
         "$FREEZE_MANIFEST" "$SNAPSHOT_MANIFEST" "$COMMAND" "$WRAPPER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

SOURCE_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
FORMAL_RUNNER_SHA="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
SNAPSHOT_MANIFEST_SHA="$(sha256sum "$SNAPSHOT_MANIFEST" | awk '{print $1}')"
COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"

[ "$SOURCE_SHA" = "$EXPECTED_SOURCE_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS:$SOURCE_SHA"
[ "$FORMAL_RUNNER_SHA" = "$EXPECTED_FORMAL_RUNNER_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS:$FORMAL_RUNNER_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "CANARY_WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$SNAPSHOT_MANIFEST_SHA" = "$EXPECTED_SNAPSHOT_MANIFEST_SHA" ] \
  || fail 2 "SNAPSHOT_MANIFEST_SHA_DIFFERS:$SNAPSHOT_MANIFEST_SHA"
[ "$COMMAND_SHA" = "$EXPECTED_COMMAND_SHA" ] \
  || fail 2 "CANARY_COMMAND_SHA_DIFFERS:$COMMAND_SHA"

# Strict preflight and pre-state capture.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$FREEZE_REPORT" "$FREEZE_MANIFEST" \
  "$SNAPSHOT_MANIFEST" "$COMMAND" "$WRAPPER" "$PRESTATE" \
  <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import shlex
import sys

P=pathlib.Path(sys.argv[1]).resolve()
FREEZE_REPORT=pathlib.Path(sys.argv[2]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[3]).resolve()
SNAPSHOT_MANIFEST=pathlib.Path(sys.argv[4]).resolve()
COMMAND=pathlib.Path(sys.argv[5]).resolve()
WRAPPER=pathlib.Path(sys.argv[6]).resolve()
PRESTATE=pathlib.Path(sys.argv[7]).resolve()

EXPECTED_COMMAND_SHA="8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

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
    if len(zero)==1:
        return zero[0]
    raise RuntimeError("snapshot root node not uniquely resolved")

def child_count(node):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

report=obj(FREEZE_REPORT)
freeze=obj(FREEZE_MANIFEST)
manifest=obj(SNAPSHOT_MANIFEST)

if report.get("classification") != \
   "LATEST_10_SNAPSHOT_CANARY_WRAPPER_AND_COMMAND_FROZEN":
    raise RuntimeError("freeze report classification differs")

checks=report.get("checks") or {}
for key in (
    "post_patch_regression_passed",
    "latest_snapshot_count_10",
    "wrapper_python_compile_passed",
    "wrapper_requires_latest_snapshot_manifest",
    "wrapper_overrides_restore_document_by_root",
    "wrapper_overrides_source_wave_index",
    "next_wave_still_source_plus_one",
    "simulations_per_root_1",
    "physical_gpu3_preserved",
    "execution_guard_absent",
):
    if checks.get(key) is not True:
        raise RuntimeError(f"freeze prerequisite false: {key}")

if freeze.get("state_binding_mode")!="EXACT_LATEST_10_SNAPSHOT_OVERRIDE":
    raise RuntimeError("freeze state binding differs")
if int(freeze.get("source_wave_index"))!=2:
    raise RuntimeError("freeze source wave differs")
if int(freeze.get("expected_canary_wave_index"))!=3:
    raise RuntimeError("freeze expected canary wave differs")
if int(freeze.get("simulations_per_root"))!=1:
    raise RuntimeError("freeze simulation budget differs")
if int(freeze.get("total_simulations"))!=10:
    raise RuntimeError("freeze total simulation budget differs")
if int(freeze.get("physical_gpu_id"))!=3:
    raise RuntimeError("freeze physical GPU differs")

if sha(COMMAND)!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("command SHA differs in preflight")
if sha(WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs in preflight")
if sha(SNAPSHOT_MANIFEST)!=EXPECTED_SNAPSHOT_MANIFEST_SHA:
    raise RuntimeError("snapshot manifest SHA differs in preflight")

# Command-content guard.
merged=re.sub(r"\\\s*\n"," ",COMMAND.read_text(encoding="utf-8"))
tokens=shlex.split(merged,comments=True,posix=True)
if str(WRAPPER) not in tokens:
    raise RuntimeError("frozen command does not invoke exact canary wrapper")
if str(SNAPSHOT_MANIFEST) not in tokens:
    raise RuntimeError("frozen command lacks exact latest-snapshot manifest")
positions={}
i=0
while i<len(tokens):
    token=tokens[i]
    if token.startswith("--"):
        if "=" in token:
            key,value=token.split("=",1)
            positions[key]=value
        elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
            positions[token]=tokens[i+1]
            i+=1
        else:
            positions[token]=True
    i+=1

sim=positions.get("--simulations-per-root",positions.get("--simulations_per_root"))
gpu=positions.get(
    "--physical-gpu-id",
    positions.get("--physical_gpu_id",positions.get("--gpu-id")),
)
if str(sim)!="1":
    raise RuntimeError(f"command simulations/root differs: {sim}")
if str(gpu)!="3":
    raise RuntimeError(f"command physical GPU differs: {gpu}")

rows=manifest.get("root_snapshots")
if not isinstance(rows,dict) or len(rows)!=10:
    raise RuntimeError("latest-snapshot manifest root count differs")

pre={}
for root_id,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"pre snapshot missing: {root_id}")
    if sha(path)!=str(row["sha256"]):
        raise RuntimeError(f"pre snapshot SHA differs: {root_id}")
    document=obj(path)
    node=root_node(document)
    pre[root_id]={
        "path":str(path),
        "sha256":sha(path),
        "wave_index":int(document["wave_index"]),
        "snapshot_fingerprint":document.get("snapshot_fingerprint"),
        "sequence":node.get("sequence"),
        "node_id":node.get("node_id"),
        "expanded":bool(node.get("expanded",False)),
        "child_count":child_count(node),
        "visits":node.get("visits"),
        "value_sum":node.get("value_sum"),
        "cached_value":node.get("cached_value"),
        "remaining_budget":node.get("remaining_budget"),
        "mutation_history":node.get("mutation_history"),
    }

if {row["wave_index"] for row in pre.values()}!={2}:
    raise RuntimeError("pre snapshots are not exactly wave 2")

PRESTATE.write_text(
    json.dumps({
        "contract":"r46-r14-small-gpu3-canary-prestate-v1",
        "command_sha256":EXPECTED_COMMAND_SHA,
        "root_count":10,
        "source_wave_index":2,
        "expected_canary_wave_index":3,
        "simulations_per_root":1,
        "physical_gpu_id":3,
        "roots":pre,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
print("CANARY_PREFLIGHT=PASS")
print("PRESTATE_ROOT_COUNT=10")
print("SOURCE_WAVE_INDEX=2")
print("EXPECTED_CANARY_WAVE_INDEX=3")
PY

GUARD_ROOT="$PROJECT/outputs/diagnostics/r46_r14_execution_guards"
GUARD="$GUARD_ROOT/$COMMAND_SHA"
mkdir -p "$GUARD_ROOT"

# mkdir is the exactly-once claim. Any existing directory means this exact
# command fingerprint has already been claimed and must not execute again.
if ! mkdir "$GUARD" 2>/dev/null; then
  fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"
fi

"$PYTHON" - "$GUARD" "$COMMAND" "$PRESTATE" <<'PY'
import json,pathlib,socket,sys,datetime,os
guard=pathlib.Path(sys.argv[1])
command=pathlib.Path(sys.argv[2]).resolve()
prestate=pathlib.Path(sys.argv[3]).resolve()
now=datetime.datetime.now(datetime.timezone.utc).isoformat()
(guard/"started.json").write_text(
    json.dumps({
        "status":"STARTED",
        "started_at_utc":now,
        "host":socket.gethostname(),
        "pid":os.getpid(),
        "command_path":str(command),
        "command_sha256":
            "8e150559356de95ca2407712545c2ffae8987959001a065cd7c0c3b472a0f718",
        "prestate_path":str(prestate),
        "exactly_once_claim":True,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

set +e
bash "$COMMAND" >"$RUN_LOG" 2>&1
CANARY_RC=$?
set -e

"$PYTHON" - "$GUARD" "$CANARY_RC" "$RUN_LOG" <<'PY'
import json,pathlib,sys,datetime
guard=pathlib.Path(sys.argv[1])
rc=int(sys.argv[2])
log=pathlib.Path(sys.argv[3]).resolve()
status="SUCCEEDED" if rc==0 else "FAILED"
(guard/"finished.json").write_text(
    json.dumps({
        "status":status,
        "finished_at_utc":
            datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "return_code":rc,
        "run_log":str(log),
        "rerun_permitted":False,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

if [ "$CANARY_RC" -ne 0 ]; then
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R5_CANARY_EXECUTION_FAILED_GUARDED_NO_RERUN"
    echo "CANARY_RC=$CANARY_RC"
    echo "EXACTLY_ONCE_GUARD=$GUARD"
    echo "RERUN_PERMITTED=false"
    echo "RUN_LOG=$RUN_LOG"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5_STATUS=FAIL_EXECUTION_GUARDED"
  } | tee "$SUMMARY"
  exit "$CANARY_RC"
fi

# Post-execution audit: locate exactly one wave-3 snapshot per root from files
# created/modified after the one-time execution claim.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRESTATE" "$GUARD/started.json" "$POSTSTATE" \
  <<'PY'
from __future__ import annotations

import datetime
import hashlib
import json
import pathlib
import sys
from collections import defaultdict

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
STARTED=pathlib.Path(sys.argv[3]).resolve()
POSTSTATE=pathlib.Path(sys.argv[4]).resolve()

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
    if len(zero)==1:
        return zero[0]
    return None

def child_count(node):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

pre=obj(PRESTATE)
started=obj(STARTED)
start_dt=datetime.datetime.fromisoformat(started["started_at_utc"])
start_ns=int(start_dt.timestamp()*1_000_000_000)

pre_roots=pre["roots"]
root_ids=set(pre_roots)
seq_to_roots=defaultdict(list)
nodeid_to_root={}
for root,row in pre_roots.items():
    if isinstance(row.get("sequence"),str):
        seq_to_roots[row["sequence"]].append(root)
    if row.get("node_id") is not None:
        nodeid_to_root[str(row["node_id"])]=root

candidate_dirs=set()
for row in pre_roots.values():
    path=pathlib.Path(row["path"]).resolve()
    candidate_dirs.add(path.parent)
    candidate_dirs.add(path.parent.parent)
candidate_dirs.add(P/"cache"/"interleaved_mcts_continuations")

candidates=defaultdict(list)
seen=set()

for directory in sorted(candidate_dirs):
    if not directory.is_dir():
        continue
    count=0
    for path in directory.rglob("*.json"):
        count+=1
        if count>40000:
            break
        try:
            path=path.resolve()
            if path in seen:
                continue
            seen.add(path)
            stat=path.stat()
            if stat.st_mtime_ns < start_ns:
                continue
            if stat.st_size>50_000_000:
                continue
            document=obj(path)
            if int(document.get("wave_index",-1))!=3:
                continue
            node=root_node(document)
            if node is None:
                continue

            matched=None
            for candidate in (
                document.get("root_id"),
                node.get("root_id"),
                node.get("node_id"),
            ):
                if candidate is None:
                    continue
                key=str(candidate)
                if key in root_ids:
                    matched=key
                    break
                if key in nodeid_to_root:
                    matched=nodeid_to_root[key]
                    break

            if matched is None and isinstance(node.get("sequence"),str):
                roots=seq_to_roots.get(node["sequence"],[])
                if len(roots)==1:
                    matched=roots[0]

            if matched is None:
                continue

            candidates[matched].append({
                "path":str(path),
                "sha256":sha(path),
                "mtime_ns":stat.st_mtime_ns,
                "document":document,
                "node":node,
            })
        except Exception:
            continue

post={}
errors={}
for root in sorted(root_ids):
    rows=candidates.get(root,[])
    # Deduplicate identical snapshot fingerprints/SHA, prefer newest file.
    unique={}
    for row in sorted(rows,key=lambda x:x["mtime_ns"],reverse=True):
        key=row["document"].get("snapshot_fingerprint") or row["sha256"]
        unique.setdefault(str(key),row)
    rows=list(unique.values())

    if not rows:
        errors[root]="NO_WAVE3_SNAPSHOT_FOUND"
        continue

    # Prefer newest unique wave-3 state for this root.
    rows.sort(key=lambda x:x["mtime_ns"],reverse=True)
    chosen=rows[0]
    node=chosen["node"]
    post[root]={
        "path":chosen["path"],
        "sha256":chosen["sha256"],
        "candidate_count":len(rows),
        "wave_index":3,
        "expanded":bool(node.get("expanded",False)),
        "child_count":child_count(node),
        "visits":node.get("visits"),
        "value_sum":node.get("value_sum"),
        "cached_value":node.get("cached_value"),
        "remaining_budget":node.get("remaining_budget"),
        "mutation_history":node.get("mutation_history"),
        "node_count":(
            len(chosen["document"].get("nodes",{}))
            if isinstance(chosen["document"].get("nodes"),(dict,list))
            else None
        ),
    }

dead={
    root for root,row in pre_roots.items()
    if row["child_count"]==0
}
working=root_ids-dead

for root,row in post.items():
    before=pre_roots[root]
    row["visit_delta"]=(
        None
        if not isinstance(before.get("visits"),int)
        or not isinstance(row.get("visits"),int)
        else row["visits"]-before["visits"]
    )
    row["child_delta"]=(
        None
        if before.get("child_count") is None
        or row.get("child_count") is None
        else row["child_count"]-before["child_count"]
    )
    row["group"]="DEAD" if root in dead else "WORKING"

exact10=(len(post)==10 and not errors)
visit_delta_one=(
    exact10 and all(row["visit_delta"]==1 for row in post.values())
)
dead_gained_child=(
    exact10
    and len(dead)==4
    and all(
        post[root]["child_count"] is not None
        and post[root]["child_count"]>=1
        for root in dead
    )
)
working_children_preserved=(
    exact10
    and len(working)==6
    and all(
        post[root]["child_count"] is not None
        and post[root]["child_count"]>=pre_roots[root]["child_count"]
        for root in working
    )
)
budget_preserved=(
    exact10
    and all(
        post[root]["remaining_budget"]==pre_roots[root]["remaining_budget"]
        for root in root_ids
    )
)

if (
    exact10
    and visit_delta_one
    and dead_gained_child
    and working_children_preserved
    and budget_preserved
):
    classification="SMALL_GPU3_CANARY_PASSED_DEAD_ROOTS_RECOVERED"
    next_action="R46_R14_R4_R3_R3_R6_AUDIT_CANARY_TERMINAL_AND_EXACTLY_ONCE_BACKUP_INVARIANTS"
else:
    classification="SMALL_GPU3_CANARY_EXECUTED_POST_STATE_REQUIRES_AUDIT"
    next_action="R46_R14_R4_R3_R3_R6_TRACE_CANARY_POST_STATE"

POSTSTATE.write_text(
    json.dumps({
        "contract":"r46-r14-small-gpu3-canary-poststate-v1",
        "classification":classification,
        "next_action":next_action,
        "checks":{
            "wave3_snapshot_exact_10":exact10,
            "visit_delta_exactly_one_all_roots":visit_delta_one,
            "previous_dead_root_count_4":len(dead)==4,
            "dead_roots_gained_child_exact_4":dead_gained_child,
            "working_root_count_6":len(working)==6,
            "working_children_preserved":working_children_preserved,
            "remaining_budget_preserved_all_roots":budget_preserved,
        },
        "dead_root_ids":sorted(dead),
        "working_root_ids":sorted(working),
        "roots":post,
        "errors":errors,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

"$PYTHON" - "$POSTSTATE" "$COMMAND_SHA" "$GUARD" "$RUN_LOG" >"$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
command_sha=sys.argv[2]
guard=sys.argv[3]
run_log=sys.argv[4]

print("CLASSIFICATION=R46_R14_R4_R3_R3_R5_"+d["classification"])
print("AUDIT_MODE=EXACTLY_ONCE_SMALL_GPU3_CANARY_EXECUTION_AND_POST_STATE_AUDIT")
print("SOURCE_MODIFIED=false")
print("FORMAL_RUNNER_MODIFIED=false")
print("PRODUCTION_CACHE_MODIFIED=true")
print("GPU_USED=true")
print("SEARCH_EXECUTED=true")
print("REPLAY_MODIFIED=false")
print("TRAINING_STARTED=false")
print("CANARY_RC=0")
print("COMMAND_SHA256="+command_sha)
print("EXACTLY_ONCE_GUARD="+guard)
print("RERUN_PERMITTED=false")
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))
for root,row in sorted(d["roots"].items()):
    print(
        "ROOT_CANARY "
        f"group={row['group']} root_id={root} "
        f"wave={row['wave_index']} visits_delta={row['visit_delta']} "
        f"children={row['child_count']} child_delta={row['child_delta']} "
        f"budget={row['remaining_budget']} nodes={row['node_count']}"
    )
for root,error in sorted(d["errors"].items()):
    print(f"ROOT_CANARY_ERROR root_id={root} error={error}")
print("NEXT="+d["next_action"])
if d["classification"]=="SMALL_GPU3_CANARY_PASSED_DEAD_ROOTS_RECOVERED":
    print("SMALL_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5_STATUS=PASS")
else:
    print("SMALL_GPU3_CANARY_PASSED=false")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R5_STATUS=PASS_EXECUTED_AUDIT_REQUIRED")
print("RUN_LOG="+run_log)
PY

cat "$SUMMARY"
echo "PRESTATE=$PRESTATE"
echo "POSTSTATE=$POSTSTATE"
echo "REPORT_DIR=$OUT"
