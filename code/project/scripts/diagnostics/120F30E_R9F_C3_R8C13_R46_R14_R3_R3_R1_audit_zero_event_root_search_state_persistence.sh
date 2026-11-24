#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_all_root_persistence_contract_${STAMP}"
REPORT="$OUT/r46_r14_r3_r3_r1_persistence_audit.json"
DETAILS="$OUT/r46_r14_r3_r3_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_EXEC="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RECON="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_reconcile_real_output_snapshot_schema_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RECON:-}" ] && [ -d "$LATEST_RECON" ] \
  || fail 2 "R46_R14_R3_R3_RUN_DIR_NOT_FOUND"

PRE="$LATEST_EXEC/preflight.json"
POST="$LATEST_EXEC/post_execution_audit.json"
RECON="$LATEST_RECON/r46_r14_r3_r3_reconciliation.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$PRE" "$POST" "$RECON" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$PRE" "$POST" "$RECON" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
PRE=pathlib.Path(sys.argv[2]).resolve()
POST=pathlib.Path(sys.argv[3]).resolve()
RECON=pathlib.Path(sys.argv[4]).resolve()
RUNNER=pathlib.Path(sys.argv[5]).resolve()

SNAPSHOT_CONTRACT="packing-puct-tree-snapshot-v1"

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for value in x.values():
            yield from walk(value)
    elif isinstance(x,list):
        for value in x:
            yield from walk(value)

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def call_name(call):
    f=call.func
    if isinstance(f,ast.Name):
        return f.id
    if isinstance(f,ast.Attribute):
        parts=[]
        cur=f
        while isinstance(cur,ast.Attribute):
            parts.append(cur.attr)
            cur=cur.value
        if isinstance(cur,ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def project_module_path(module_name):
    base=P/"src"/pathlib.Path(*module_name.split("."))
    py=base.with_suffix(".py")
    init=base/"__init__.py"
    if py.exists():
        return py.resolve()
    if init.exists():
        return init.resolve()
    return None

def snapshot_root(document):
    value=document.get("root_id")
    return None if value is None else str(value)

def event_ids(document):
    value=document.get("applied_terminal_event_ids")
    if not isinstance(value,list):
        return set()
    return {str(x) for x in value}

def numeric_visit_evidence(document):
    # Diagnostic only. We do not assume any one serialized visit key.
    rows=[]
    visit_re=re.compile(r"(visit|count|value_sum|q_value|node_n)",re.I)
    def rec(value,path):
        if isinstance(value,dict):
            for key,child in value.items():
                new_path=f"{path}.{key}" if path else str(key)
                if (
                    isinstance(child,(int,float))
                    and not isinstance(child,bool)
                    and visit_re.search(str(key))
                ):
                    rows.append({
                        "path":new_path,
                        "key":str(key),
                        "value":child,
                    })
                rec(child,new_path)
        elif isinstance(value,list):
            for idx,child in enumerate(value):
                rec(child,f"{path}[{idx}]")
    rec(document,"")
    return rows

pre=obj(PRE)
post=obj(POST)
recon=obj(RECON)

core_checks=post.get("checks") or {}
required_core=(
    "runner_rc_zero",
    "total_simulations_320",
    "root_count_10",
    "visit_maps_cover_10",
    "every_root_visit_delta_32",
    "preserved_terminal_events_7",
    "preserved_native_backups_7",
    "candidate_ledger_reset_false",
    "candidate_ledger_before_7",
    "same_run_q_visit_reuse_verified",
    "fresh_candidate_exclusion_verified",
    "model_checkpoint_unchanged",
    "physical_gpu_3",
    "gpu_binding_verified",
)
for key in required_core:
    if core_checks.get(key) is not True:
        raise RuntimeError(f"real execution core check is not true: {key}")

details=post.get("details") or {}
result_path=pathlib.Path(details["continuation_result_path"]).resolve()
result=obj(result_path)
if sha(result_path)!=result_path.stem:
    raise RuntimeError("continuation result is not content-addressed")

if int(details.get("fresh_terminal_request_count",-1))!=0:
    raise RuntimeError("this audit expects zero fresh terminal requests")
if str(result.get("next_stage"))!="SEARCH_SATURATION_REVIEW":
    raise RuntimeError(
        "result next_stage differs: "+str(result.get("next_stage"))
    )
if str(result.get("terminal_yield_status"))!="NO_FRESH_TERMINAL_EVENTS":
    raise RuntimeError(
        "terminal_yield_status differs: "
        +str(result.get("terminal_yield_status"))
    )

input_snapshots=pre["input_snapshots"]
input_roots=set(input_snapshots)
if len(input_roots)!=10:
    raise RuntimeError(f"input root count={len(input_roots)}")

input_events={
    root:set(row["applied_terminal_event_ids"])
    for root,row in input_snapshots.items()
}
zero_event_roots={
    root for root,events in input_events.items()
    if len(events)==0
}
nonzero_event_roots=input_roots-zero_event_roots

selected_from_recon=recon.get("selected_output_snapshots") or {}
persisted_detected_roots=set(selected_from_recon)
missing_detected_roots=input_roots-persisted_detected_roots

event_partition_pattern_exact=(
    len(zero_event_roots)==4
    and len(nonzero_event_roots)==6
    and persisted_detected_roots==nonzero_event_roots
    and missing_detected_roots==zero_event_roots
)

# ------------------------------------------------------------------
# Static trace of production write_interleaved_wave_artifacts().
# ------------------------------------------------------------------
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

writer_import=None
for node in runner_tree.body:
    if not isinstance(node,ast.ImportFrom) or not node.module:
        continue
    for alias in node.names:
        local=alias.asname or alias.name
        if local=="write_interleaved_wave_artifacts":
            writer_import=(node.module,alias.name)
            break
    if writer_import:
        break

if writer_import is None:
    raise RuntimeError("write_interleaved_wave_artifacts import not found")

writer_module_name,writer_original_name=writer_import
writer_module_path=project_module_path(writer_module_name)
if writer_module_path is None:
    raise RuntimeError(
        "writer module path not project-local: "+writer_module_name
    )

writer_source=writer_module_path.read_text(encoding="utf-8",errors="ignore")
writer_tree=ast.parse(writer_source)
writer_fn=next(
    (
        node for node in writer_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name==writer_original_name
    ),
    None,
)
if writer_fn is None:
    raise RuntimeError(
        f"writer function {writer_original_name} not found in "
        f"{writer_module_path}"
    )

writer_fn_source=src(writer_source,writer_fn)

writer_calls=[]
writer_loops=[]
writer_conditions=[]
for node in ast.walk(writer_fn):
    if isinstance(node,ast.Call):
        writer_calls.append({
            "line":node.lineno,
            "call":call_name(node),
            "source":src(writer_source,node),
        })
    elif isinstance(node,(ast.For,ast.AsyncFor)):
        writer_loops.append({
            "line":node.lineno,
            "target":src(writer_source,node.target),
            "iter":src(writer_source,node.iter),
            "source":src(writer_source,node)[:12000],
        })
    elif isinstance(node,ast.If):
        writer_conditions.append({
            "line":node.lineno,
            "test":src(writer_source,node.test),
        })

writer_tree_snapshot_refs=(
    "tree_snapshots" in writer_fn_source
)
writer_applied_event_refs=(
    "applied_terminal_event_ids" in writer_fn_source
    or "native_terminal_backup_count" in writer_fn_source
)
writer_root_refs=("root_id" in writer_fn_source)

# Locate snapshot serialization helper calls inside writer.
snapshot_write_calls=[
    row for row in writer_calls
    if (
        "snapshot" in row["source"].lower()
        or "tree_snapshot" in row["source"].lower()
    )
    and (
        "write" in row["call"].lower()
        or "cache" in row["call"].lower()
        or "persist" in row["call"].lower()
        or "content" in row["call"].lower()
    )
]

# Follow imported/local helpers called by writer that mention tree snapshots.
writer_imports={}
for node in writer_tree.body:
    if isinstance(node,ast.ImportFrom) and node.module:
        for alias in node.names:
            writer_imports[alias.asname or alias.name]=(node.module,alias.name)

writer_local_defs={
    node.name:node
    for node in writer_tree.body
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
}

helper_sources=[]
for call in ast.walk(writer_fn):
    if not isinstance(call,ast.Call):
        continue
    short=call_name(call).split(".")[-1]
    if not short:
        continue
    helper_path=None
    helper_name=None
    if short in writer_local_defs:
        helper_path=writer_module_path
        helper_name=short
    elif short in writer_imports:
        module_name,original=writer_imports[short]
        helper_path=project_module_path(module_name)
        helper_name=original
    if helper_path is None or helper_name is None:
        continue
    hs=helper_path.read_text(encoding="utf-8",errors="ignore")
    ht=ast.parse(hs)
    hfn=next(
        (
            node for node in ht.body
            if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
            and node.name==helper_name
        ),
        None,
    )
    if hfn is None:
        continue
    hsource=src(hs,hfn)
    if "snapshot" in hsource.lower() or "tree_snapshots" in hsource:
        helper_sources.append({
            "path":str(helper_path),
            "function":helper_name,
            "source":hsource[:20000],
        })

# ------------------------------------------------------------------
# Snapshot cache inventory by root, before vs execution-window/new.
# ------------------------------------------------------------------
guard_path=P/"outputs"/"diagnostics"/"r46_r14_execution_guards"/pre[
    "execution_fingerprint"
]/"final.json"
guard=obj(guard_path)
start_ns=int(guard["start_time_ns"])
end_ns=int(guard["end_time_ns"])
window_lo=max(0,start_ns-2_000_000_000)
window_hi=end_ns+2_000_000_000

snapshot_paths_by_root=defaultdict(list)
snapshot_cache=P/"cache"/"interleaved_mcts_tree_snapshots"
if snapshot_cache.exists():
    for path in snapshot_cache.glob("*.json"):
        try:
            document=obj(path)
            stat=path.stat()
        except Exception:
            continue
        if document.get("contract")!=SNAPSHOT_CONTRACT:
            continue
        root=snapshot_root(document)
        if root not in input_roots:
            continue
        snapshot_paths_by_root[root].append({
            "path":str(path.resolve()),
            "sha256":sha(path),
            "mtime_ns":stat.st_mtime_ns,
            "in_execution_window":
                window_lo<=stat.st_mtime_ns<=window_hi,
            "is_input_snapshot":
                sha(path)==input_snapshots[root]["sha256"],
            "event_ids":sorted(event_ids(document)),
            "numeric_visit_evidence":
                numeric_visit_evidence(document)[:80],
        })

for root in snapshot_paths_by_root:
    snapshot_paths_by_root[root].sort(
        key=lambda row:(row["mtime_ns"],row["sha256"])
    )

latest_by_root={}
for root in sorted(input_roots):
    rows=snapshot_paths_by_root.get(root,[])
    latest_by_root[root]=rows[-1] if rows else None

# Determine if missing roots have *any* post-input snapshot.
missing_root_post_input={}
for root in sorted(missing_detected_roots):
    input_sha=input_snapshots[root]["sha256"]
    rows=[
        row for row in snapshot_paths_by_root.get(root,[])
        if row["sha256"]!=input_sha
    ]
    missing_root_post_input[root]=rows

# ------------------------------------------------------------------
# Persisted continuation artifact itself: inspect root-indexed structures.
# ------------------------------------------------------------------
root_indexed_structures=[]
for row in walk(result):
    if not isinstance(row,dict):
        continue
    keys=set(row)
    root=str(row.get("root_id")) if row.get("root_id") is not None else None
    if root in input_roots:
        root_indexed_structures.append({
            "root_id":root,
            "keys":sorted(keys),
            "cache_path":row.get("cache_path"),
            "artifact_sha256":row.get("artifact_sha256"),
            "tree_snapshot_sha256":row.get("tree_snapshot_sha256"),
            "snapshot_sha256":row.get("snapshot_sha256"),
            "root_visits":row.get("root_visits"),
            "root_visit_count":row.get("root_visit_count"),
            "root_visit_count_after":row.get("root_visit_count_after"),
        })

# Root-wise persisted evidence from result, grouped.
result_root_evidence=defaultdict(list)
for row in root_indexed_structures:
    result_root_evidence[row["root_id"]].append(row)

# ------------------------------------------------------------------
# Classify persistence safety.
# ------------------------------------------------------------------
missing_have_new_snapshot={
    root:bool(rows)
    for root,rows in missing_root_post_input.items()
}

all_10_have_post_input_snapshot=all(
    any(
        row["sha256"]!=input_snapshots[root]["sha256"]
        for row in snapshot_paths_by_root.get(root,[])
    )
    for root in input_roots
)

writer_explicitly_filters_by_event=(
    writer_applied_event_refs
    and any(
        "applied_terminal_event" in row["test"].lower()
        or "native_terminal_backup" in row["test"].lower()
        for row in writer_conditions
    )
)

writer_loops_tree_snapshots=any(
    "tree_snapshots" in row["iter"]
    for row in writer_loops
)

# A zero-event root is unsafe if its authoritative input snapshot has no newer
# persisted snapshot and the continuation result has no explicit snapshot
# reference/delta state that could reconstruct the +32 search update.
def result_has_persistence_reference(root):
    rows=result_root_evidence.get(root,[])
    for row in rows:
        if any(
            isinstance(row.get(key),str) and row.get(key)
            for key in (
                "cache_path",
                "artifact_sha256",
                "tree_snapshot_sha256",
                "snapshot_sha256",
            )
        ):
            return True
    return False

missing_root_result_reference={
    root:result_has_persistence_reference(root)
    for root in sorted(missing_detected_roots)
}

unpersisted_zero_event_roots={
    root for root in zero_event_roots
    if (
        not missing_have_new_snapshot.get(root,False)
        and not missing_root_result_reference.get(root,False)
    )
}

# We do not claim a writer bug merely from missing files unless the persisted
# state cannot reconstruct the real +32 update. If all four zero-event roots
# have neither a newer snapshot nor a result reference, that is a fail-closed
# persistence defect candidate.
persistent_state_complete=(
    all_10_have_post_input_snapshot
    or not unpersisted_zero_event_roots
)

classification=(
    "ALL_10_ROOT_POST_SEARCH_STATES_PERSISTED"
    if all_10_have_post_input_snapshot
    else
    "ZERO_EVENT_ROOT_SEARCH_STATE_PERSISTENCE_GAP_PROVEN"
    if (
        unpersisted_zero_event_roots==zero_event_roots
        and event_partition_pattern_exact
    )
    else
    "ROOT_PERSISTENCE_CONTRACT_REQUIRES_FURTHER_SOURCE_LEVEL_AUDIT"
)

checks={
    "real_search_core_success":
        all(post["checks"].get(key) is True for key in required_core),
    "fresh_terminal_requests_zero":
        int(post["details"]["fresh_terminal_request_count"])==0,
    "result_next_stage_saturation_review":
        result.get("next_stage")=="SEARCH_SATURATION_REVIEW",
    "event_partition_pattern_exact":
        event_partition_pattern_exact,
    "six_detected_roots_equal_nonzero_event_roots":
        persisted_detected_roots==nonzero_event_roots,
    "four_missing_roots_equal_zero_event_roots":
        missing_detected_roots==zero_event_roots,
    "writer_references_tree_snapshots":
        writer_tree_snapshot_refs,
    "writer_loops_tree_snapshots":
        writer_loops_tree_snapshots,
    "all_10_have_post_input_snapshot":
        all_10_have_post_input_snapshot,
    "persistent_state_complete":
        persistent_state_complete,
}

report={
    "contract":"r46-r14-r3-r3-r1-all-root-persistence-contract-audit-v1",
    "audit_mode":"READ_ONLY_SOURCE_AND_REAL_ARTIFACT_PERSISTENCE_AUDIT_NO_GPU_NO_SEARCH_NO_WRITE",
    "classification":classification,
    "checks":checks,
    "input_root_ids":sorted(input_roots),
    "zero_event_root_ids":sorted(zero_event_roots),
    "nonzero_event_root_ids":sorted(nonzero_event_roots),
    "detected_new_snapshot_root_ids":sorted(persisted_detected_roots),
    "missing_detected_root_ids":sorted(missing_detected_roots),
    "event_partition_pattern_exact":event_partition_pattern_exact,
    "continuation_result_path":str(result_path),
    "continuation_result_sha256":result_path.stem,
    "result_next_stage":result.get("next_stage"),
    "terminal_yield_status":result.get("terminal_yield_status"),
    "fresh_terminal_request_count":
        int(details.get("fresh_terminal_request_count",-1)),
    "writer_module_path":str(writer_module_path),
    "writer_function":writer_original_name,
    "writer_function_line":writer_fn.lineno,
    "writer_function_source":writer_fn_source,
    "writer_calls":writer_calls,
    "writer_loops":writer_loops,
    "writer_conditions":writer_conditions,
    "writer_snapshot_write_calls":snapshot_write_calls,
    "writer_helper_sources":helper_sources,
    "writer_applied_event_refs":writer_applied_event_refs,
    "writer_explicitly_filters_by_event":writer_explicitly_filters_by_event,
    "snapshot_paths_by_root":dict(snapshot_paths_by_root),
    "latest_snapshot_by_root":latest_by_root,
    "missing_root_post_input_snapshots":missing_root_post_input,
    "missing_root_has_new_snapshot":missing_have_new_snapshot,
    "result_root_evidence":dict(result_root_evidence),
    "missing_root_result_reference":missing_root_result_reference,
    "unpersisted_zero_event_roots":sorted(unpersisted_zero_event_roots),
    "persistent_state_complete":persistent_state_complete,
    "runner_rc":post["runner_rc"],
    "execution_invocation_count":1,
    "automatic_retry_allowed":False,
    "source_modified":False,
    "production_cache_modified":False,
    "gpu_used":False,
    "search_executed_in_this_audit":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("PERSISTENCE_CLASSIFICATION="+d["classification"])
print(
    "PERSISTENT_STATE_COMPLETE="
    +str(bool(d["persistent_state_complete"])).lower()
)
print(
    "EVENT_PARTITION_PATTERN_EXACT="
    +str(bool(d["event_partition_pattern_exact"])).lower()
)
print(
    "ZERO_EVENT_ROOT_IDS="
    +",".join(d["zero_event_root_ids"])
)
print(
    "NONZERO_EVENT_ROOT_IDS="
    +",".join(d["nonzero_event_root_ids"])
)
print(
    "DETECTED_NEW_SNAPSHOT_ROOT_IDS="
    +",".join(d["detected_new_snapshot_root_ids"])
)
print(
    "MISSING_DETECTED_ROOT_IDS="
    +",".join(d["missing_detected_root_ids"])
)
print(
    "UNPERSISTED_ZERO_EVENT_ROOTS="
    +",".join(d["unpersisted_zero_event_roots"])
)
print("WRITER_MODULE_PATH="+d["writer_module_path"])
print("WRITER_FUNCTION="+d["writer_function"])
print("WRITER_FUNCTION_LINE="+str(d["writer_function_line"]))
print(
    "WRITER_APPLIED_EVENT_REFS="
    +str(bool(d["writer_applied_event_refs"])).lower()
)
print(
    "WRITER_EXPLICITLY_FILTERS_BY_EVENT="
    +str(bool(d["writer_explicitly_filters_by_event"])).lower()
)
for key,value in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for root in d["zero_event_root_ids"]:
    latest=d["latest_snapshot_by_root"].get(root)
    print(
        "ZERO_EVENT_ROOT "
        f"root_id={root} "
        f"has_new={str(bool(d['missing_root_has_new_snapshot'].get(root))).lower()} "
        f"result_ref={str(bool(d['missing_root_result_reference'].get(root))).lower()} "
        f"latest_sha={None if latest is None else latest['sha256']} "
        f"latest_is_input={None if latest is None else latest['is_input_snapshot']}"
    )

for row in d["writer_loops"][:12]:
    print(
        "WRITER_LOOP "
        f"line={row['line']} target={row['target']} iter={row['iter']}"
    )
for row in d["writer_conditions"][:20]:
    print(
        "WRITER_IF "
        f"line={row['line']} test={row['test']}"
    )
for row in d["writer_snapshot_write_calls"][:12]:
    print(
        "WRITER_SNAPSHOT_CALL "
        f"line={row['line']} call={row['call']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
PY

CLASSIFICATION="$(
  grep '^PERSISTENCE_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
COMPLETE="$(
  grep '^PERSISTENT_STATE_COMPLETE=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$COMPLETE" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R3_R3_R1_ALL_ROOT_POST_SEARCH_STATE_PERSISTENCE_PROVEN"
  elif [ "$CLASSIFICATION" = "ZERO_EVENT_ROOT_SEARCH_STATE_PERSISTENCE_GAP_PROVEN" ]; then
    echo "CLASSIFICATION=R46_R14_R3_R3_R1_ZERO_EVENT_ROOT_SEARCH_STATE_PERSISTENCE_GAP_PROVEN"
  else
    echo "CLASSIFICATION=R46_R14_R3_R3_R1_ROOT_PERSISTENCE_CONTRACT_REQUIRES_FURTHER_AUDIT"
  fi

  echo "AUDIT_MODE=READ_ONLY_SOURCE_AND_REAL_ARTIFACT_PERSISTENCE_AUDIT_NO_GPU_NO_SEARCH_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED_IN_THIS_AUDIT=false"
  echo "EXECUTION_INVOCATION_COUNT=1"
  echo "AUTOMATIC_RETRY_ALLOWED=false"

  grep -E \
'^(PERSISTENCE_CLASSIFICATION|PERSISTENT_STATE_COMPLETE|EVENT_PARTITION_PATTERN_EXACT|ZERO_EVENT_ROOT_IDS|NONZERO_EVENT_ROOT_IDS|DETECTED_NEW_SNAPSHOT_ROOT_IDS|MISSING_DETECTED_ROOT_IDS|UNPERSISTED_ZERO_EVENT_ROOTS|WRITER_MODULE_PATH|WRITER_FUNCTION|WRITER_FUNCTION_LINE|WRITER_APPLIED_EVENT_REFS|WRITER_EXPLICITLY_FILTERS_BY_EVENT|CHECK |ZERO_EVENT_ROOT |WRITER_LOOP |WRITER_IF |WRITER_SNAPSHOT_CALL )' \
    "$DETAILS" || true

  if [ "$COMPLETE" = "true" ]; then
    echo "R46_R14_PERSISTENT_SAME_TREE_STATE_READY=true"
    echo "NEXT=R46_R14_R4_AUDIT_SEARCH_SATURATION_REVIEW_CONTRACT_AND_DECIDE_NEXT_WAVE_OR_STOP"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_STATUS=PASS"
  elif [ "$CLASSIFICATION" = "ZERO_EVENT_ROOT_SEARCH_STATE_PERSISTENCE_GAP_PROVEN" ]; then
    echo "R46_R14_PERSISTENT_SAME_TREE_STATE_READY=false"
    echo "NEXT=R46_R14_R3_R3_R2_REPAIR_ZERO_EVENT_ROOT_TREE_SNAPSHOT_PERSISTENCE_WITHOUT_REEXECUTING_SEARCH"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_STATUS=PASS_BUG_PROVEN"
  else
    echo "R46_R14_PERSISTENT_SAME_TREE_STATE_READY=false"
    echo "NEXT=R46_R14_R3_R3_R1_R1_READ_ONLY_TRACE_WRITER_HELPER_AND_TREE_SNAPSHOT_SERIALIZER"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_STATUS=FAIL_NO_REEXECUTION"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$COMPLETE" = "true" ] || [ "$CLASSIFICATION" = "ZERO_EVENT_ROOT_SEARCH_STATE_PERSISTENCE_GAP_PROVEN" ]
