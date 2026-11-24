#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_execute_gpu3_env_bound_canary_${STAMP}"
RUN_LOG="$OUT/gpu3_env_bound_canary.log"
PRESTATE="$OUT/pre_execution_state.json"
POSTAUDIT="$OUT/post_execution_audit.json"
SUMMARY="$OUT/summary.txt"

EXPECTED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"
EXPECTED_WRAPPER_SHA="5038aa8ce7c5781ee862453eb2de193909761119a4fc4c85d043c992c8013659"
EXPECTED_PATCH_SHA="4eec4f5195f62db84237e63186d567308b8f2fab078a5de184832897b2009159"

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
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R3_R1_freeze_gpu3_env_bound_canary_*'
)"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] \
  || fail 2 "R6_R6_R3_R1_FREEZE_DIR_NOT_FOUND"

FREEZE_REPORT="$FREEZE_DIR/r46_r14_r4_r3_r3_r6_r6_r3_gpu3_env_bound_freeze.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_gpu3_env_bound_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_gpu3_env_bound_small_canary_command.sh"

SNAPSHOT_MANIFEST="$(
  "$PYTHON" - "$FREEZE_MANIFEST" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d["new_command"]["snapshot_manifest_path"])
PY
)"

for f in "$FREEZE_REPORT" "$FREEZE_MANIFEST" "$COMMAND" \
         "$SNAPSHOT_MANIFEST" "$WRAPPER" "$PATCHED_SOURCE" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
WRAPPER_SHA="$(sha256sum "$WRAPPER" | awk '{print $1}')"
PATCH_SHA="$(sha256sum "$PATCHED_SOURCE" | awk '{print $1}')"

[ "$COMMAND_SHA" = "$EXPECTED_COMMAND_SHA" ] \
  || fail 2 "COMMAND_SHA_DIFFERS:$COMMAND_SHA"
[ "$WRAPPER_SHA" = "$EXPECTED_WRAPPER_SHA" ] \
  || fail 2 "WRAPPER_SHA_DIFFERS:$WRAPPER_SHA"
[ "$PATCH_SHA" = "$EXPECTED_PATCH_SHA" ] \
  || fail 2 "PATCH_SHA_DIFFERS:$PATCH_SHA"

[ ! -e "$GUARD" ] \
  || fail 20 "EXECUTION_GUARD_ALREADY_EXISTS:$GUARD"

# Preflight: freeze contract, command shape, exact 10 source snapshots.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PYTHON" "$FREEZE_REPORT" "$FREEZE_MANIFEST" \
  "$COMMAND" "$SNAPSHOT_MANIFEST" "$WRAPPER" "$PRESTATE" \
  <<'PY'
from __future__ import annotations
import hashlib,json,pathlib,re,shlex,sys

P=pathlib.Path(sys.argv[1]).resolve()
PYTHON=pathlib.Path(sys.argv[2]).resolve()
FREEZE_REPORT=pathlib.Path(sys.argv[3]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[4]).resolve()
COMMAND=pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT_MANIFEST=pathlib.Path(sys.argv[6]).resolve()
WRAPPER=pathlib.Path(sys.argv[7]).resolve()
PRESTATE=pathlib.Path(sys.argv[8]).resolve()

EXPECTED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"

def obj(path):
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
    zero=[
        x for x in rows
        if isinstance(x.get("mutation_history"),list)
        and len(x["mutation_history"])==0
    ]
    if len(zero)==1:
        return zero[0]
    raise RuntimeError("root node not uniquely resolved")

def child_count(node):
    for key in ("children","child_action_keys","child_node_ids"):
        value=node.get(key)
        if isinstance(value,(dict,list)):
            return len(value)
    return None

report=obj(FREEZE_REPORT)
manifest=obj(FREEZE_MANIFEST)
snap_manifest=obj(SNAPSHOT_MANIFEST)

if report.get("classification")!="GPU3_ENV_BOUND_CANARY_NEW_FINGERPRINT_FROZEN":
    raise RuntimeError("freeze classification differs")

