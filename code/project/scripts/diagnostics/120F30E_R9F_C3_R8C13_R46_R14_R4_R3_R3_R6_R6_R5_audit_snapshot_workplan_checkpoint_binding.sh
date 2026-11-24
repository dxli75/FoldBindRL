#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R5"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_snapshot_workplan_checkpoint_binding_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r6_r5_binding_audit.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r6_r5_details.txt"

FAILED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"
FAILED_GUARD="$PROJECT/outputs/diagnostics/r46_r14_execution_guards/$FAILED_COMMAND_SHA"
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
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R4_execute_gpu3_env_bound_canary_*'
)"
FREEZE_DIR="$(
  latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R6_R3_R1_freeze_gpu3_env_bound_canary_*'
)"
[ -n "${CANARY_DIR:-}" ] && [ -d "$CANARY_DIR" ] || fail 2 "R6_R6_R4_CANARY_DIR_NOT_FOUND"
[ -n "${FREEZE_DIR:-}" ] && [ -d "$FREEZE_DIR" ] || fail 2 "R6_R6_R3_R1_FREEZE_DIR_NOT_FOUND"

RUN_LOG="$CANARY_DIR/gpu3_env_bound_canary.log"
PRESTATE="$CANARY_DIR/pre_execution_state.json"
STARTED="$FAILED_GUARD/started.json"
FINISHED="$FAILED_GUARD/finished.json"
FREEZE_MANIFEST="$FREEZE_DIR/r46_r14_gpu3_env_bound_canary_manifest.json"
COMMAND="$FREEZE_DIR/r46_r14_gpu3_env_bound_small_canary_command.sh"

for f in "$RUN_LOG" "$PRESTATE" "$STARTED" "$FINISHED" \
         "$FREEZE_MANIFEST" "$COMMAND" "$WRAPPER" "$FORMAL_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_NONEMPTY_INPUT_NOT_FOUND:$f"
done

OBSERVED_COMMAND_SHA="$(sha256sum "$COMMAND" | awk '{print $1}')"
[ "$OBSERVED_COMMAND_SHA" = "$FAILED_COMMAND_SHA" ] \
  || fail 2 "FAILED_COMMAND_SHA_DIFFERS:$OBSERVED_COMMAND_SHA"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$RUN_LOG" "$PRESTATE" "$STARTED" "$FINISHED" \
  "$FREEZE_MANIFEST" "$COMMAND" "$WRAPPER" "$FORMAL_RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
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
RUN_LOG=pathlib.Path(sys.argv[2]).resolve()
PRESTATE=pathlib.Path(sys.argv[3]).resolve()
STARTED=pathlib.Path(sys.argv[4]).resolve()
FINISHED=pathlib.Path(sys.argv[5]).resolve()
FREEZE_MANIFEST=pathlib.Path(sys.argv[6]).resolve()
COMMAND=pathlib.Path(sys.argv[7]).resolve()
WRAPPER=pathlib.Path(sys.argv[8]).resolve()
FORMAL_RUNNER=pathlib.Path(sys.argv[9]).resolve()

FAILED_COMMAND_SHA="bf0008913d80ad7419d20b55ec9fdeaff780d5b7abd8ba3032f3c2e15cb294a4"
FAIL_REASON="tree snapshot workplan/checkpoint binding differs"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def parse_shell(path:pathlib.Path):
    raw=path.read_text(encoding="utf-8",errors="ignore")
    joined=re.sub(r"\\[ \t]*\n"," ",raw)
    statements=[]
    for line in joined.splitlines():
        stripped=line.strip()
        if not stripped or stripped.startswith("#") or stripped.startswith("#!"):
            continue
        statements.append(shlex.split(stripped,comments=True,posix=True))
    return raw,statements

def parse_options(tokens:list[str],start:int):
    out={}
    i=start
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

def iter_python_sources():
    seen=set()
    for root in (P/"src"/"foldbindrl",P/"scripts"):
        if not root.is_dir():
            continue
        for path in root.rglob("*.py"):
            path=path.resolve()
            if path in seen:
                continue
            seen.add(path)
            yield path

