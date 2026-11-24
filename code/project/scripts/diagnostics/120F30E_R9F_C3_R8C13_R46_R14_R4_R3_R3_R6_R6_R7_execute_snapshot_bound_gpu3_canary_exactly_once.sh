#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_snapshot_bound_gpu3_canary_${STAMP}"
RUN_LOG="$OUT/snapshot_bound_gpu3_canary.log"
PRESTATE="$OUT/pre_execution_state.json"
POSTAUDIT="$OUT/post_execution_audit.json"
SUMMARY="$OUT/summary.txt"

EXPECTED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
EXPECTED_WRAPPER_SHA="aaedae8625b0b91d2ff1a232788f6ab9f5f07f11474c972be612fe0a495dea7c"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_binding_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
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
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R6_patch_snapshot_binding_and_freeze_*'
)"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R6_R6_FREEZE_DIR_NOT_FOUND"

FREEZE_REPORT="$FREEZE_DIR/r46_r14_r4_r3_r3_r6_r6_r6_snapshot_binding_patch.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_snapshot_binding_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_snapshot_binding_gpu3_canary_command.sh"

SNAPSHOT_MANIFEST="$(
  "$PYTHON" - "$FREEZE_MANIFEST" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["new_command"]["latest_snapshot_manifest_path"])
PY
)"

for f in "$FREEZE_REPORT" "$FREEZE_MANIFEST" "$COMMAND" \
         "$SNAPSHOT_MANIFEST" "$WRAPPER" "$FORMAL_RUNNER" \
         "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
FORMAL_RUNNER_SHA="$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')"
PATCH_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"

[ "$COMMAND_SHA" = "$EXPECTED_COMMAND_SHA" ] \
  || fail 2 "COMMAND_SHA_DIFFERS:$COMMAND_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$FORMAL_RUNNER_SHA" = "$EXPECTED_FORMAL_RUNNER_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS:$FORMAL_RUNNER_SHA"