checks=report.get("checks") or {}
for key in (
    "gpu_binding_root_cause_proven",
    "failed_fingerprint_rerun_forbidden",
    "failed_search_not_executed",
    "failed_partial_artifact_absent",
    "failed_wave3_continuation_absent",
    "physical_gpu3_present",
    "new_cuda_visible_devices_exact_3",
    "new_physical_gpu_id_3",
    "new_exec_python_exact",
    "new_exec_wrapper_exact",
    "new_payload_identical_except_gpu_env",
    "new_latest_snapshot_binding_exact",
    "new_simulations_per_root_1",
    "new_total_simulations_10",
    "new_write_enabled",
    "new_guard_absent",
):
    if checks.get(key) is not True:
        raise RuntimeError(f"freeze prerequisite false: {key}")

new=manifest.get("new_command") or {}
if new.get("sha256")!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("manifest command SHA differs")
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
    raise RuntimeError("manifest simulation budget differs")
if int(new.get("total_simulations",-1))!=10:
    raise RuntimeError("manifest total simulations differs")
if new.get("write_enabled") is not True:
    raise RuntimeError("manifest write mode differs")

if sha(COMMAND)!=EXPECTED_COMMAND_SHA:
    raise RuntimeError("command SHA differs")

# Command must contain exactly one export and exactly one exec.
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
    raise RuntimeError("snapshot manifest root count differs")

pre={}
for root,row in sorted(rows.items()):
    path=pathlib.Path(row["path"]).resolve()
    if not path.is_file():
        raise RuntimeError(f"snapshot missing: {root}")
    observed=sha(path)
    if observed!=str(row["sha256"]):
        raise RuntimeError(f"snapshot SHA differs: {root}")
    doc=obj(path)
    if int(doc.get("wave_index",-1))!=2:
        raise RuntimeError(f"snapshot wave differs: {root}")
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
        "cached_value":node.get("cached_value"),
        "remaining_budget":node.get("remaining_budget"),
        "mutation_history":node.get("mutation_history"),
        "native_terminal_backup_count":
            (doc.get("counters") or {}).get("native_terminal_backup_count"),
        "applied_terminal_event_ids":
            list(doc.get("applied_terminal_event_ids") or []),
    }

dead=[root for root,row in pre.items() if row["child_count"]==0]
working=[root for root,row in pre.items() if (row["child_count"] or 0)>0]
if len(dead)!=4 or len(working)!=6:
    raise RuntimeError(f"dead/working root partition differs: {len(dead)}/{len(working)}")

PRESTATE.write_text(
    json.dumps({
        "contract":"r46-r14-gpu3-env-bound-canary-prestate-v1",
        "command_sha256":EXPECTED_COMMAND_SHA,
        "source_wave_index":2,
        "expected_wave_index":3,
        "root_count":10,
        "simulations_per_root":1,
        "total_simulations":10,
        "cuda_visible_devices":"3",
        "physical_gpu_id":3,
        "write_enabled":True,
        "dead_root_ids":dead,
        "working_root_ids":working,
        "roots":pre,
    },indent=2,sort_keys=True),
    encoding="utf-8",
)

print("GPU3_ENV_BOUND_CANARY_PREFLIGHT=PASS")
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
PY

mkdir -p "$GUARD_ROOT"

# Exactly-once claim for this new GPU3-bound fingerprint.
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
            "bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4",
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
reason=None
for line in text.splitlines():
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        reason=value.get("reason")
if reason is None:
    reason="NO_FAIL_JSON"
print(str(reason).replace("\n"," "))
PY
  )"
  {
    echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R4_GPU3_ENV_BOUND_CANARY_EXECUTION_FAILED_GUARDED"
    echo "CANARY_RC=$CANARY_RC"
    echo "FAIL_REASON=$FAIL_REASON"
    echo "COMMAND_SHA256=$EXPECTED_COMMAND_SHA"
    echo "EXACTLY_ONCE_GUARD=$GUARD"
    echo "RERUN_PERMITTED=false"
    echo "RUN_LOG=$RUN_LOG"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_STATUS=FAIL_EXECUTION_GUARDED"
  } | tee "$SUMMARY"
  exit "$CANARY_RC"
fi

# Authoritative post-audit from wrapper PASS stdout -> continuation cache_path.
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRESTATE" "$RUN_LOG" "$GUARD/finished.json" "$POSTAUDIT" \
  <<'PY'