def exact_reason_sites():
    rows=[]
    for path in iter_python_sources():
        try:
            source=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if FAIL_REASON not in source:
            continue
        try:
            tree=ast.parse(source)
        except Exception:
            continue
        parent={}
        for p in ast.walk(tree):
            for child in ast.iter_child_nodes(p):
                parent[child]=p

        def seg(node):
            try:
                return ast.get_source_segment(source,node) or ast.unparse(node)
            except Exception:
                return ""

        lines=source.splitlines()
        for node in ast.walk(tree):
            if not (
                isinstance(node,ast.Constant)
                and isinstance(node.value,str)
                and node.value==FAIL_REASON
            ):
                continue
            cur=node
            fn=None
            cls=None
            conditions=[]
            while cur in parent:
                cur=parent[cur]
                if isinstance(cur,ast.If):
                    conditions.append({"line":cur.lineno,"test":seg(cur.test)})
                if fn is None and isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    fn=cur
                if cls is None and isinstance(cur,ast.ClassDef):
                    cls=cur

            statement=node
            while statement in parent and not isinstance(
                parent[statement],(ast.Raise,ast.Return,ast.Expr,ast.Assign,ast.AnnAssign)
            ):
                statement=parent[statement]
            if statement in parent:
                statement=parent[statement]
            line=getattr(statement,"lineno",node.lineno)
            end=getattr(statement,"end_lineno",node.lineno)
            rows.append({
                "path":str(path),
                "sha256":sha(path),
                "line":line,
                "function":None if fn is None else fn.name,
                "class":None if cls is None else cls.name,
                "statement":seg(statement),
                "conditions":conditions,
                "excerpt":"\n".join(
                    f"{i}:{lines[i-1]}"
                    for i in range(max(1,line-14),min(len(lines),end+18)+1)
                ),
            })
    return rows

def source_binding_trace(path:pathlib.Path):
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

    rows=[]
    for node in ast.walk(tree):
        text=""
        kind=None
        if isinstance(node,(ast.Assign,ast.AnnAssign)):
            text=seg(node); kind="ASSIGN"
        elif isinstance(node,ast.If):
            text=seg(node.test); kind="IF"
        elif isinstance(node,ast.Call):
            text=seg(node); kind="CALL"
        if not text:
            continue
        low=text.lower()
        if any(token in low for token in (
            "expected_restore_workplan_sha256",
            "search_workplan_sha256",
            "checkpoint_sha256",
            "restore_tree",
            "post-backup snapshot binding differs",
            "_r46_snapshot_docs_by_root",
            "historical_root_ids",
        )):
            rows.append({
                "line":node.lineno,
                "function":fn_of(node),
                "kind":kind,
                "text":text[:16000],
            })
    rows.sort(key=lambda r:(r["line"],r["kind"],r["text"]))
    return {
        "path":str(path),
        "sha256":sha(path),
        "rows":rows,
    }

def task_rows(document:dict):
    for key in ("tasks","roots","records","items"):
        value=document.get(key)
        if isinstance(value,list) and value and all(isinstance(x,dict) for x in value):
            if any("root_id" in x for x in value):
                return value
    candidates=[]
    def walk(value):
        if isinstance(value,dict):
            if "root_id" in value:
                candidates.append(value)
            for child in value.values():
                if isinstance(child,(dict,list)):
                    walk(child)
        elif isinstance(value,list):
            for child in value:
                if isinstance(child,(dict,list)):
                    walk(child)
    walk(document)
    return candidates

def roots_from_backup_commit(document:dict):
    roots=set()
    for key in ("output_tree_snapshots","backed_roots","roots","records"):
        value=document.get(key)
        if isinstance(value,list):
            for row in value:
                if isinstance(row,dict) and row.get("root_id") is not None:
                    roots.add(str(row["root_id"]))
    return roots

started=obj(STARTED)
finished=obj(FINISHED)
pre=obj(PRESTATE)
freeze=obj(FREEZE_MANIFEST)

if sha(COMMAND)!=FAILED_COMMAND_SHA:
    raise RuntimeError("failed command SHA differs")
if finished.get("status")!="FAILED" or int(finished.get("return_code",-1))!=1:
    raise RuntimeError("failed guard state differs")