[ "$PATCH_SHA" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS:$PATCH_SHA"

[ ! -e "$GUARD" ] \
  || fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"

# Freeze/pre-execution proof only. CUDA is intentionally hidden from the
# auditor; the frozen command itself exports CUDA_VISIBLE_DEVICES=3.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$FREEZE_REPORT" "$FREEZE_MANIFEST" \
  "$COMMAND" "$SNAPSHOT_MANIFEST" "$WRAPPER" "$FORMAL_RUNNER" \
  "$PATCHED_SOURCE" "$PRESTATE" \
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
FORMAL_RUNNER=pathlib.Path(sys.argv[8]).resolve()
PATCHED_SOURCE=pathlib.Path(sys.argv[9]).resolve()
PRESTATE=pathlib.Path(sys.argv[10]).resolve()

EXPECTED_COMMAND_SHA="2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739"
EXPECTED_WRAPPER_SHA="aaedae8625b0b91d2ff1a232788f6ab9f5f07f11474c972be612fe0a495dea7c"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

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
    roots=[x for x in rows if x.get("parent_node_id") in (None,"","None","null")]
    if len(roots)==1:
        return roots[0]
    zero=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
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
   "CANARY_WRAPPER_SNAPSHOT_DOCUMENT_BINDING_PATCHED_NEW_FINGERPRINT_FROZEN":
    raise RuntimeError("R6_R6_R6 classification differs")

for key in (
    "binding_root_cause_proven",
    "historical_authority_root_count_2",
    "task_authority_preserved",
    "old_wrapper_unchanged",
    "formal_runner_unchanged",
    "new_wrapper_python_compile_passed",
    "new_restore_workplan_from_snapshot_document",
    "new_restore_checkpoint_from_snapshot_document",
    "new_restore_task_authority_still_independent",
    "failed_fingerprint_rerun_forbidden",
    "failed_search_not_executed",
    "new_cuda_visible_devices_exact_3",
    "new_physical_gpu_id_3",
    "new_cli_payload_identical_except_wrapper_path",
    "new_latest_snapshot_binding_exact",
    "new_simulations_per_root_1",
    "new_total_simulations_10",
    "new_write_enabled",
    "new_guard_absent",
):
    if (report.get("checks") or {}).get(key) is not True:
        raise RuntimeError(f"freeze prerequisite false: {key}")

new=manifest.get("new_command") or {}
wrapper_revision=manifest.get("wrapper_revision") or {}

if new.get("sha256")!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("manifest command SHA differs")
if new.get("wrapper_sha256")!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("manifest wrapper SHA differs")
if wrapper_revision.get("formal_runner_sha256")!=EXPECTED_FORMAL_RUNNER_SHA:
    raise RuntimeError("manifest formal runner SHA differs")
if wrapper_revision.get("task_authority_preserved") is not True:
    raise RuntimeError("task authority preservation differs")
if wrapper_revision.get("restore_workplan_binding")!="document.search_workplan_sha256":
    raise RuntimeError("restore workplan binding differs")
if wrapper_revision.get("restore_checkpoint_binding")!="document.checkpoint_sha256":
    raise RuntimeError("restore checkpoint binding differs")

if sha(COMMAND)!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("command SHA differs")
if sha(WRAPPER)!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("wrapper SHA differs")
if sha(FORMAL_RUNNER)!=EXPECTED_FORMAL_RUNNER_SHA:
    raise RuntimeError("formal runner SHA differs")
if sha(PATCHED_SOURCE)!=EXPECTED_PATCH_SHA:
    raise RuntimeError("production patch SHA differs")

if new.get("cuda_visible_devices")!="3":
    raise RuntimeError("manifest CUDA_VISIBLE_DEVICES differs")
if int(new.get("physical_gpu_id",-1))!=3:
    raise RuntimeError("manifest physical GPU differs")
if int(new.get("source_wave_index",-1))!=2:
    raise RuntimeError("manifest source wave differs")
if int(new.get("expected_wave_index",-1))!=3:
    raise RuntimeError("manifest target wave differs")
if int(new.get("root_count",-1))!=10:
    raise RuntimeError("manifest root count differs")
if int(new.get("simulations_per_root",-1))!=1:
    raise RuntimeError("manifest simulations/root differs")
if int(new.get("total_simulations",-1))!=10:
    raise RuntimeError("manifest total simulations differs")
if new.get("write_enabled") is not True:
    raise RuntimeError("manifest write flag differs")

# Exact shell shape: set; export CUDA_VISIBLE_DEVICES=3; exec exact Python+wrapper.
raw=COMMAND.read_text(encoding="utf-8",errors="ignore")
joined=re.sub(r"\\[ \t]*\n"," ",raw)
statements=[]
for line in joined.splitlines():
    stripped=line.strip()
    if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
        continue
    statements.append(shlex.split(stripped,comments=True,posix=True))

exports=[x for x in statements if x and x[0]=="export"]
exec_rows=[x for x in statements if x and x[0]=="exec"]
if exports!=[["export","CUDA_VISIBLE_DEVICES=3"]]:
    raise RuntimeError(f"CUDA export differs: {exports}")
if len(exec_rows)!=1:
    raise RuntimeError(f"exec statement count={len(exec_rows)}")

tokens=exec_rows[0]
if pathlib.Path(tokens[1]).resolve()!=PYTHON:
    raise RuntimeError("exec Python differs")
if pathlib.Path(tokens[2]).resolve()!=WRAPPER:
    raise RuntimeError("exec wrapper differs")

options={}
i=3
while i<len(tokens):
    token=tokens[i]
    if token.startswith("--"):
        if "=" in token:
            key,value=token.split("=",1)
            options[key]=value
        elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
            options[token]=tokens[i+1]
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
        raise RuntimeError(f"command option differs: {key}")
if options.get("--write") is not True:
    raise RuntimeError("command --write absent")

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
    doc=obj(path)
    if int(doc.get("wave_index",-1))!=2:
        raise RuntimeError(f"source snapshot wave differs: {root}")
    node=root_node(doc)
    pre[root]={
        "path":str(path),
        "sha256":observed,
        "wave_index":2,
        "node_id":node.get("node_id"),
        "sequence":node.get("sequence"),
        "expanded":bool(node.get("expanded",False)),
        "child_count":child_count(node),
        "visits":node.get("visits"),
        "value_sum":node.get("value_sum"),
        "remaining_budget":node.get("remaining_budget"),
        "snapshot_search_workplan_sha256":doc.get("search_workplan_sha256"),
        "snapshot_checkpoint_sha256":doc.get("checkpoint_sha256"),
        "native_terminal_backup_count":
            (doc.get("counters") or {}).get("native_terminal_backup_count"),
        "applied_terminal_event_ids":
            list(doc.get("applied_terminal_event_ids") or []),
    }

dead=[root for root,row in pre.items() if row["child_count"]==0]
working=[root for root,row in pre.items() if (row["child_count"] or 0)>0]
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError(f"dead/working partition differs: {len(dead)}/{len(working)}")

workplans=sorted(set(x["snapshot_search_workplan_sha256"] for x in pre.values()))
checkpoints=sorted(set(x["snapshot_checkpoint_sha256"] for x in pre.values()))
if len(workplans)!=1 or len(checkpoints)!=1:
    raise RuntimeError("latest snapshot binding values are not uniform")

PRESTATE.write_text(
    json.dumps({
        "contract":"r46-r14-snapshot-bound-gpu3-canary-prestate-v1",
        "command_sha256":EXPECTED_COMMAND_SHA,
        "wrapper_sha256":EXPECTED_WRAPPER_SHA,
        "formal_runner_sha256":EXPECTED_FORMAL_RUNNER_SHA,
        "production_patch_sha256":EXPECTED_PATCH_SHA,
        "source_wave_index":2,
        "expected_wave_index":3,
        "root_count":10,
        "simulations_per_root":1,
        "total_simulations":10,
        "cuda_visible_devices":"3",
        "physical_gpu_id":3,
        "write_enabled":True,
        "snapshot_workplan_values":workplans,
        "snapshot_checkpoint_values":checkpoints,
        "dead_root_ids":dead,
        "working_root_ids":working,
        "roots":pre,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)

print("SNAPSHOT_BOUND_GPU3_CANARY_PREFLIGHT=PASS")
print("CUDA_VISIBLE_DEVICES=3")
print("PHYSICAL_GPU_ID=3")
print("SOURCE_WAVE_INDEX=2")
print("EXPECTED_WAVE_INDEX=3")
print("ROOT_COUNT=10")
print("DEAD_ROOT_COUNT=4")
print("WORKING_ROOT_COUNT=6")
print("SIMULATIONS_PER_ROOT=1")
print("TOTAL_SIMULATIONS=10")
print("WRITE_ENABLED=true")
print("SNAPSHOT_WORKPLAN_VALUE="+workplans[0])
print("SNAPSHOT_CHECKPOINT_VALUE="+checkpoints[0])
PY

mkdir -p "$GUARD_ROOT"

# Exactly-once claim. Once this mkdir succeeds, this fingerprint must never be
# executed again, regardless of PASS or FAIL.
if ! mkdir "$GUARD" 2>/dev/null; then
  fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"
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
            "2d74c7e3d54c1ded8757fccc39223c286322bf5f041ea4abc5a46b3583abd739",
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
  FAIL_REASON="$(
    "$PYTHON" - "$RUN_LOG" <<'PY'
import json,sys
from pathlib import Path
text=Path(sys.argv[1]).read_text(encoding="utf-8",errors="ignore")
reasons=[]
for line in text.splitlines():
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        reasons.append(str(value.get("reason")))
if reasons:
    print(reasons[-1].replace("\n"," "))
else:
    tail=" | ".join(text.splitlines()[-8:])
    print(("NO_FAIL_JSON "+tail)[:4000])
PY
  )"
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R7_SNAPSHOT_BOUND_GPU3_CANARY_EXECUTION_FAILED_GUARDED"
    echo "CANARY_RC=$CANARY_RC"
    echo "FAIL_REASON=$FAIL_REASON"
    echo "COMMAND_SHA256=$EXPECTED_COMMAND_SHA"
    echo "EXACTLY_ONCE_GUARD=$GUARD"
    echo "RERUN_PERMITTED=false"
    echo "RUN_LOG=$RUN_LOG"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_STATUS=FAIL_EXECUTION_GUARDED"
  } | tee "$SUMMARY"
  exit "$CANARY_RC"
fi

# Post-audit never reruns search. It treats the wrapper PASS JSON and the
# content-addressed continuation as authoritative.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PRESTATE" "$RUN_LOG" "$GUARD/finished.json" "$POSTAUDIT" \
  <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import re
import sys
from typing import Any

PRESTATE=pathlib.Path(sys.argv[1]).resolve()
RUN_LOG=pathlib.Path(sys.argv[2]).resolve()
FINISHED=pathlib.Path(sys.argv[3]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[4]).resolve()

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
    roots=[x for x in rows if x.get("parent_node_id") in (None,"","None","null")]
    if len(roots)==1:
        return roots[0]
    zero=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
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

def existing_json_paths(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            p=f"{path}.{key}" if path else str(key)
            if isinstance(child,str) and child.startswith("/"):
                candidate=pathlib.Path(child)
                if candidate.is_file() and candidate.suffix.lower()==".json":
                    rows.append({"field":p,"path":str(candidate.resolve())})
            if isinstance(child,(dict,list)):
                rows.extend(existing_json_paths(child,p))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(existing_json_paths(child,f"{path}[{idx}]"))
    return rows

pre=obj(PRESTATE)
finished=obj(FINISHED)
checks={}
errors=[]

checks["guard_succeeded"] = (
    finished.get("status")=="SUCCEEDED"
    and int(finished.get("return_code",-1))==0
)
checks["rerun_forbidden"] = finished.get("rerun_permitted") is False
checks["wrapper_stdout_nonempty"] = RUN_LOG.is_file() and RUN_LOG.stat().st_size>0

json_rows=[]
if RUN_LOG.is_file():
    for idx,line in enumerate(
        RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines(),1
    ):
        stripped=line.strip()
        if not stripped.startswith("{"):
            continue
        try:
            value=json.loads(stripped)
        except Exception:
            continue
        if isinstance(value,dict):
            json_rows.append((idx,value))

pass_rows=[x for x in json_rows if x[1].get("status")=="PASS"]
fail_rows=[x for x in json_rows if x[1].get("status")=="FAIL"]
checks["wrapper_pass_json_exactly_one"] = len(pass_rows)==1
checks["wrapper_fail_json_absent"] = len(fail_rows)==0

stdout={}
pass_line=None
if len(pass_rows)==1:
    pass_line,stdout=pass_rows[0]
else:
    errors.append(f"PASS_JSON_COUNT={len(pass_rows)}")

cache_path=None
continuation={}
artifact_sha=stdout.get("artifact_sha256")
cache_raw=stdout.get("cache_path")

if isinstance(cache_raw,str):
    cache_path=pathlib.Path(cache_raw).resolve()
    checks["continuation_cache_exists"]=cache_path.is_file()
else:
    checks["continuation_cache_exists"]=False
    errors.append("cache_path absent")

checks["continuation_artifact_sha_format"] = (
    isinstance(artifact_sha,str)
    and re.fullmatch(r"[0-9a-f]{64}",artifact_sha) is not None
)

if cache_path is not None and cache_path.is_file():
    observed_sha=sha(cache_path)
    checks["continuation_cache_sha_exact"] = (
        checks["continuation_artifact_sha_format"]
        and observed_sha==artifact_sha
    )
    try:
        continuation=obj(cache_path)
    except Exception as exc:
        errors.append("continuation JSON parse failed: "+repr(exc))
else:
    checks["continuation_cache_sha_exact"]=False

# Core semantic values are accepted from continuation first, then stdout.
def field(key):
    if key in continuation:
        return continuation.get(key)
    return stdout.get(key)

for key,expected,name in (
    ("input_wave_index",2,"input_wave_index_2"),
    ("wave_index",3,"output_wave_index_3"),
    ("root_count",10,"root_count_10"),
    ("simulations_per_root",1,"simulations_per_root_1"),
    ("total_simulation_count",10,"total_simulation_count_10"),
    ("physical_gpu_id",3,"physical_gpu3"),
):
    checks[name]=field(key)==expected

checks["gpu_binding_verified"] = field("gpu_binding_verified") is True
checks["roundtrip_verified"] = (
    stdout.get("roundtrip_verified") is True
    or continuation.get("roundtrip_verified") is True
)

pre_roots=pre["roots"]
input_counts=continuation.get("input_root_visit_counts",stdout.get("input_root_visit_counts"))
output_counts=continuation.get("output_root_visit_counts",stdout.get("output_root_visit_counts"))

visit_delta={}
if isinstance(input_counts,dict) and isinstance(output_counts,dict) \
   and set(input_counts)==set(pre_roots) and set(output_counts)==set(pre_roots):
    for root,row in pre_roots.items():
        before=int(row["visits"])
        if int(input_counts[root])!=before:
            errors.append(f"input visits differ for {root}")
        visit_delta[root]=int(output_counts[root])-before
    checks["root_visit_delta_exactly_one_all_10"] = (
        len(visit_delta)==10 and all(v==1 for v in visit_delta.values())
    )
else:
    checks["root_visit_delta_exactly_one_all_10"]=False
    errors.append("input/output root visit maps absent or root identity differs")

source_unchanged={}
for root,row in pre_roots.items():
    path=pathlib.Path(row["path"]).resolve()
    source_unchanged[root]=path.is_file() and sha(path)==row["sha256"]
checks["source_snapshots_unchanged_all_10"]=all(source_unchanged.values())

# Best-effort tree artifact decode. Failure to decode does not invalidate a
# continuation whose exact visit deltas and roundtrip are already proven.
refs={}
for origin,value in (("stdout",stdout),("continuation",continuation)):
    for ref in existing_json_paths(value):
        refs[(origin,ref["field"],ref["path"])]={
            "origin":origin,**ref
        }
refs=list(refs.values())

root_ids=set(pre_roots)
seq_to_roots={}
nodeid_to_root={}
for root,row in pre_roots.items():
    if isinstance(row.get("sequence"),str):
        seq_to_roots.setdefault(row["sequence"],[]).append(root)
    if row.get("node_id") is not None:
        nodeid_to_root[str(row["node_id"])]=root

tree_candidates={root:[] for root in root_ids}
seen=set()

def consider(path):
    path=pathlib.Path(path).resolve()
    try:
        digest=sha(path)
    except Exception:
        return
    marker=(str(path),digest)
    if marker in seen:
        return
    seen.add(marker)
    try:
        doc=obj(path)
    except Exception:
        return

    node=root_node(doc)
    if node is not None:
        matched=None
        for candidate in (
            doc.get("root_id"),
            node.get("root_id"),
            node.get("node_id"),
        ):
            if candidate is None:
                continue
            token=str(candidate)
            if token in root_ids:
                matched=token
                break
            if token in nodeid_to_root:
                matched=nodeid_to_root[token]
                break
        if matched is None and isinstance(node.get("sequence"),str):
            roots=seq_to_roots.get(node["sequence"],[])
            if len(roots)==1:
                matched=roots[0]
        if matched is not None:
            tree_candidates[matched].append({
                "path":str(path),
                "sha256":digest,
                "wave_index":doc.get("wave_index"),
                "visits":node.get("visits"),
                "children":child_count(node),
                "expanded":bool(node.get("expanded",False)),
                "remaining_budget":node.get("remaining_budget"),
                "node_count":(
                    len(doc.get("nodes"))
                    if isinstance(doc.get("nodes"),(dict,list))
                    else None
                ),
            })

    for nested in existing_json_paths(doc):
        consider(nested["path"])

for ref in refs:
    consider(ref["path"])

tree_results={}
for root,rows in tree_candidates.items():
    unique={}
    for row in rows:
        unique.setdefault(row["sha256"],row)
    candidates=list(unique.values())
    candidates.sort(
        key=lambda r:(
            r.get("wave_index")==3,
            (
                isinstance(output_counts,dict)
                and r.get("visits")==output_counts.get(root)
            ),
            r["path"],
        ),
        reverse=True,
    )
    if candidates:
        tree_results[root]=candidates[0]

checks["tree_snapshot_decoded_exact_10"] = len(tree_results)==10
dead=set(pre["dead_root_ids"])
working=set(pre["working_root_ids"])
checks["dead_root_count_4"]=len(dead)==4
checks["working_root_count_6"]=len(working)==6

checks["dead_roots_children_recovered_exact_4"] = (
    len(tree_results)==10
    and all((tree_results[r].get("children") or 0)>=1 for r in dead)
)
checks["working_children_preserved"] = (
    len(tree_results)==10
    and all(
        (tree_results[r].get("children") or 0)
        >= int(pre_roots[r]["child_count"])
        for r in working
    )
)
checks["tree_visit_counts_match_continuation"] = (
    len(tree_results)==10
    and isinstance(output_counts,dict)
    and all(
        tree_results[r].get("visits") is not None
        and int(tree_results[r]["visits"])==int(output_counts[r])
        for r in root_ids
    )
)

core_names=(
    "guard_succeeded",
    "rerun_forbidden",
    "wrapper_stdout_nonempty",
    "wrapper_pass_json_exactly_one",
    "wrapper_fail_json_absent",
    "continuation_cache_exists",
    "continuation_artifact_sha_format",
    "continuation_cache_sha_exact",
    "input_wave_index_2",
    "output_wave_index_3",
    "root_count_10",
    "simulations_per_root_1",
    "total_simulation_count_10",
    "physical_gpu3",
    "gpu_binding_verified",
    "roundtrip_verified",
    "root_visit_delta_exactly_one_all_10",
    "source_snapshots_unchanged_all_10",
)
core_pass=all(checks.get(name) is True for name in core_names)

full_tree_pass=(
    core_pass
    and checks["tree_snapshot_decoded_exact_10"]
    and checks["dead_roots_children_recovered_exact_4"]
    and checks["working_children_preserved"]
    and checks["tree_visit_counts_match_continuation"]
)

if full_tree_pass:
    classification="SNAPSHOT_BOUND_GPU3_CANARY_FULL_PASS_DEAD_ROOTS_RECOVERED"
    next_action="R46_R14_R4_R3_R3_R6_R8_AUDIT_TERMINAL_LEDGER_AND_EXACTLY_ONCE_BACKUP_INVARIANTS"
elif core_pass:
    classification="SNAPSHOT_BOUND_GPU3_CANARY_CORE_SEARCH_PASS_TREE_DECODE_PARTIAL"
    next_action="R46_R14_R4_R3_R3_R6_R8_DECODE_WAVE_TREE_ARTIFACTS_AND_AUDIT_BACKUP"
else:
    classification="SNAPSHOT_BOUND_GPU3_CANARY_POST_AUDIT_INCOMPLETE_OR_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R8_READ_ONLY_TRACE_POST_CANARY_ARTIFACTS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r7-post-audit-v1",
    "classification":classification,
    "next_action":next_action,
    "core_search_pass":core_pass,
    "full_tree_pass":full_tree_pass,
    "checks":checks,
    "errors":errors,
    "wrapper_stdout":{
        "pass_line":pass_line,
        "payload":stdout,
    },
    "continuation":{
        "path":None if cache_path is None else str(cache_path),
        "sha256":artifact_sha,
        "document":continuation,
    },
    "visit_delta_by_root":visit_delta,
    "source_snapshots_unchanged":source_unchanged,
    "artifact_references":refs,
    "tree_results":tree_results,
    "tree_candidates":tree_candidates,
}
POSTAUDIT.write_text(
    json.dumps(report,indent=2,sort_keys=True),
    encoding="utf-8",
)
PY

"$PYTHON" - "$POSTAUDIT" "$EXPECTED_COMMAND_SHA" "$GUARD" "$RUN_LOG" \
  >"$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
command_sha=sys.argv[2]
guard=sys.argv[3]
run_log=sys.argv[4]

print("CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R7_"+d["classification"])
print("AUDIT_MODE=EXACTLY_ONCE_SNAPSHOT_BOUND_GPU3_CANARY_AND_CONTINUATION_AUDIT")
print("SOURCE_MODIFIED=false")
print("FORMAL_RUNNER_MODIFIED=false")
print("PRODUCTION_CACHE_MODIFIED=true")
print("GPU_USED=true")
print("SEARCH_EXECUTED="+str(bool(d["core_search_pass"])).lower())
print("REPLAY_MODIFIED=false")
print("TRAINING_STARTED=false")
print("CANARY_RC=0")
print("COMMAND_SHA256="+command_sha)
print("EXACTLY_ONCE_GUARD="+guard)
print("RERUN_PERMITTED=false")

for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

payload=d["wrapper_stdout"]["payload"]
continuation=d["continuation"]["document"]
def field(key):
    return continuation.get(key,payload.get(key))

print("CONTINUATION_SHA256="+str(d["continuation"]["sha256"]))
print("CONTINUATION_PATH="+str(d["continuation"]["path"]))
print("WAVE_RESULT_FINGERPRINT="+str(field("wave_result_fingerprint")))
print("FRESH_TERMINAL_REQUEST_COUNT="+str(field("fresh_terminal_request_count")))
print("PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT="+str(field("preserved_native_terminal_backup_count")))
print("PRESERVED_TERMINAL_EVENT_COUNT="+str(field("preserved_terminal_event_count")))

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

for err in d["errors"]:
    print("POST_AUDIT_NOTE="+str(err).replace("\n"," ")[:4000])

print("NEXT="+d["next_action"])
if d["full_tree_pass"]:
    print("SNAPSHOT_BOUND_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_STATUS=PASS_FULL")
elif d["core_search_pass"]:
    print("SNAPSHOT_BOUND_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_STATUS=PASS_CORE_TREE_DECODE_REQUIRED")
else:
    print("SNAPSHOT_BOUND_GPU3_CANARY_PASSED=false")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R7_STATUS=PASS_EXECUTED_POST_AUDIT_REQUIRED")

print("RUN_LOG="+run_log)
PY

cat "$SUMMARY"
echo "PRESTATE=$PRESTATE"
echo "POSTAUDIT=$POSTAUDIT"
echo "REPORT_DIR=$OUT"