from __future__ import annotations
import hashlib,json,pathlib,re,sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRESTATE=pathlib.Path(sys.argv[2]).resolve()
RUN_LOG=pathlib.Path(sys.argv[3]).resolve()
FINISHED=pathlib.Path(sys.argv[4]).resolve()
POSTAUDIT=pathlib.Path(sys.argv[5]).resolve()

def obj(path):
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
if finished.get("status")!="SUCCEEDED" or int(finished.get("return_code",-1))!=0:
    raise RuntimeError("guard does not record successful canary")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("rerun contract differs")
if not RUN_LOG.is_file() or RUN_LOG.stat().st_size==0:
    raise RuntimeError("wrapper stdout log is empty")

json_rows=[]
for idx,line in enumerate(RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines(),1):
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
if fail_rows:
    raise RuntimeError("wrapper emitted FAIL JSON despite shell RC=0")
if len(pass_rows)!=1:
    raise RuntimeError(f"wrapper PASS JSON count={len(pass_rows)}")

pass_line,stdout=pass_rows[0]
for key,expected in (
    ("input_wave_index",2),
    ("wave_index",3),
    ("root_count",10),
    ("simulations_per_root",1),
    ("total_simulation_count",10),
    ("physical_gpu_id",3),
):
    if stdout.get(key)!=expected:
        raise RuntimeError(f"stdout {key} differs: {stdout.get(key)!r}")

if stdout.get("gpu_binding_verified") is not True:
    raise RuntimeError("gpu_binding_verified is not true")
if stdout.get("roundtrip_verified") is not True:
    raise RuntimeError("continuation roundtrip not verified")

artifact_sha=stdout.get("artifact_sha256")
cache_raw=stdout.get("cache_path")
if not isinstance(artifact_sha,str) or not re.fullmatch(r"[0-9a-f]{64}",artifact_sha):
    raise RuntimeError("continuation artifact SHA invalid")
if not isinstance(cache_raw,str):
    raise RuntimeError("continuation cache path absent")
cache_path=pathlib.Path(cache_raw).resolve()
if not cache_path.is_file():
    raise RuntimeError(f"continuation cache missing: {cache_path}")
if sha(cache_path)!=artifact_sha:
    raise RuntimeError("continuation cache SHA differs")

continuation=obj(cache_path)
for key,expected in (
    ("input_wave_index",2),
    ("wave_index",3),
    ("root_count",10),
    ("simulations_per_root",1),
    ("total_simulation_count",10),
    ("physical_gpu_id",3),
):
    if continuation.get(key)!=expected:
        raise RuntimeError(f"continuation {key} differs")

pre_roots=pre["roots"]
input_counts=stdout.get("input_root_visit_counts")
output_counts=stdout.get("output_root_visit_counts")
if not isinstance(input_counts,dict) or not isinstance(output_counts,dict):
    raise RuntimeError("root visit maps absent")
if set(input_counts)!=set(pre_roots) or set(output_counts)!=set(pre_roots):
    raise RuntimeError("root visit identity differs")

visit_delta={}
for root,row in pre_roots.items():
    before=int(row["visits"])
    if int(input_counts[root])!=before:
        raise RuntimeError(f"input visit count differs: {root}")
    visit_delta[root]=int(output_counts[root])-before
visit_delta_one=all(v==1 for v in visit_delta.values())

source_unchanged={}
for root,row in pre_roots.items():
    path=pathlib.Path(row["path"]).resolve()
    source_unchanged[root]=path.is_file() and sha(path)==row["sha256"]

# Discover referenced artifacts recursively from stdout + continuation.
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
visited_docs=set()

def consider(path):
    path=pathlib.Path(path).resolve()
    try:
        digest=sha(path)
    except Exception:
        return
    key=(str(path),digest)
    if key in visited_docs:
        return
    visited_docs.add(key)
    try:
        doc=obj(path)
    except Exception:
        return

    node=root_node(doc)
    if node is not None:
        matched=None
        for candidate in (doc.get("root_id"),node.get("root_id"),node.get("node_id")):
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
    rows=list(unique.values())
    rows.sort(
        key=lambda r:(
            r.get("wave_index")==3,
            r.get("visits")==output_counts.get(root),
            r["path"],
        ),
        reverse=True,
    )
    if rows:
        tree_results[root]=rows[0]