if finished.get("rerun_permitted") is not False:
    raise RuntimeError("failed fingerprint rerun contract differs")
if int(pre.get("root_count",-1))!=10:
    raise RuntimeError("prestate root count differs")

# Exact FAIL JSON.
fail_payloads=[]
for line in RUN_LOG.read_text(encoding="utf-8",errors="ignore").splitlines():
    try:
        value=json.loads(line.strip())
    except Exception:
        continue
    if isinstance(value,dict) and value.get("status")=="FAIL":
        fail_payloads.append(value)
if len(fail_payloads)!=1 or fail_payloads[0].get("reason")!=FAIL_REASON:
    raise RuntimeError("exact wrapper binding FAIL JSON differs")

raw,statements=parse_shell(COMMAND)
exec_rows=[row for row in statements if row and row[0]=="exec"]
if len(exec_rows)!=1:
    raise RuntimeError("exec statement count differs")
tokens=exec_rows[0]
options=parse_options(tokens,3)

search_workplan_path=pathlib.Path(options["--search-workplan"]).resolve()
historical_workplan_path=pathlib.Path(options["--historical-task-workplan"]).resolve()
backup_commit_path=pathlib.Path(options["--backup-commit"]).resolve()
historical_backup_path=pathlib.Path(options["--historical-backup-commit"]).resolve()
snapshot_manifest_path=pathlib.Path(options["--latest-snapshot-manifest"]).resolve()

for path in (
    search_workplan_path,historical_workplan_path,
    backup_commit_path,historical_backup_path,snapshot_manifest_path,
):
    if not path.is_file():
        raise RuntimeError(f"command-bound artifact missing: {path}")

primary_workplan_sha=search_workplan_path.stem
historical_workplan_sha=historical_workplan_path.stem
primary_backup=obj(backup_commit_path)
historical_backup=obj(historical_backup_path)
snapshot_manifest=obj(snapshot_manifest_path)

primary_task_root_ids={
    str(row["root_id"])
    for row in task_rows(obj(search_workplan_path))
    if row.get("root_id") is not None
}
historical_task_root_ids={
    str(row["root_id"])
    for row in task_rows(obj(historical_workplan_path))
    if row.get("root_id") is not None
}
historical_backed_roots=roots_from_backup_commit(historical_backup)

# The actual historical authority set in this continuation is the set of current
# roots absent from primary task authority but resolved by historical authority.
pre_root_ids=set(pre["roots"])
authority_historical=sorted(
    (pre_root_ids-primary_task_root_ids) & historical_task_root_ids
)
if not authority_historical:
    # Fallback to the known historical backed-root intersection if primary
    # workplan includes all roots in a newer schema.
    authority_historical=sorted(pre_root_ids & historical_backed_roots)
authority_historical=set(authority_historical)
authority_primary=pre_root_ids-authority_historical

manifest_rows=snapshot_manifest.get("root_snapshots")
if not isinstance(manifest_rows,dict) or set(manifest_rows)!=pre_root_ids:
    raise RuntimeError("latest snapshot manifest root inventory differs")

root_bindings={}
for root in sorted(pre_root_ids):
    row=manifest_rows[root]
    path=pathlib.Path(row["path"]).resolve()
    document=obj(path)
    snap_workplan=str(document.get("search_workplan_sha256"))
    snap_checkpoint=str(document.get("checkpoint_sha256"))

    expected_from_task_authority=(
        historical_workplan_sha
        if root in authority_historical
        else primary_workplan_sha
    )
    expected_from_snapshot=snap_workplan

    root_bindings[root]={
        "authority":"HISTORICAL" if root in authority_historical else "PRIMARY",
        "snapshot_path":str(path),
        "snapshot_sha256":sha(path),
        "snapshot_search_workplan_sha256":snap_workplan,
        "snapshot_checkpoint_sha256":snap_checkpoint,
        "expected_from_task_authority_search_workplan_sha256":
            expected_from_task_authority,
        "expected_from_latest_snapshot_search_workplan_sha256":
            expected_from_snapshot,
        "task_authority_matches_snapshot_workplan":
            expected_from_task_authority==snap_workplan,
        "manifest_wave_index":int(row["wave_index"]),
    }

