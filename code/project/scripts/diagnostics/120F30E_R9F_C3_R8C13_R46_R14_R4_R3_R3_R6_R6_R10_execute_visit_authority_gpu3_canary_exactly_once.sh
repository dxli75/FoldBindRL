#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_visit_authority_gpu3_canary_${STAMP}"
RUN_LOG="$OUT/visit_authority_gpu3_canary.log"
PRESTATE="$OUT/pre_execution_state.json"
POSTAUDIT="$OUT/post_execution_audit.json"
SUMMARY="$OUT/summary.txt"

EXPECTED_COMMAND_SHA="e9aa96ccd6d1e100c0aecfdb363296ba2208bf4904d65cc5df70f54a792a3126"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

WRAPPER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"
FORMAL_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
PATCHED_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

GUARD_ROOT="$PROJECT/outputs/diagnostics/r46_r14_execution_guards"
GUARD="$GUARD_ROOT/$EXPECTED_COMMAND_SHA"

mkdir -p "$OUT"

fail() {
  local rc="$1"; shift
  echo "ERROR=$*"
  exit "$rc"
}

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
}

FREEZE_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R9_patch_visit_authority_and_freeze_*')"
[ -n "$FREEZE_DIR" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R6_R9_FREEZE_DIR_NOT_FOUND"

FREEZE_REPORT="$FREEZE_DIR/r46_r14_r4_r3_r3_r6_r6_r9_visit_authority_patch.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_visit_authority_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_visit_authority_gpu3_canary_command.sh"

SNAPSHOT_MANIFEST="$(
  "$PYTHON" - "$FREEZE_MANIFEST" <<'PY_GET_MANIFEST'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["new_command"]["latest_snapshot_manifest_path"])
PY_GET_MANIFEST
)"

for f in "$FREEZE_REPORT" "$FREEZE_MANIFEST" "$COMMAND" \
         "$SNAPSHOT_MANIFEST" "$WRAPPER" "$FORMAL_RUNNER" \
         "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$COMMAND" | awk '{print $1}')" = "$EXPECTED_COMMAND_SHA" ] \
  || fail 2 "COMMAND_SHA_DIFFERS"
