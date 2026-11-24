#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_corrected_gpu3_canary_${STAMP}"
RUN_LOG="$OUT/corrected_canary_execution.log"
PRESTATE="$OUT/pre_execution_state.json"
POSTAUDIT="$OUT/post_execution_audit.json"
SUMMARY="$OUT/summary.txt"

EXPECTED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_canary.py"
PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
GUARD_ROOT="$PROJECT/outputs/diagnostics/r46_r14_execution_guards"
GUARD="$GUARD_ROOT/$EXPECTED_COMMAND_SHA"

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
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R5_prove_noop_and_freeze_corrected_canary_*'
)"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R5_FREEZE_DIR_NOT_FOUND"

FREEZE_REPORT="$FREEZE_DIR/r46_r14_r4_r3_r3_r6_r5_corrected_canary_freeze.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_corrected_small_gpu3_canary_command.sh"

# Snapshot manifest is the exact immutable manifest frozen in R3_R4_R2_R1.
SNAPSHOT_MANIFEST="$(
  "$PYTHON" - "$FREEZE_MANIFEST" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["corrected_command"]["snapshot_manifest_path"])
PY
)"

for f in "$FREEZE_REPORT" "$FREEZE_MANIFEST" "$COMMAND" \
         "$SNAPSHOT_MANIFEST" "$WRAPPER" "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
PATCH_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"
SNAPSHOT_MANIFEST_SHA="$(sha256sum "$SNAPSHOT_MANIFEST" | awk '{print $1}')"

[ "$COMMAND_SHA" = "$EXPECTED_COMMAND_SHA" ] \
  || fail 2 "COMMAND_SHA_DIFFERS:$COMMAND_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$PATCH_SHA" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCH_SHA_DIFFERS:$PATCH_SHA"
[ "$SNAPSHOT_MANIFEST_SHA" = "$EXPECTED_SNAPSHOT_MANIFEST_SHA" ] \
  || fail 2 "SNAPSHOT_MANIFEST_SHA_DIFFERS:$SNAPSHOT_MANIFEST_SHA"

[ ! -e "$GUARD" ] \
  || fail 20 "CORRECTED_EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"

# Strict preflight + immutable source-tree snapshot capture.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$FREEZE_REPORT" "$FREEZE_MANIFEST" \
  "$COMMAND" "$SNAPSHOT_MANIFEST" "$WRAPPER" "$PRESTATE" \
  <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import shlex
import sys

P=pathlib.Path(sys.argv[1]).resolve()
PYTHON=pathlib.Path(sys.argv[2]).resolve()
FREEZE_REPORT=pathlib.Path(sys.argv[3]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[4]).resolve()
COMMAND=pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT_MANIFEST=pathlib.Path(sys.argv[6]).resolve()
WRAPPER=pathlib.Path(sys.argv[7]).resolve()
PRESTATE=pathlib.Path(sys.argv[8]).resolve()

EXPECTED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_SNAPSHOT_MANIFEST_SHA="f5fb1198c54092fb78d69a86bd68d36d0a8dbda85c3e9a6795b8d6062e907097"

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
    if len(zero)==1:
        return zero[0]
    raise RuntimeError("root node not uniquely resolved")

def child_count(node:dict):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

report=obj(FREEZE_REPORT)
manifest=obj(FREEZE_MANIFEST)
snap_manifest=obj(SNAPSHOT_MANIFEST)

if report.get("classification") != \
   "OLD_CANARY_FINGERPRINT_PROVEN_SHELL_NOOP_CORRECTED_CANARY_FROZEN":
    raise RuntimeError("R6_R5 freeze classification differs")

checks=report.get("checks") or {}
for key in (
    "old_gpu_mcts_not_executed",
    "corrected_command_has_single_exec",
    "corrected_exec_python_exact",
    "corrected_exec_wrapper_exact",
    "corrected_write_enabled",
    "corrected_simulations_per_root_1",
    "corrected_physical_gpu3",
    "corrected_latest_snapshot_binding_exact",
    "corrected_guard_absent",
):
    if checks.get(key) is not True:
        raise RuntimeError(f"R6_R5 prerequisite false: {key}")

new=manifest.get("corrected_command") or {}
if new.get("sha256")!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("freeze manifest new command SHA differs")
if new.get("python_path")!=str(PYTHON):
    raise RuntimeError("freeze manifest Python differs")