checkpoint_values=sorted(set(
    row["snapshot_checkpoint_sha256"] for row in root_bindings.values()
))
snapshot_workplan_values=sorted(set(
    row["snapshot_search_workplan_sha256"] for row in root_bindings.values()
))
authority_mismatches=[
    root for root,row in root_bindings.items()
    if not row["task_authority_matches_snapshot_workplan"]
]

reason_sites=exact_reason_sites()
wrapper_trace=source_binding_trace(WRAPPER)
formal_trace=source_binding_trace(FORMAL_RUNNER)

# Parse source trace for the exact expected_restore_workplan assignment form.
expected_restore_rows=[
    row for row in wrapper_trace["rows"]
    if "expected_restore_workplan_sha256" in row["text"]
]
override_rows=[
    row for row in wrapper_trace["rows"]
    if "_r46_snapshot_docs_by_root" in row["text"]
]

# Strong classification: historical roots mismatch task-authority workplan while
# their current persisted snapshots bind primary workplan.
historical_mismatch_exact=(
    len(authority_historical)==2
    and set(authority_mismatches)==authority_historical
    and all(
        root_bindings[root]["snapshot_search_workplan_sha256"]==primary_workplan_sha
        for root in authority_historical
    )
    and all(
        root_bindings[root][
            "expected_from_task_authority_search_workplan_sha256"
        ]==historical_workplan_sha
        for root in authority_historical
    )
)
all_checkpoint_same=(len(checkpoint_values)==1)

if historical_mismatch_exact and expected_restore_rows:
    classification="HISTORICAL_TASK_AUTHORITY_VS_LATEST_SNAPSHOT_WORKPLAN_BINDING_MISMATCH_PROVEN"
    next_action="R46_R14_R4_R3_R3_R6_R6_R6_PATCH_CANARY_WRAPPER_RESTORE_EXPECTED_BINDING_TO_SNAPSHOT_DOCUMENT"
elif authority_mismatches:
    classification="SNAPSHOT_WORKPLAN_BINDING_MISMATCH_PROVEN_AUTHORITY_PATTERN_NONCANONICAL"
    next_action="R46_R14_R4_R3_R3_R6_R6_R6_TRACE_PER_ROOT_EXPECTED_BINDING_BRANCH"
elif not all_checkpoint_same:
    classification="LATEST_SNAPSHOT_CHECKPOINT_BINDING_INCONSISTENT"
    next_action="R46_R14_R4_R3_R3_R6_R6_R6_RESOLVE_CHECKPOINT_BINDING_SPLIT"
else:
    classification="BINDING_FAILURE_SOURCE_FOUND_BUT_PER_ROOT_MISMATCH_NOT_REPRODUCED"
    next_action="R46_R14_R4_R3_R3_R6_R6_R6_TRACE_EXACT_BINDING_GUARD_INPUTS"

report={
    "contract":"r46-r14-r4-r3-r3-r6-r6-r5-snapshot-binding-audit-v1",
    "audit_mode":"READ_ONLY_PER_ROOT_SNAPSHOT_WORKPLAN_CHECKPOINT_BINDING_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "checks":{
        "failed_fingerprint_rc_1":True,
        "rerun_forbidden":True,
        "exact_fail_reason_confirmed":True,
        "latest_snapshot_manifest_root_count_10":len(manifest_rows)==10,
        "historical_authority_root_count_2":len(authority_historical)==2,
        "primary_authority_root_count_8":len(authority_primary)==8,
        "latest_snapshot_workplan_single_value":
            len(snapshot_workplan_values)==1,
        "latest_snapshots_bind_primary_workplan":
            snapshot_workplan_values==[primary_workplan_sha],
        "latest_snapshot_checkpoint_single_value":all_checkpoint_same,
        "historical_roots_task_authority_workplan_mismatch_exact":
            historical_mismatch_exact,
        "binding_error_source_site_found":bool(reason_sites),
        "wrapper_expected_restore_binding_rows_found":
            bool(expected_restore_rows),
        "wrapper_latest_snapshot_override_rows_found":
            bool(override_rows),
        "cuda_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
    },
    "primary_workplan":{
        "path":str(search_workplan_path),
        "sha256":primary_workplan_sha,
    },
    "historical_workplan":{
        "path":str(historical_workplan_path),
        "sha256":historical_workplan_sha,
    },
    "snapshot_workplan_values":snapshot_workplan_values,
    "snapshot_checkpoint_values":checkpoint_values,
    "authority_historical_root_ids":sorted(authority_historical),
    "authority_primary_root_ids":sorted(authority_primary),
    "authority_mismatch_root_ids":authority_mismatches,
    "root_bindings":root_bindings,
    "exact_error_source_sites":reason_sites,
    "wrapper_binding_trace":wrapper_trace,
    "formal_runner_binding_trace":formal_trace,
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