[ "$(sha256sum "$WRAPPER" | awk '{print $1}')" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS"
[ "$(sha256sum "$FORMAL_RUNNER" | awk '{print $1}')" = "$EXPECTED_FORMAL_RUNNER_SHA" ] \
  || fail 2 "FORMAL_RUNNER_SHA_DIFFERS"
[ "$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCHED_SOURCE_SHA_DIFFERS"

[ ! -e "$GUARD" ] || fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"

# Strict preflight. GPU is hidden from this auditor; the frozen command itself
# exports CUDA_VISIBLE_DEVICES=3.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$FREEZE_REPORT" "$FREEZE_MANIFEST" \
  "$COMMAND" "$SNAPSHOT_MANIFEST" "$WRAPPER" "$FORMAL_RUNNER" \
  "$PATCHED_SOURCE" "$PRESTATE" \
  <<'PY_PREFLIGHT'
from __future__ import annotations

import hashlib,json,pathlib,re,shlex,sys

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

EXPECTED_COMMAND_SHA="e9aa96ccd6d1e100c0aecfdb363296ba2208bf4904d65cc5df70f54a792a3126"
EXPECTED_WRAPPER_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_FORMAL_RUNNER_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

def load(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def root_node(document):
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
    roots=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
    ]
    if len(roots)==1:
        return roots[0]
    raise RuntimeError("root node not uniquely resolved")

def child_count(node):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

report=load(FREEZE_REPORT)
manifest=load(FREEZE_MANIFEST)
snap_manifest=load(SNAPSHOT_MANIFEST)

if report.get("classification")!="CANARY_VISIT_START_AUTHORITY_PATCHED_TO_LATEST_SNAPSHOT_NEW_FINGERPRINT_FROZEN":
    raise RuntimeError("R9 classification differs")

for key in (
    "post_search_failure_before_persistence_proven",
    "failed_search_executed_in_memory",
    "failed_wave3_continuation_absent",
    "failed_source_snapshots_unchanged",
    "packing_evidence_cache_side_effects_preserved",
    "packing_evidence_cache_reuse_permitted",
    "old_wrapper_unchanged",
    "formal_runner_unchanged",
    "new_wrapper_python_compile_passed",
    "task_authority_preserved",
    "snapshot_restore_authority_preserved",
    "new_start_visit_authority_from_snapshot_document",
    "new_audit_wave_reuse_uses_wave_start_snapshots",
    "new_continuation_input_visits_use_wave_start_snapshots",
    "failed_fingerprint_rerun_forbidden",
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
        raise RuntimeError(f"R9 prerequisite false: {key}")

new=manifest.get("new_command") or {}
rev=manifest.get("wrapper_revision") or {}
failed=manifest.get("failed_fingerprint") or {}

if new.get("sha256")!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("manifest command SHA differs")
if new.get("wrapper_sha256")!=EXPECTED_WRAPPER_SHA:
    raise RuntimeError("manifest wrapper SHA differs")
if rev.get("formal_runner_sha256")!=EXPECTED_FORMAL_RUNNER_SHA:
    raise RuntimeError("manifest formal runner SHA differs")
if rev.get("start_visit_authority")!="latest_snapshot_document.root_node.visits":
    raise RuntimeError("start visit authority differs")
if rev.get("audit_wave_reuse_input_authority")!="wave_start_snapshots":
    raise RuntimeError("audit authority differs")
if rev.get("continuation_input_root_visit_authority")!="wave_start_snapshots":
    raise RuntimeError("continuation input visit authority differs")
if failed.get("mcts_search_executed_in_memory") is not True:
    raise RuntimeError("R7 in-memory search provenance differs")
if failed.get("wave3_continuation_present") is not False:
    raise RuntimeError("R7 wave3 persistence provenance differs")
if int(failed.get("partial_cache_artifact_count",-1))!=80:
    raise RuntimeError("R7 partial cache count differs")
if failed.get("packing_evidence_cache_reuse_permitted") is not True:
    raise RuntimeError("packing cache reuse contract differs")

for path,expected,label in (
    (COMMAND,EXPECTED_COMMAND_SHA,"command"),
    (WRAPPER,EXPECTED_WRAPPER_SHA,"wrapper"),
    (FORMAL_RUNNER,EXPECTED_FORMAL_RUNNER_SHA,"formal runner"),
    (PATCHED_SOURCE,EXPECTED_PATCH_SHA,"production patch"),
):
    if sha(path)!=expected:
        raise RuntimeError(f"{label} SHA differs")

if new.get("cuda_visible_devices")!="3":
    raise RuntimeError("CUDA_VISIBLE_DEVICES differs")
if int(new.get("physical_gpu_id",-1))!=3:
    raise RuntimeError("physical GPU differs")
if int(new.get("source_wave_index",-1))!=2:
    raise RuntimeError("source wave differs")
if int(new.get("expected_wave_index",-1))!=3:
    raise RuntimeError("expected wave differs")
if int(new.get("root_count",-1))!=10:
    raise RuntimeError("root count differs")
if int(new.get("simulations_per_root",-1))!=1:
    raise RuntimeError("simulations/root differs")
if int(new.get("total_simulations",-1))!=10:
    raise RuntimeError("total simulations differs")
if new.get("write_enabled") is not True:
    raise RuntimeError("write mode differs")

raw=COMMAND.read_text(encoding="utf-8",errors="ignore")
joined=re.sub(r"\\[ \t]*\n"," ",raw)
rows=[]
for line in joined.splitlines():
    s=line.strip()
    if not s or s.startswith("#") or s.startswith("#!"):
        continue
    rows.append(shlex.split(s,comments=True,posix=True))

exports=[r for r in rows if r and r[0]=="export"]
exec_rows=[r for r in rows if r and r[0]=="exec"]
if exports!=[["export","CUDA_VISIBLE_DEVICES=3"]]:
    raise RuntimeError(f"CUDA export differs: {exports}")
if len(exec_rows)!=1:
    raise RuntimeError("exec statement count differs")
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
            k,v=token.split("=",1); options[k]=v
        elif i+1<len(tokens) and not tokens[i+1].startswith("--"):
            options[token]=tokens[i+1]; i+=1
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

frozen_start={
    str(k):int(v)
    for k,v in (rev.get("latest_start_visits_by_root") or {}).items()
}
if len(frozen_start)!=10:
    raise RuntimeError("R9 frozen start visit inventory differs")

pre={}
for root,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"source snapshot missing: {root}")
    observed=sha(path)
    if observed!=str(row["sha256"]):
        raise RuntimeError(f"source snapshot SHA differs: {root}")
    doc=load(path)
    if int(doc.get("wave_index",-1))!=2:
        raise RuntimeError(f"source snapshot wave differs: {root}")
    node=root_node(doc)
    visits=int(node["visits"])
    if visits!=frozen_start[root]:
        raise RuntimeError(
            f"source snapshot visits differ for {root}: {visits} != {frozen_start[root]}"
        )
    pre[root]={
        "path":str(path),
        "sha256":observed,
        "wave_index":2,
        "node_id":node.get("node_id"),
        "sequence":node.get("sequence"),
        "visits":visits,
        "child_count":child_count(node),
        "expanded":bool(node.get("expanded",False)),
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

PRESTATE.write_text(
    json.dumps({
        "contract":"r46-r14-visit-authority-gpu3-canary-prestate-v1",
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
        "r7_in_memory_search_executed":True,
        "r7_wave3_continuation_present":False,
        "r7_partial_cache_artifact_count":80,
        "packing_evidence_cache_reuse_permitted":True,
        "frozen_start_visits_by_root":frozen_start,
        "dead_root_ids":dead,
        "working_root_ids":working,
        "roots":pre,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)

print("VISIT_AUTHORITY_GPU3_CANARY_PREFLIGHT=PASS")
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
print("R7_IN_MEMORY_SEARCH_EXECUTED=true")
print("R7_WAVE3_CONTINUATION_PRESENT=false")
print("R7_PARTIAL_CACHE_ARTIFACT_COUNT=80")
print("PACKING_EVIDENCE_CACHE_REUSE_PERMITTED=true")
print("FROZEN_START_VISITS_BY_ROOT="+json.dumps(frozen_start,sort_keys=True))
PY_PREFLIGHT

mkdir -p "$GUARD_ROOT"

# Exactly-once claim. After this mkdir succeeds, this fingerprint may never be
# executed again, regardless of success or failure.
if ! mkdir "$GUARD" 2>/dev/null; then
  fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"
fi

"$PYTHON" - "$GUARD" "$COMMAND" "$PRESTATE" <<'PY_GUARD_START'
import datetime,json,os,pathlib,socket,sys
guard=pathlib.Path(sys.argv[1])
command=pathlib.Path(sys.argv[2]).resolve()
prestate=pathlib.Path(sys.argv[3]).resolve()
(guard/"started.json").write_text(
    json.dumps({
        "status":"STARTED",
        "started_at_utc":datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "host":socket.gethostname(),
        "pid":os.getpid(),
        "command_path":str(command),
        "command_sha256":
            "e9aa96ccd6d1e100c0aecfdb363296ba2208bf4904d65cc5df70f54a792a3126",
        "prestate_path":str(prestate),
        "exactly_once_claim":True,
        "rerun_permitted":False,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY_GUARD_START

set +e
bash "$COMMAND" >"$RUN_LOG" 2>&1
CANARY_RC=$?
set -e

"$PYTHON" - "$GUARD" "$CANARY_RC" "$RUN_LOG" <<'PY_GUARD_FINISH'
import datetime,json,pathlib,sys
guard=pathlib.Path(sys.argv[1])
rc=int(sys.argv[2])
run_log=pathlib.Path(sys.argv[3]).resolve()
(guard/"finished.json").write_text(
    json.dumps({
        "status":"SUCCEEDED" if rc==0 else "FAILED",
        "finished_at_utc":datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "return_code":rc,
        "run_log":str(run_log),
        "run_log_size_bytes":run_log.stat().st_size if run_log.exists() else None,
        "rerun_permitted":False,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY_GUARD_FINISH

if [ "$CANARY_RC" -ne 0 ]; then
  FAIL_REASON="$(
    "$PYTHON" - "$RUN_LOG" <<'PY_FAIL_REASON'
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
    print(("NO_FAIL_JSON "+" | ".join(text.splitlines()[-10:]))[:5000])
PY_FAIL_REASON
  )"
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R10_VISIT_AUTHORITY_GPU3_CANARY_EXECUTION_FAILED_GUARDED"
    echo "CANARY_RC=$CANARY_RC"
    echo "FAIL_REASON=$FAIL_REASON"
    echo "COMMAND_SHA256=$EXPECTED_COMMAND_SHA"
    echo "EXACTLY_ONCE_GUARD=$GUARD"
    echo "RERUN_PERMITTED=false"
    echo "RUN_LOG=$RUN_LOG"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_STATUS=FAIL_EXECUTION_GUARDED"
  } | tee "$SUMMARY"
  exit "$CANARY_RC"
fi

# Authoritative post-audit: no search execution occurs in this block.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PRESTATE" "$RUN_LOG" "$GUARD/finished.json" "$POSTAUDIT" \
  <<'PY_POST'
from __future__ import annotations

import hashlib,json,pathlib,re,sys
from typing import Any

PRESTATE=pathlib.Path(sys.argv[1]).resolve()
RUN_LOG=pathlib.Path(sys.argv[2]).resolve()
FINISHED=pathlib.Path(sys.argv[3]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[4]).resolve()

def load(path):
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def root_node(document):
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
    roots=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
    ]
    return roots[0] if len(roots)==1 else None

def child_count(node):
    if not isinstance(node,dict):
        return None
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

def json_paths(value:Any,path=""):
    rows=[]
    if isinstance(value,dict):
        for key,child in value.items():
            loc=f"{path}.{key}" if path else str(key)
            if isinstance(child,str) and child.startswith("/"):
                p=pathlib.Path(child)
                if p.is_file() and p.suffix.lower()==".json":
                    rows.append({"field":loc,"path":str(p.resolve())})
            if isinstance(child,(dict,list)):
                rows.extend(json_paths(child,loc))
    elif isinstance(value,list):
        for idx,child in enumerate(value):
            if isinstance(child,(dict,list)):
                rows.extend(json_paths(child,f"{path}[{idx}]"))
    return rows

pre=load(PRESTATE)
finished=load(FINISHED)

checks={}
notes=[]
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
        s=line.strip()
        if not s.startswith("{"):
            continue
        try:
            value=json.loads(s)
        except Exception:
            continue
        if isinstance(value,dict):
            json_rows.append((idx,value))

pass_rows=[row for row in json_rows if row[1].get("status")=="PASS"]
fail_rows=[row for row in json_rows if row[1].get("status")=="FAIL"]
checks["wrapper_pass_json_exactly_one"]=len(pass_rows)==1
checks["wrapper_fail_json_absent"]=len(fail_rows)==0

stdout={}
pass_line=None
if len(pass_rows)==1:
    pass_line,stdout=pass_rows[0]
else:
    notes.append(f"PASS_JSON_COUNT={len(pass_rows)}")

cache_raw=stdout.get("cache_path")
artifact_sha=stdout.get("artifact_sha256")
cache_path=pathlib.Path(cache_raw).resolve() if isinstance(cache_raw,str) else None

checks["continuation_artifact_sha_format"] = (
    isinstance(artifact_sha,str)
    and re.fullmatch(r"[0-9a-f]{64}",artifact_sha) is not None
)
checks["continuation_cache_exists"] = (
    cache_path is not None and cache_path.is_file()
)

continuation={}
if checks["continuation_cache_exists"]:
    checks["continuation_cache_sha_exact"] = (
        checks["continuation_artifact_sha_format"]
        and sha(cache_path)==artifact_sha
    )
    try:
        continuation=load(cache_path)
    except Exception as exc:
        checks["continuation_cache_sha_exact"]=False
        notes.append("continuation parse failed: "+repr(exc))
else:
    checks["continuation_cache_sha_exact"]=False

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

checks["gpu_binding_verified"]=field("gpu_binding_verified") is True
checks["roundtrip_verified"]=(
    stdout.get("roundtrip_verified") is True
    or continuation.get("roundtrip_verified") is True
)

frozen_start={
    str(k):int(v)
    for k,v in pre["frozen_start_visits_by_root"].items()
}
input_counts=continuation.get(
    "input_root_visit_counts",
    stdout.get("input_root_visit_counts"),
)
output_counts=continuation.get(
    "output_root_visit_counts",
    stdout.get("output_root_visit_counts"),
)

checks["input_root_visit_counts_present"]=isinstance(input_counts,dict)
checks["output_root_visit_counts_present"]=isinstance(output_counts,dict)
checks["input_root_visit_identity_exact_10"]=(
    isinstance(input_counts,dict)
    and set(input_counts)==set(frozen_start)
)
checks["output_root_visit_identity_exact_10"]=(
    isinstance(output_counts,dict)
    and set(output_counts)==set(frozen_start)
)

input_exact={}
visit_delta={}
if checks["input_root_visit_identity_exact_10"] and checks["output_root_visit_identity_exact_10"]:
    for root,start in frozen_start.items():
        observed_before=int(input_counts[root])
        observed_after=int(output_counts[root])
        input_exact[root]=(observed_before==start)
        visit_delta[root]=observed_after-observed_before
else:
    notes.append("input/output visit maps absent or root identity differs")

checks["input_root_visit_counts_equal_r9_frozen_all_10"]=(
    len(input_exact)==10 and all(input_exact.values())
)
checks["root_visit_delta_exactly_one_all_10"]=(
    len(visit_delta)==10 and all(delta==1 for delta in visit_delta.values())
)

# Source latest snapshots must remain immutable after the canary.
source_unchanged={}
for root,row in pre["roots"].items():
    path=pathlib.Path(row["path"]).resolve()
    source_unchanged[root]=path.is_file() and sha(path)==row["sha256"]
checks["source_snapshots_unchanged_all_10"]=all(source_unchanged.values())

# Preserve native terminal/backup evidence; this canary may issue fresh terminal
# requests, but must not fabricate applied native backups inside search.
pre_native=sum(
    int(row.get("native_terminal_backup_count") or 0)
    for row in pre["roots"].values()
)
pre_events=sum(
    len(row.get("applied_terminal_event_ids") or [])
    for row in pre["roots"].values()
)
preserved_native=field("preserved_native_terminal_backup_count")
preserved_events=field("preserved_terminal_event_count")

checks["preserved_native_terminal_backup_count_matches_prestate"]=(
    isinstance(preserved_native,int) and preserved_native==pre_native
)
checks["preserved_terminal_event_count_matches_prestate"]=(
    isinstance(preserved_events,int) and preserved_events==pre_events
)

# Best-effort decode of tree snapshots referenced by stdout/continuation.
refs={}
for origin,value in (("stdout",stdout),("continuation",continuation)):
    for ref in json_paths(value):
        refs[(origin,ref["field"],ref["path"])]={
            "origin":origin,**ref
        }
refs=list(refs.values())

root_ids=set(frozen_start)
seq_to_roots={}
nodeid_to_root={}
for root,row in pre["roots"].items():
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
        doc=load(path)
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
                matched=token; break
            if token in nodeid_to_root:
                matched=nodeid_to_root[token]; break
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

    for nested in json_paths(doc):
        consider(nested["path"])

for ref in refs:
    consider(ref["path"])

tree_results={}
for root,candidates in tree_candidates.items():
    unique={}
    for row in candidates:
        unique.setdefault(row["sha256"],row)
    rows=list(unique.values())
    rows.sort(
        key=lambda row:(
            row.get("wave_index")==3,
            (
                isinstance(output_counts,dict)
                and row.get("visits")==output_counts.get(root)
            ),
            row["path"],
        ),
        reverse=True,
    )
    if rows:
        tree_results[root]=rows[0]

checks["tree_snapshot_decoded_exact_10"]=len(tree_results)==10
dead=set(pre["dead_root_ids"])
working=set(pre["working_root_ids"])
checks["dead_root_count_4"]=len(dead)==4
checks["working_root_count_6"]=len(working)==6
checks["dead_roots_children_recovered_exact_4"]=(
    len(tree_results)==10
    and all((tree_results[root].get("children") or 0)>=1 for root in dead)
)
checks["working_children_preserved"]=(
    len(tree_results)==10
    and all(
        (tree_results[root].get("children") or 0)
        >= int(pre["roots"][root]["child_count"])
        for root in working
    )
)
checks["tree_visit_counts_match_continuation"]=(
    len(tree_results)==10
    and isinstance(output_counts,dict)
    and all(
        tree_results[root].get("visits") is not None
        and int(tree_results[root]["visits"])==int(output_counts[root])
        for root in root_ids
    )
)

core_names=(
    "guard_succeeded",
    "rerun_forbidden",
    "wrapper_stdout_nonempty",
    "wrapper_pass_json_exactly_one",
    "wrapper_fail_json_absent",
    "continuation_artifact_sha_format",
    "continuation_cache_exists",
    "continuation_cache_sha_exact",
    "input_wave_index_2",
    "output_wave_index_3",
    "root_count_10",
    "simulations_per_root_1",
    "total_simulation_count_10",
    "physical_gpu3",
    "gpu_binding_verified",
    "roundtrip_verified",
    "input_root_visit_counts_present",
    "output_root_visit_counts_present",
    "input_root_visit_identity_exact_10",
    "output_root_visit_identity_exact_10",
    "input_root_visit_counts_equal_r9_frozen_all_10",
    "root_visit_delta_exactly_one_all_10",
    "source_snapshots_unchanged_all_10",
    "preserved_native_terminal_backup_count_matches_prestate",
    "preserved_terminal_event_count_matches_prestate",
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
    classification="VISIT_AUTHORITY_GPU3_CANARY_FULL_PASS_DEAD_ROOTS_RECOVERED"
    next_action="R46_R14_R4_R3_R3_R6_R11_AUDIT_TERMINAL_LEDGER_BACKUP_AND_FORMAL_RUNNER_PARITY"
elif core_pass:
    classification="VISIT_AUTHORITY_GPU3_CANARY_CORE_PASS_TREE_DECODE_PARTIAL"
    next_action="R46_R14_R4_R3_R3_R6_R11_DECODE_TREE_ARTIFACTS_AND_AUDIT_FORMAL_RUNNER_PARITY"
else:
    classification="VISIT_AUTHORITY_GPU3_CANARY_POST_AUDIT_FAILED_OR_INCOMPLETE"
    next_action="R46_R14_R4_R3_R3_R6_R11_READ_ONLY_TRACE_CANARY_ARTIFACTS"

POSTAUDIT.write_text(
    json.dumps({
        "contract":"r46-r14-r4-r3-r3-r6-r6-r10-post-audit-v1",
        "classification":classification,
        "next_action":next_action,
        "core_search_pass":core_pass,
        "full_tree_pass":full_tree_pass,
        "checks":checks,
        "notes":notes,
        "frozen_start_visits_by_root":frozen_start,
        "input_root_visit_counts":input_counts,
        "output_root_visit_counts":output_counts,
        "input_exact_by_root":input_exact,
        "visit_delta_by_root":visit_delta,
        "pre_native_terminal_backup_count":pre_native,
        "pre_terminal_event_count":pre_events,
        "preserved_native_terminal_backup_count":preserved_native,
        "preserved_terminal_event_count":preserved_events,
        "source_snapshots_unchanged":source_unchanged,
        "wrapper_stdout":{"pass_line":pass_line,"payload":stdout},
        "continuation":{
            "path":None if cache_path is None else str(cache_path),
            "sha256":artifact_sha,
            "document":continuation,
        },
        "artifact_references":refs,
        "tree_results":tree_results,
        "tree_candidates":tree_candidates,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)
PY_POST

"$PYTHON" - "$POSTAUDIT" "$EXPECTED_COMMAND_SHA" "$GUARD" "$RUN_LOG" \
  >"$SUMMARY" <<'PY_SUMMARY'
import json,sys
d=json.load(open(sys.argv[1]))
command_sha=sys.argv[2]
guard=sys.argv[3]
run_log=sys.argv[4]

print("CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R10_"+d["classification"])
print("AUDIT_MODE=EXACTLY_ONCE_VISIT_AUTHORITY_GPU3_CANARY_AND_CONTINUATION_AUDIT")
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

c=d["continuation"]["document"]
p=d["wrapper_stdout"]["payload"]
def field(key):
    return c.get(key,p.get(key))

print("CONTINUATION_SHA256="+str(d["continuation"]["sha256"]))
print("CONTINUATION_PATH="+str(d["continuation"]["path"]))
print("WAVE_RESULT_FINGERPRINT="+str(field("wave_result_fingerprint")))
print("FRESH_TERMINAL_REQUEST_COUNT="+str(field("fresh_terminal_request_count")))
print("PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT="+str(d["preserved_native_terminal_backup_count"]))
print("PRESERVED_TERMINAL_EVENT_COUNT="+str(d["preserved_terminal_event_count"]))

for root,start in sorted(d["frozen_start_visits_by_root"].items()):
    before=None if not isinstance(d["input_root_visit_counts"],dict) else d["input_root_visit_counts"].get(root)
    after=None if not isinstance(d["output_root_visit_counts"],dict) else d["output_root_visit_counts"].get(root)
    delta=d["visit_delta_by_root"].get(root)
    tree=d["tree_results"].get(root)
    print(
        "ROOT_CANARY "
        f"root_id={root} frozen_start={start} "
        f"input={before} output={after} delta={delta} "
        f"children={None if tree is None else tree.get('children')} "
        f"tree_visits={None if tree is None else tree.get('visits')} "
        f"wave={None if tree is None else tree.get('wave_index')} "
        f"path={None if tree is None else tree.get('path')}"
    )

for note in d["notes"]:
    print("POST_AUDIT_NOTE="+str(note).replace("\n"," ")[:4000])

print("NEXT="+d["next_action"])
if d["full_tree_pass"]:
    print("VISIT_AUTHORITY_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_STATUS=PASS_FULL")
elif d["core_search_pass"]:
    print("VISIT_AUTHORITY_GPU3_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_STATUS=PASS_CORE_TREE_DECODE_REQUIRED")
else:
    print("VISIT_AUTHORITY_GPU3_CANARY_PASSED=false")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R10_STATUS=PASS_EXECUTED_POST_AUDIT_REQUIRED")

print("RUN_LOG="+run_log)
PY_SUMMARY

cat "$SUMMARY"
echo "PRESTATE=$PRESTATE"
echo "POSTAUDIT=$POSTAUDIT"
echo "REPORT_DIR=$OUT"