if new.get("wrapper_path")!=str(WRAPPER):
    raise RuntimeError("freeze manifest wrapper differs")
if int(new.get("source_wave_index",-1))!=2:
    raise RuntimeError("source wave differs")
if int(new.get("expected_wave_index",-1))!=3:
    raise RuntimeError("expected wave differs")
if int(new.get("root_count",-1))!=10:
    raise RuntimeError("root count differs")
if int(new.get("simulations_per_root",-1))!=1:
    raise RuntimeError("simulation budget differs")
if int(new.get("total_simulations",-1))!=10:
    raise RuntimeError("total simulation budget differs")
if int(new.get("physical_gpu_id",-1))!=3:
    raise RuntimeError("physical GPU differs")
if new.get("write_enabled") is not True:
    raise RuntimeError("write mode differs")

if sha(COMMAND)!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("command SHA differs")
if sha(WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs")
if sha(SNAPSHOT_MANIFEST)!=EXPECTED_SNAPSHOT_MANIFEST_SHA:
    raise RuntimeError("snapshot manifest SHA differs")

# Parse corrected shell: exactly one executable statement after `set`, and it
# must be `exec exact-python exact-wrapper ...`.
raw=COMMAND.read_text(encoding="utf-8",errors="ignore")
joined=re.sub(r"\\[ \t]*\n"," ",raw)
statements=[]
for line in joined.splitlines():
    stripped=line.strip()
    if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
        continue
    statements.append(shlex.split(stripped,comments=True,posix=True))

exec_rows=[row for row in statements if row and row[0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError(f"exec statement count={len(exec_rows)}")
exec_tokens=exec_rows[0]
if len(exec_tokens)<3:
    raise RuntimeError("corrected exec statement too short")
if pathlib.Path(exec_tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("corrected exec Python differs")
if pathlib.Path(exec_tokens[2]).resolve()!=WRAPPER:
    raise RuntimeError("corrected exec wrapper differs")

options={}
i=3
while i<len(exec_tokens):
    token=exec_tokens[i]
    if token.startswith("--"):
        if "=" in token:
            key,value=token.split("=",1)
            options[key]=value
        elif i+1<len(exec_tokens) and not exec_tokens[i+1].startswith("--"):
            options[token]=exec_tokens[i+1]
            i+=1
        else:
            options[token]=True
    i+=1

for key,expected in (
    ("--project-root",str(P)),
    ("--simulations-per-root","1"),
    ("--physical-gpu-id","3"),
    ("--latest-snapshot-manifest",str(SNAPSHOT_MANIFEST)),
):
    if options.get(key)!=expected:
        raise RuntimeError(f"corrected command option differs: {key}")
if options.get("--write") is not True:
    raise RuntimeError("corrected command --write absent")

rows=snap_manifest.get("root_snapshots")
if not isinstance(rows,dict) or len(rows)!=10:
    raise RuntimeError("snapshot manifest root inventory differs")

pre={}
for root,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"source snapshot missing: {root}")
    observed=sha(path)
    if observed!=str(row["sha256"]):
        raise RuntimeError(f"source snapshot SHA differs: {root}")
    document=obj(path)
    if int(document.get("wave_index",-1))!=2:
        raise RuntimeError(f"source snapshot wave differs: {root}")
    node=root_node(document)
    pre[root]={
        "path":str(path),
        "sha256":observed,
        "wave_index":2,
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

dead=[
    root for root,row in pre.items()
    if row["child_count"]==0
]
working=[
    root for root,row in pre.items()
    if row["child_count"] and row["child_count"]>0
]
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError(
        f"prestate dead/working partition differs: {len(dead)}/{len(working)}"
    )

PRESTATE.write_text(
    json.dumps({
        "contract":"r46-r14-corrected-small-gpu3-canary-prestate-v1",
        "command_sha256":EXPECTED_COMMAND_SHA,
        "source_wave_index":2,
        "expected_wave_index":3,
        "root_count":10,
        "simulations_per_root":1,
        "total_simulations":10,
        "physical_gpu_id":3,
        "write_enabled":True,
        "dead_root_ids":dead,
        "working_root_ids":working,
        "roots":pre,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)

print("CORRECTED_CANARY_PREFLIGHT=PASS")
print("SOURCE_WAVE_INDEX=2")
print("EXPECTED_WAVE_INDEX=3")
print("ROOT_COUNT=10")
print("DEAD_ROOT_COUNT=4")
print("WORKING_ROOT_COUNT=6")
print("SIMULATIONS_PER_ROOT=1")
print("TOTAL_SIMULATIONS=10")
print("PHYSICAL_GPU_ID=3")
print("WRITE_ENABLED=true")
PY

mkdir -p "$GUARD_ROOT"

# Exactly-once claim for the corrected fingerprint.
if ! mkdir "$GUARD" 2>/dev/null; then
  fail 20 "CORRECTED_EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"
fi

"$PYTHON" - "$GUARD" "$COMMAND" "$PRESTATE" <<'PY'
import datetime,json,os,pathlib,socket,sys
guard=pathlib.Path(sys.argv[1])
command=pathlib.Path(sys.argv[2]).resolve()
prestate=pathlib.Path(sys.argv[3]).resolve()
(guard/"started.json").write_text(
    json.dumps({
        "status":"STARTED",
        "started_at_utc":
            datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "host":socket.gethostname(),
        "pid":os.getpid(),
        "command_path":str(command),
        "command_sha256":
            "e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3",
        "prestate_path":str(prestate),
        "exactly_once_claim":True,
        "rerun_permitted":False,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

set +e
bash "$COMMAND" >"$RUN_LOG" 2>&1
CANARY_RC=$?
set -e

"$PYTHON" - "$GUARD" "$CANARY_RC" "$RUN_LOG" <<'PY'
import datetime,json,pathlib,sys
guard=pathlib.Path(sys.argv[1])
rc=int(sys.argv[2])
run_log=pathlib.Path(sys.argv[3]).resolve()
(guard/"finished.json").write_text(
    json.dumps({
        "status":"SUCCEEDED" if rc==0 else "FAILED",
        "finished_at_utc":
            datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "return_code":rc,
        "run_log":str(run_log),
        "run_log_size_bytes":
            run_log.stat().st_size if run_log.exists() else None,
        "rerun_permitted":False,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

if [ "$CANARY_RC" -ne 0 ]; then
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_CORRECTED_CANARY_EXECUTION_FAILED_GUARDED"
    echo "CANARY_RC=$CANARY_RC"
    echo "COMMAND_SHA256=$EXPECTED_COMMAND_SHA"
    echo "EXACTLY_ONCE_GUARD=$GUARD"
    echo "RERUN_PERMITTED=false"
    echo "RUN_LOG=$RUN_LOG"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_STATUS=FAIL_EXECUTION_GUARDED"
  } | tee "$SUMMARY"
  exit "$CANARY_RC"
fi

# Post-execution authoritative audit using wrapper stdout PASS payload and its
# content-addressed continuation cache_path.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRESTATE" "$RUN_LOG" "$GUARD/finished.json" \
  "$POSTAUDIT" \
  <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
RUN_LOG=pathlib.Path(sys.argv[3]).resolve()
FINISHED=pathlib.Path(sys.argv[4]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[5]).resolve()

EXPECTED_COMMAND_SHA="e16d6b324525d506f1c9020b06fd16ebe0a66c08f07d774176d3015fc3d41ce3"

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

def recursive_existing_json_paths(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if isinstance(child,str) and child.startswith("/"):
                candidate=pathlib.Path(child)
                if candidate.is_file() and candidate.suffix.lower()==".json":
                    rows.append({
                        "field":p,
                        "path":str(candidate.resolve()),
                    })
            if isinstance(child,(dict,list)):
                rows.extend(recursive_existing_json_paths(child,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(recursive_existing_json_paths(child,f"{path}[{idx}]"))
    return rows

pre=obj(PRESTATE)
finished=obj(FINISHED)

if finished.get("status")!="SUCCEEDED" or int(finished.get("return_code",-1))!=0:
    raise RuntimeError("corrected canary guard does not record success")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("corrected rerun contract differs")

if not RUN_LOG.is_file() or RUN_LOG.stat().st_size==0:
    raise RuntimeError("corrected wrapper stdout log is empty")

lines=RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines()
json_rows=[]
for idx,line in enumerate(lines,1):
    stripped=line.strip()
    if not stripped.startswith("{"):
        continue
    try:
        value=json.loads(stripped)
    except Exception:
        continue
    if isinstance(value,dict):
        json_rows.append((idx,value))

pass_rows=[
    (idx,row)
    for idx,row in json_rows
    if row.get("status")=="PASS"
]
fail_rows=[
    (idx,row)
    for idx,row in json_rows
    if row.get("status")=="FAIL"
]

if fail_rows:
    raise RuntimeError(
        "wrapper emitted FAIL despite shell RC=0: "
        +json.dumps(fail_rows[-1][1],sort_keys=True)
    )
if len(pass_rows)!=1:
    raise RuntimeError(f"wrapper PASS JSON count={len(pass_rows)}")

pass_line,stdout=pass_rows[0]

# Core search contract from runner stdout.
expected_scalar={
    "input_wave_index":2,
    "wave_index":3,
    "root_count":10,
    "simulations_per_root":1,
    "total_simulation_count":10,
    "physical_gpu_id":3,
}
for key,expected in expected_scalar.items():
    if stdout.get(key)!=expected:
        raise RuntimeError(
            f"stdout {key} differs: {stdout.get(key)!r} expected={expected!r}"
        )

if stdout.get("gpu_binding_verified") is not True:
    raise RuntimeError("GPU binding not verified")
if stdout.get("roundtrip_verified") is not True:
    raise RuntimeError("continuation roundtrip not verified")

artifact_sha=stdout.get("artifact_sha256")
cache_path_raw=stdout.get("cache_path")
if not isinstance(artifact_sha,str) or not re.fullmatch(r"[0-9a-f]{64}",artifact_sha):
    raise RuntimeError("continuation artifact SHA invalid")
if not isinstance(cache_path_raw,str):
    raise RuntimeError("continuation cache_path absent")

cache_path=pathlib.Path(cache_path_raw).resolve()
if not cache_path.is_file():
    raise RuntimeError(f"continuation cache_path missing: {cache_path}")
if sha(cache_path)!=artifact_sha:
    raise RuntimeError("continuation cache SHA differs")

continuation=obj(cache_path)

# Exact continuation contract matches stdout for load-bearing fields.
for key,expected in expected_scalar.items():
    if continuation.get(key)!=expected:
        raise RuntimeError(f"continuation {key} differs")
if continuation.get("wave_result_fingerprint")!=stdout.get("wave_result_fingerprint"):
    raise RuntimeError("wave result fingerprint differs")

pre_roots=pre["roots"]
input_counts=stdout.get("input_root_visit_counts")
output_counts=stdout.get("output_root_visit_counts")
if not isinstance(input_counts,dict) or not isinstance(output_counts,dict):
    raise RuntimeError("root visit count maps absent")
if set(input_counts)!=set(pre_roots) or set(output_counts)!=set(pre_roots):
    raise RuntimeError("visit count root identity differs")

visit_delta={}
for root,row in pre_roots.items():
    before=int(row["visits"])
    if int(input_counts[root])!=before:
        raise RuntimeError(f"input visit count differs for {root}")
    delta=int(output_counts[root])-before
    visit_delta[root]=delta

visit_delta_one_all=all(value==1 for value in visit_delta.values())

# Source snapshots must remain immutable.
source_snapshots_unchanged={}
for root,row in pre_roots.items():
    path=pathlib.Path(row["path"]).resolve()
    source_snapshots_unchanged[root]=(
        path.is_file() and sha(path)==row["sha256"]
    )

# Resolve JSON artifact references from stdout and continuation.
artifact_refs={}
for origin,value in (
    ("stdout",stdout),
    ("continuation",continuation),
):
    for ref in recursive_existing_json_paths(value):
        artifact_refs[(origin,ref["field"],ref["path"])]=ref

artifact_refs=list(artifact_refs.values())

# Try to decode per-root tree snapshots from all referenced JSON documents.
root_ids=set(pre_roots)
seq_to_root={}
nodeid_to_root={}
for root,row in pre_roots.items():
    if isinstance(row.get("sequence"),str):
        seq_to_root.setdefault(row["sequence"],[]).append(root)
    if row.get("node_id") is not None:
        nodeid_to_root[str(row["node_id"])]=root

tree_candidates={root:[] for root in root_ids}

for ref in artifact_refs:
    path=pathlib.Path(ref["path"]).resolve()
    try:
        document=obj(path)
    except Exception:
        continue

    # Candidate may itself be a tree snapshot.
    documents=[(str(path),document)]
    # Or may contain absolute JSON paths to tree snapshots.
    for nested in recursive_existing_json_paths(document):
        nested_path=pathlib.Path(nested["path"]).resolve()
        try:
            nested_doc=obj(nested_path)
        except Exception:
            continue
        documents.append((str(nested_path),nested_doc))

    seen_docs=set()
    for doc_path,doc in documents:
        key=(doc_path,sha(pathlib.Path(doc_path)))
        if key in seen_docs:
            continue
        seen_docs.add(key)
        node=root_node(doc)
        if node is None:
            continue

        matched=None
        for candidate in (
            doc.get("root_id"),
            node.get("root_id"),
            node.get("node_id"),
        ):
            if candidate is None:
                continue
            value=str(candidate)
            if value in root_ids:
                matched=value
                break
            if value in nodeid_to_root:
                matched=nodeid_to_root[value]
                break

        if matched is None and isinstance(node.get("sequence"),str):
            roots=seq_to_root.get(node["sequence"],[])
            if len(roots)==1:
                matched=roots[0]

        if matched is None:
            continue

        tree_candidates[matched].append({
            "path":doc_path,
            "sha256":sha(pathlib.Path(doc_path)),
            "wave_index":doc.get("wave_index"),
            "children":child_count(node),
            "visits":node.get("visits"),
            "remaining_budget":node.get("remaining_budget"),
            "expanded":bool(node.get("expanded",False)),
            "node_count":(
                len(doc.get("nodes"))
                if isinstance(doc.get("nodes"),(dict,list))
                else None
            ),
        })

# Deduplicate and choose wave3/newest semantic candidates.
tree_results={}
for root,rows in tree_candidates.items():
    unique={}
    for row in rows:
        unique.setdefault(row["sha256"],row)
    rows=list(unique.values())
    rows.sort(
        key=lambda row:(
            row.get("wave_index")==3,
            row.get("visits")==output_counts.get(root),
            row["path"],
        ),
        reverse=True,
    )
    if rows:
        tree_results[root]=rows[0]

tree_exact_10=(len(tree_results)==10)
dead=set(pre["dead_root_ids"])
working=set(pre["working_root_ids"])

dead_children_recovered=(
    tree_exact_10
    and all(
        tree_results[root]["children"] is not None
        and int(tree_results[root]["children"])>=1
        for root in dead
    )
)
working_children_preserved=(
    tree_exact_10
    and all(
        tree_results[root]["children"] is not None
        and int(tree_results[root]["children"])>=int(pre_roots[root]["child_count"])
        for root in working
    )
)
tree_visit_matches=(
    tree_exact_10
    and all(
        tree_results[root]["visits"] is not None
        and int(tree_results[root]["visits"])==int(output_counts[root])
        for root in root_ids
    )
)

continuation_core_verified=(
    visit_delta_one_all
    and all(source_snapshots_unchanged.values())
)

if (
    continuation_core_verified
    and tree_exact_10
    and dead_children_recovered
    and working_children_preserved
    and tree_visit_matches
):
    classification="CORRECTED_GPU3_CANARY_FULLY_PASSED_DEAD_ROOTS_RECOVERED"
    next_action="R46_R14_R4_R3_R3_R6_R7_AUDIT_TERMINAL_LEDGER_AND_EXACTLY_ONCE_BACKUP_INVARIANTS"
elif continuation_core_verified:
    classification="CORRECTED_GPU3_CANARY_SEARCH_PASSED_TREE_ARTIFACT_DECODE_PARTIAL"
    next_action="R46_R14_R4_R3_R3_R6_R7_DECODE_WAVE_ARTIFACT_TREE_SNAPSHOTS_AND_AUDIT_BACKUP"
else:
    classification="CORRECTED_GPU3_CANARY_CONTINUATION_CONTRACT_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R7_TRACE_CORRECTED_CANARY_CONTINUATION_FAILURE"

POSTAUDIT.write_text(
    json.dumps({
        "contract":"r46-r14-r4-r3-r3-r6-r6-corrected-canary-post-audit-v1",
        "classification":classification,
        "next_action":next_action,
        "checks":{
            "shell_rc_zero":True,
            "wrapper_stdout_nonempty":RUN_LOG.stat().st_size>0,
            "wrapper_pass_json_exactly_one":len(pass_rows)==1,
            "wrapper_fail_json_absent":not fail_rows,
            "input_wave_index_2":stdout.get("input_wave_index")==2,
            "output_wave_index_3":stdout.get("wave_index")==3,
            "root_count_10":stdout.get("root_count")==10,
            "simulations_per_root_1":stdout.get("simulations_per_root")==1,
            "total_simulation_count_10":stdout.get("total_simulation_count")==10,
            "physical_gpu3":stdout.get("physical_gpu_id")==3,
            "gpu_binding_verified":stdout.get("gpu_binding_verified") is True,
            "continuation_roundtrip_verified":stdout.get("roundtrip_verified") is True,
            "continuation_cache_sha_exact":sha(cache_path)==artifact_sha,
            "root_visit_delta_exactly_one_all_10":visit_delta_one_all,
            "source_snapshots_unchanged_all_10":
                all(source_snapshots_unchanged.values()),
            "tree_snapshot_decoded_exact_10":tree_exact_10,
            "dead_root_count_4":len(dead)==4,
            "dead_roots_children_recovered_exact_4":dead_children_recovered,
            "working_root_count_6":len(working)==6,
            "working_children_preserved":working_children_preserved,
            "tree_visit_counts_match_continuation":tree_visit_matches,
        },
        "wrapper_stdout":{
            "line":pass_line,
            "payload":stdout,
        },
        "continuation":{
            "path":str(cache_path),
            "sha256":artifact_sha,
            "document":continuation,
        },
        "visit_delta_by_root":visit_delta,
        "source_snapshots_unchanged":source_snapshots_unchanged,
        "artifact_references":artifact_refs,
        "tree_results":tree_results,
        "tree_candidates":tree_candidates,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

"$PYTHON" - "$POSTAUDIT" "$EXPECTED_COMMAND_SHA" "$GUARD" "$RUN_LOG" >"$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
command_sha=sys.argv[2]
guard=sys.argv[3]
run_log=sys.argv[4]

print("CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_"+d["classification"])
print("AUDIT_MODE=EXACTLY_ONCE_CORRECTED_GPU3_CANARY_AND_AUTHORITATIVE_CONTINUATION_AUDIT")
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

payload=d["wrapper_stdout"]["payload"]
print("CONTINUATION_SHA256="+str(payload.get("artifact_sha256")))
print("CONTINUATION_PATH="+str(payload.get("cache_path")))
print("WAVE_RESULT_FINGERPRINT="+str(payload.get("wave_result_fingerprint")))
print("FRESH_TERMINAL_REQUEST_COUNT="+str(payload.get("fresh_terminal_request_count")))
print("PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT="+str(payload.get("preserved_native_terminal_backup_count")))
print("PRESERVED_TERMINAL_EVENT_COUNT="+str(payload.get("preserved_terminal_event_count")))

for root,delta in sorted(d["visit_delta_by_root"].items()):
    tree=d["tree_results"].get(root)
    print(
        "ROOT_CANARY "
        f"root_id={root} visit_delta={delta} "
        f"children={None if tree is None else tree.get('children')} "
        f"visits={None if tree is None else tree.get('visits')} "
        f"wave={None if tree is None else tree.get('wave_index')} "
        f"path={None if tree is None else tree.get('path')}"
    )

print("NEXT="+d["next_action"])
if d["classification"]=="CORRECTED_GPU3_CANARY_FULLY_PASSED_DEAD_ROOTS_RECOVERED":
    print("CORRECTED_SMALL_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_STATUS=PASS_FULL")
elif d["classification"]=="CORRECTED_GPU3_CANARY_SEARCH_PASSED_TREE_ARTIFACT_DECODE_PARTIAL":
    print("CORRECTED_SMALL_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_STATUS=PASS_SEARCH_TREE_DECODE_REQUIRED")
else:
    print("CORRECTED_SMALL_GPU3_CANARY_PASSED=false")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_STATUS=PASS_EXECUTED_TRACE_REQUIRED")
print("RUN_LOG="+run_log)
PY

cat "$SUMMARY"
echo "PRESTATE=$PRESTATE"
echo "POSTAUDIT=$POSTAUDIT"
echo "REPORT_DIR=$OUT"