print("PRIMARY_WORKPLAN_SHA256="+d["primary_workplan"]["sha256"])
print("HISTORICAL_WORKPLAN_SHA256="+d["historical_workplan"]["sha256"])
print("SNAPSHOT_WORKPLAN_VALUES="+json.dumps(d["snapshot_workplan_values"]))
print("SNAPSHOT_CHECKPOINT_VALUES="+json.dumps(d["snapshot_checkpoint_values"]))
print("HISTORICAL_AUTHORITY_ROOTS="+json.dumps(d["authority_historical_root_ids"]))
print("AUTHORITY_MISMATCH_ROOTS="+json.dumps(d["authority_mismatch_root_ids"]))
print("ERROR_SOURCE_SITE_COUNT="+str(len(d["exact_error_source_sites"])))
print("WRAPPER_BINDING_TRACE_COUNT="+str(len(d["wrapper_binding_trace"]["rows"])))

for root,row in sorted(d["root_bindings"].items()):
    print(
        "ROOT_BINDING "
        f"root_id={root} authority={row['authority']} "
        f"snapshot_workplan={row['snapshot_search_workplan_sha256']} "
        f"authority_expected={row['expected_from_task_authority_search_workplan_sha256']} "
        f"checkpoint={row['snapshot_checkpoint_sha256']} "
        f"matches={str(bool(row['task_authority_matches_snapshot_workplan'])).lower()} "
        f"wave={row['manifest_wave_index']}"
    )

for row in d["exact_error_source_sites"][:20]:
    print(
        "BINDING_ERROR_SOURCE "
        f"path={row['path']} line={row['line']} "
        f"class={row['class']} function={row['function']} "
        f"statement={row['statement'].replace(chr(10),' ')[:6000]}"
    )
    for cond in row["conditions"]:
        print(
            "BINDING_ERROR_CONDITION "
            f"path={row['path']} line={cond['line']} "
            f"test={cond['test'].replace(chr(10),' ')[:6000]}"
        )

for row in d["wrapper_binding_trace"]["rows"]:
    print(
        "WRAPPER_BINDING "
        f"line={row['line']} function={row['function']} kind={row['kind']} "
        f"text={row['text'].replace(chr(10),' ')[:6000]}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R6_R5_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
  echo "AUDIT_MODE=READ_ONLY_PER_ROOT_SNAPSHOT_WORKPLAN_CHECKPOINT_BINDING_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "FORMAL_RUNNER_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "FAILED_FINGERPRINT_ALREADY_CLAIMED=true"
  echo "FAILED_FINGERPRINT_RERUN_PERMITTED=false"

  grep -E \
'^(NEXT_ACTION|CHECK |PRIMARY_WORKPLAN_SHA256|HISTORICAL_WORKPLAN_SHA256|SNAPSHOT_WORKPLAN_VALUES|SNAPSHOT_CHECKPOINT_VALUES|HISTORICAL_AUTHORITY_ROOTS|AUTHORITY_MISMATCH_ROOTS|ERROR_SOURCE_SITE_COUNT|WRAPPER_BINDING_TRACE_COUNT|ROOT_BINDING |BINDING_ERROR_SOURCE |BINDING_ERROR_CONDITION |WRAPPER_BINDING )' \
    "$DETAILS" || true

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