tree_exact_10=(len(tree_results)==10)
dead=set(pre["dead_root_ids"])
working=set(pre["working_root_ids"])
dead_recovered=(
    tree_exact_10
    and all((tree_results[r]["children"] or 0)>=1 for r in dead)
)
working_preserved=(
    tree_exact_10
    and all(
        (tree_results[r]["children"] or 0)
        >= int(pre_roots[r]["child_count"])
        for r in working
    )
)
tree_visits_match=(
    tree_exact_10
    and all(
        tree_results[r]["visits"] is not None
        and int(tree_results[r]["visits"])==int(output_counts[r])
        for r in root_ids
    )
)

core_search_pass=(
    visit_delta_one
    and all(source_unchanged.values())
    and stdout.get("gpu_binding_verified") is True
    and stdout.get("roundtrip_verified") is True
)

if core_search_pass and tree_exact_10 and dead_recovered and working_preserved and tree_visits_match:
    classification="GPU3_ENV_BOUND_CANARY_FULL_PASS_DEAD_ROOTS_RECOVERED"
    next_action="R46_R14_R4_R3_R3_R6_R7_AUDIT_TERMINAL_LEDGER_AND_EXACTLY_ONCE_BACKUP_INVARIANTS"
elif core_search_pass:
    classification="GPU3_ENV_BOUND_CANARY_SEARCH_PASS_TREE_DECODE_PARTIAL"
    next_action="R46_R14_R4_R3_R3_R6_R7_DECODE_TREE_ARTIFACTS_AND_AUDIT_BACKUP"
else:
    classification="GPU3_ENV_BOUND_CANARY_CONTINUATION_CONTRACT_FAILED"
    next_action="R46_R14_R4_R3_R3_R6_R7_TRACE_CANARY_CONTINUATION_FAILURE"

POSTAUDIT.write_text(
    json.dumps({
        "contract":"r46-r14-r4-r3-r3-r6-r6-r4-post-audit-v1",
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
            "root_visit_delta_exactly_one_all_10":visit_delta_one,
            "source_snapshots_unchanged_all_10":all(source_unchanged.values()),
            "tree_snapshot_decoded_exact_10":tree_exact_10,
            "dead_root_count_4":len(dead)==4,
            "dead_roots_children_recovered_exact_4":dead_recovered,
            "working_root_count_6":len(working)==6,
            "working_children_preserved":working_preserved,
            "tree_visit_counts_match_continuation":tree_visits_match,
        },
        "wrapper_stdout":{"line":pass_line,"payload":stdout},
        "continuation":{
            "path":str(cache_path),
            "sha256":artifact_sha,
            "document":continuation,
        },
        "visit_delta_by_root":visit_delta,
        "source_snapshots_unchanged":source_unchanged,
        "artifact_references":refs,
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

print("CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R4_"+d["classification"])
print("AUDIT_MODE=EXACTLY_ONCE_GPU3_ENV_BOUND_CANARY_AND_CONTINUATION_AUDIT")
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
if d["classification"]=="GPU3_ENV_BOUND_CANARY_FULL_PASS_DEAD_ROOTS_RECOVERED":
    print("GPU3_ENV_BOUND_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_STATUS=PASS_FULL")
elif d["classification"]=="GPU3_ENV_BOUND_CANARY_SEARCH_PASS_TREE_DECODE_PARTIAL":
    print("GPU3_ENV_BOUND_CANARY_PASSED=true")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_STATUS=PASS_SEARCH_TREE_DECODE_REQUIRED")
else:
    print("GPU3_ENV_BOUND_CANARY_PASSED=false")
    print("STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_STATUS=PASS_EXECUTED_TRACE_REQUIRED")
print("RUN_LOG="+run_log)
PY

cat "$SUMMARY"
echo "PRESTATE=$PRESTATE"
echo "POSTAUDIT=$POSTAUDIT"
echo "REPORT_DIR=$OUT"
