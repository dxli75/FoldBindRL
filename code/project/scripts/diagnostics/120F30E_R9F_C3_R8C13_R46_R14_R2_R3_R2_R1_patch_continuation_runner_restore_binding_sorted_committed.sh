#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_continuation_restore_binding_${STAMP}"
REPORT="$OUT/r46_r14_r2_r3_r2_patch_validation.json"
DETAILS="$OUT/r46_r14_r2_r3_r2_details.txt"
BACKUP_DIR="$OUT/before"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
BACKUP_RUNNER="$BACKUP_DIR/run_gpu3_interleaved_continuation_wave.py"

mkdir -p "$BACKUP_DIR"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_AUDIT="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R1_audit_restore_snapshot_and_workplan_binding_*/r46_r14_r2_r3_r1_restore_binding.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RUNTIME="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R2_R2_freeze_gpu_continuation_runtime_*' \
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

[ -s "$LATEST_AUDIT" ] || fail 2 "R46_R14_R2_R3_R1_AUDIT_NOT_FOUND"
[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R2_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_MAPPING:-}" ] && [ -d "$LATEST_MAPPING" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_FINAL:-}" ] && [ -d "$LATEST_FINAL" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -s "$RUNNER" ] || fail 2 "CONTINUATION_RUNNER_NOT_FOUND"

RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r2_r2_runtime_preflight.json"
MAPPING_ENV="$LATEST_MAPPING/r46_r14_exact_runner_mapping.env"
FINAL_REPORT="$LATEST_FINAL/r46_r13_r3_r3_full_persisted_state.json"

for f in "$RUNTIME_REPORT" "$MAPPING_ENV" "$FINAL_REPORT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$LATEST_AUDIT" "$RUNTIME_REPORT" "$RUNNER" <<'PY'
import hashlib,json,pathlib,sys

audit=json.load(open(sys.argv[1]))
runtime=json.load(open(sys.argv[2]))
runner=pathlib.Path(sys.argv[3])

if not audit.get("runner_repair_required"):
    raise SystemExit("R14_R2_R3_R1 did not prove runner repair is required")
scope=audit.get("repair_scope") or {}
if not scope.get("runner_only_repair_sufficient"):
    raise SystemExit("R14_R2_R3_R1 did not prove runner-only repair is sufficient")
if scope.get("src_foldbindrl_change_required") is not False:
    raise SystemExit("R14_R2_R3_R1 source-code repair scope differs")

expected=runtime["artifact_inventory"]["runner"]["sha256"]
actual=hashlib.sha256(runner.read_bytes()).hexdigest()
if actual!=expected:
    raise SystemExit(
        f"runner SHA changed since R14_R2_R2_R2: {actual} != {expected}"
    )
PY

cp -p "$RUNNER" "$BACKUP_RUNNER"

PATCH_APPLIED=0
PATCH_VALIDATED=0
rollback_on_error() {
  local rc=$?
  if [ "$PATCH_APPLIED" = "1" ] && [ "$PATCH_VALIDATED" != "1" ]; then
    cp -p "$BACKUP_RUNNER" "$RUNNER"
    echo "AUTO_ROLLBACK_EXECUTED=true"
    echo "AUTO_ROLLBACK_RC=$rc"
  fi
  exit "$rc"
}
trap rollback_on_error EXIT

"$PYTHON" - "$RUNNER" <<'PY'
from __future__ import annotations

import ast
import os
import pathlib
import sys
import tempfile

runner=pathlib.Path(sys.argv[1]).resolve()
source=runner.read_text(encoding="utf-8")
tree=ast.parse(source)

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

def assigned_names(node):
    if isinstance(node,ast.Assign):
        targets=node.targets
    elif isinstance(node,ast.AnnAssign):
        targets=[node.target]
    else:
        return set()
    return {
        child.id
        for target in targets
        for child in ast.walk(target)
        if isinstance(child,ast.Name)
    }

def node_text(node):
    return ast.get_source_segment(source,node) or ast.unparse(node)

if "R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1" in source:
    raise RuntimeError("runner already contains R46_R14 historical snapshot patch")

main=next(
    (
        node for node in tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if main is None:
    raise RuntimeError("runner main() not found")

authority_assignment=None
for node in ast.walk(main):
    if not isinstance(node,ast.Assign):
        continue
    if not {"task_by_root","historical_root_ids"} <= assigned_names(node):
        continue
    if not isinstance(node.value,ast.Call):
        continue
    if call_name(node.value).split(".")[-1]!="_resolve_task_authority":
        continue
    authority_assignment=node
    break
if authority_assignment is None:
    raise RuntimeError("_resolve_task_authority assignment not found")

parents={}
for parent in ast.walk(main):
    for child in ast.iter_child_nodes(parent):
        parents[child]=parent

restore_calls=[
    call for call in ast.walk(main)
    if isinstance(call,ast.Call)
    and call_name(call).split(".")[-1]=="restore_tree"
]
if len(restore_calls)!=1:
    raise RuntimeError(f"restore_tree call count={len(restore_calls)}")
restore_call=restore_calls[0]

root_loop=None
cur=restore_call
while cur in parents:
    cur=parents[cur]
    if isinstance(cur,ast.For):
        root_loop=cur
        break
if root_loop is None:
    raise RuntimeError("restore_tree is not inside a for-loop")
def iterates_over_committed(node):
    # Supported production shapes:
    #   for row in committed:
    #   for row in sorted(committed, key=...):
    if isinstance(node,ast.Name):
        return node.id=="committed"
    if isinstance(node,ast.Call):
        fn=node.func
        fn_name=(
            fn.id if isinstance(fn,ast.Name)
            else fn.attr if isinstance(fn,ast.Attribute)
            else None
        )
        if fn_name!="sorted" or not node.args:
            return False
        first=node.args[0]
        return isinstance(first,ast.Name) and first.id=="committed"
    return False

if not iterates_over_committed(root_loop.iter):
    raise RuntimeError(
        "restore loop source is not committed/sorted(committed): "
        +node_text(root_loop.iter)
    )
if not isinstance(root_loop.target,ast.Name):
    raise RuntimeError("restore loop target is not a simple name")
row_name=root_loop.target.id

snapshot_assign=None
for node in ast.walk(root_loop):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)):
        continue
    if "snapshot_path" not in assigned_names(node):
        continue
    value_text=node_text(node.value)
    if row_name in value_text and "cache_path" in value_text:
        snapshot_assign=node
        break
if snapshot_assign is None:
    raise RuntimeError("snapshot_path assignment from committed row not found")

workplan_kw=next(
    (
        kw for kw in restore_call.keywords
        if kw.arg=="expected_search_workplan_sha256"
    ),
    None,
)
if workplan_kw is None:
    raise RuntimeError("restore_tree expected_search_workplan_sha256 kw absent")
if node_text(workplan_kw.value).strip()!="workplan_path.stem":
    raise RuntimeError(
        "restore_tree workplan binding changed unexpectedly: "
        +node_text(workplan_kw.value)
    )

lines=source.splitlines(keepends=True)
line_offsets=[0]
for line in lines:
    line_offsets.append(line_offsets[-1]+len(line))

authority_line=lines[authority_assignment.lineno-1]
authority_indent=authority_line[:len(authority_line)-len(authority_line.lstrip())]

restore_statement=restore_call
while restore_statement in parents and not isinstance(
    restore_statement,(ast.Assign,ast.AnnAssign,ast.Expr)
):
    restore_statement=parents[restore_statement]
restore_line=lines[restore_statement.lineno-1]
restore_indent=restore_line[:len(restore_line)-len(restore_line.lstrip())]

overlay_lines=[
    "",
    authority_indent+"# R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1",
    authority_indent+"current_snapshot_by_root = {}",
    authority_indent+"for value in committed:",
    authority_indent+'    snapshot_root_id = str(value["root_id"])',
    authority_indent+"    if snapshot_root_id in current_snapshot_by_root:",
    authority_indent+"        raise InterleavedWaveContinuationError(",
    authority_indent+'            "current continuation snapshot inventory has duplicate roots"',
    authority_indent+"        )",
    authority_indent+"    current_snapshot_by_root[snapshot_root_id] = value",
    authority_indent+"if set(current_snapshot_by_root) != set(task_by_root):",
    authority_indent+"    raise InterleavedWaveContinuationError(",
    authority_indent+'        "current continuation snapshot inventory differs from task authority"',
    authority_indent+"    )",
    authority_indent+"",
    authority_indent+"historical_snapshot_by_root = {}",
    authority_indent+"if historical_root_ids:",
    authority_indent+"    if historical_commit is None or historical_workplan_path is None:",
    authority_indent+"        raise InterleavedWaveContinuationError(",
    authority_indent+'            "historical snapshot authority is required for backed roots"',
    authority_indent+"        )",
    authority_indent+'    historical_snapshot_rows = historical_commit.get("output_tree_snapshots")',
    authority_indent+"    if not isinstance(historical_snapshot_rows, list) or not historical_snapshot_rows:",
    authority_indent+"        raise InterleavedWaveContinuationError(",
    authority_indent+'            "historical snapshot inventory is absent"',
    authority_indent+"        )",
    authority_indent+"    for value in historical_snapshot_rows:",
    authority_indent+'        snapshot_root_id = str(value["root_id"])',
    authority_indent+"        if snapshot_root_id not in historical_root_ids:",
    authority_indent+"            continue",
    authority_indent+"        if snapshot_root_id in historical_snapshot_by_root:",
    authority_indent+"            raise InterleavedWaveContinuationError(",
    authority_indent+'                "historical snapshot inventory has duplicate backed roots"',
    authority_indent+"            )",
    authority_indent+"        historical_snapshot_by_root[snapshot_root_id] = value",
    authority_indent+"    if set(historical_snapshot_by_root) != set(historical_root_ids):",
    authority_indent+"        raise InterleavedWaveContinuationError(",
    authority_indent+'            "historical snapshot inventory differs from backed roots"',
    authority_indent+"        )",
    authority_indent+"",
    authority_indent+"merged_snapshot_by_root = dict(current_snapshot_by_root)",
    authority_indent+"for snapshot_root_id in sorted(historical_root_ids):",
    authority_indent+"    merged_snapshot_by_root[snapshot_root_id] = (",
    authority_indent+"        historical_snapshot_by_root[snapshot_root_id]",
    authority_indent+"    )",
    authority_indent+"if set(merged_snapshot_by_root) != set(current_snapshot_by_root):",
    authority_indent+"    raise InterleavedWaveContinuationError(",
    authority_indent+'        "merged continuation snapshot inventory differs from current roots"',
    authority_indent+"    )",
    authority_indent+"committed = tuple(",
    authority_indent+'    merged_snapshot_by_root[str(value["root_id"])]',
    authority_indent+"    for value in committed",
    authority_indent+")",
]
overlay_block="\n".join(overlay_lines)+"\n"

binding_lines=[
    restore_indent+"expected_restore_workplan_sha256 = (",
    restore_indent+"    historical_workplan_path.stem",
    restore_indent+f'    if str({row_name}["root_id"]) in historical_root_ids',
    restore_indent+"    else workplan_path.stem",
    restore_indent+")",
]
binding_block="\n".join(binding_lines)+"\n"

authority_insert_pos=line_offsets[authority_assignment.end_lineno]
restore_insert_pos=line_offsets[restore_statement.lineno-1]
kw_start=line_offsets[workplan_kw.value.lineno-1]+workplan_kw.value.col_offset
kw_end=line_offsets[workplan_kw.value.end_lineno-1]+workplan_kw.value.end_col_offset

edits=[
    (kw_start,kw_end,"expected_restore_workplan_sha256"),
    (restore_insert_pos,restore_insert_pos,binding_block),
    (authority_insert_pos,authority_insert_pos,overlay_block),
]
patched=source
for start,end,replacement in sorted(edits,key=lambda item:item[0],reverse=True):
    patched=patched[:start]+replacement+patched[end:]

if patched.count("R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1")!=1:
    raise RuntimeError("historical overlay marker count differs")
if patched.count("expected_restore_workplan_sha256")<2:
    raise RuntimeError("per-root restore workplan binding was not inserted")
if "committed = tuple(" not in patched:
    raise RuntimeError("effective committed snapshot overlay assignment absent")

ast.parse(patched)

fd,tmp_name=tempfile.mkstemp(
    prefix=runner.name+".",
    suffix=".tmp",
    dir=str(runner.parent),
)
try:
    with os.fdopen(fd,"w",encoding="utf-8") as handle:
        handle.write(patched)
        handle.flush()
        os.fsync(handle.fileno())
    os.chmod(tmp_name,runner.stat().st_mode)
    os.replace(tmp_name,runner)
finally:
    if os.path.exists(tmp_name):
        os.unlink(tmp_name)
PY

PATCH_APPLIED=1

"$PYTHON" - \
  "$RUNNER" "$LATEST_AUDIT" "$RUNTIME_REPORT" "$MAPPING_ENV" \
  "$FINAL_REPORT" "$BACKUP_RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import sys

RUNNER=pathlib.Path(sys.argv[1]).resolve()
AUDIT=pathlib.Path(sys.argv[2]).resolve()
RUNTIME=pathlib.Path(sys.argv[3]).resolve()
MAPPING_ENV=pathlib.Path(sys.argv[4]).resolve()
FINAL=pathlib.Path(sys.argv[5]).resolve()
BACKUP=pathlib.Path(sys.argv[6]).resolve()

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

def inventory_rows(doc:dict):
    rows=doc.get("output_tree_snapshots")
    if not isinstance(rows,list):
        raise RuntimeError("output_tree_snapshots absent")
    result={}
    for row in rows:
        root=str(row["root_id"])
        if root in result:
            raise RuntimeError(f"duplicate root in snapshot inventory: {root}")
        result[root]=row
    return result

def row_sha(row:dict):
    for key in ("artifact_sha256","tree_snapshot_sha256","snapshot_sha256"):
        value=row.get(key)
        if isinstance(value,str) and value:
            return value
    cache_path=row.get("cache_path")
    if isinstance(cache_path,str) and cache_path:
        return pathlib.Path(cache_path).stem
    return None

audit=obj(AUDIT)
runtime=obj(RUNTIME)
final=obj(FINAL)
env=load_env(MAPPING_ENV)

source=RUNNER.read_text(encoding="utf-8")
tree=ast.parse(source)

if source.count("R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1")!=1:
    raise RuntimeError("patched runner overlay marker count differs")
if "merged_snapshot_by_root" not in source:
    raise RuntimeError("merged snapshot map absent")
if "historical_snapshot_by_root" not in source:
    raise RuntimeError("historical snapshot map absent")
if "expected_restore_workplan_sha256" not in source:
    raise RuntimeError("per-root restore workplan binding absent")

restore_calls=[]
for node in ast.walk(tree):
    if not isinstance(node,ast.Call):
        continue
    name=None
    if isinstance(node.func,ast.Name):
        name=node.func.id
    elif isinstance(node.func,ast.Attribute):
        name=node.func.attr
    if name=="restore_tree":
        restore_calls.append(node)
if len(restore_calls)!=1:
    raise RuntimeError(f"patched restore_tree call count={len(restore_calls)}")

restore=restore_calls[0]
workplan_kw=next(
    (kw for kw in restore.keywords if kw.arg=="expected_search_workplan_sha256"),
    None,
)
if workplan_kw is None:
    raise RuntimeError("patched restore expected workplan kw absent")
if not isinstance(workplan_kw.value,ast.Name) \
   or workplan_kw.value.id!="expected_restore_workplan_sha256":
    raise RuntimeError(
        "patched restore does not consume expected_restore_workplan_sha256"
    )

backup_commit=obj(pathlib.Path(env["R14_BACKUP_COMMIT"]).resolve())
historical_commit=obj(
    pathlib.Path(env["R14_HISTORICAL_BACKUP_COMMIT"]).resolve()
)
primary_workplan_sha=env["R14_SEARCH_WORKPLAN_SHA256"]
historical_workplan_sha=env["R14_HISTORICAL_TASK_WORKPLAN_SHA256"]
checkpoint_sha=env["R14_CHECKPOINT_SHA256"]

current=inventory_rows(backup_commit)
historical_all=inventory_rows(historical_commit)
historical_roots=set(audit["historical_root_ids"])
primary_roots=set(audit["primary_root_ids"])

historical={
    root:row for root,row in historical_all.items()
    if root in historical_roots
}
if set(historical)!=historical_roots:
    raise RuntimeError("historical commit does not cover exact backed roots")

merged=dict(current)
for root in historical_roots:
    merged[root]=historical[root]

if set(merged)!=primary_roots|historical_roots:
    raise RuntimeError("merged snapshot root set differs from 10-root partition")

final_inventory={
    str(row["root_id"]):str(row["artifact_sha256"])
    for row in final["final_snapshot_inventory"]
}
merged_inventory={root:str(row_sha(row)) for root,row in merged.items()}
if merged_inventory!=final_inventory:
    diff={
        root:{
            "merged":merged_inventory.get(root),
            "final":final_inventory.get(root),
        }
        for root in sorted(set(merged_inventory)|set(final_inventory))
        if merged_inventory.get(root)!=final_inventory.get(root)
    }
    raise RuntimeError(
        "patched merged snapshot inventory differs from final authority: "
        +json.dumps(diff,sort_keys=True)
    )

snapshot_checks={}
total_applied_events=0
for root,row in sorted(merged.items()):
    cache_path=pathlib.Path(str(row["cache_path"])).resolve()
    if not cache_path.exists():
        raise RuntimeError(f"snapshot cache path absent: {cache_path}")
    document=obj(cache_path)
    expected_workplan=(
        historical_workplan_sha
        if root in historical_roots
        else primary_workplan_sha
    )
    checks={
        "root_id_exact":str(document.get("root_id"))==root,
        "contract_exact":
            document.get("contract")=="packing-puct-tree-snapshot-v1",
        "checkpoint_exact":
            str(document.get("checkpoint_sha256"))==checkpoint_sha,
        "workplan_exact":
            str(document.get("search_workplan_sha256"))==expected_workplan,
        "cache_sha_exact":sha(cache_path)==cache_path.stem,
    }
    if not all(checks.values()):
        raise RuntimeError(
            f"snapshot checks failed for {root}: "
            +json.dumps(checks,sort_keys=True)
        )
    events=document.get("applied_terminal_event_ids")
    if not isinstance(events,list):
        raise RuntimeError(
            f"applied_terminal_event_ids absent for root {root}"
        )
    total_applied_events+=len(events)
    snapshot_checks[root]={
        **checks,
        "source_kind":
            "HISTORICAL_BACKUP_COMMIT"
            if root in historical_roots
            else "CURRENT_BACKUP_COMMIT",
        "expected_workplan_sha256":expected_workplan,
        "snapshot_sha256":cache_path.stem,
        "applied_terminal_event_count":len(events),
    }

if total_applied_events!=7:
    raise RuntimeError(
        f"merged snapshot applied terminal event count={total_applied_events}"
    )

old_runner_sha=runtime["artifact_inventory"]["runner"]["sha256"]
new_runner_sha=sha(RUNNER)
if new_runner_sha==old_runner_sha:
    raise RuntimeError("runner SHA did not change after required repair")

checks={
    "audit_proved_runner_repair_required":
        audit.get("runner_repair_required") is True,
    "runner_only_scope":
        (audit.get("repair_scope") or {}).get("runner_only_repair_sufficient")
        is True,
    "overlay_marker_exact":
        source.count("R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1")==1,
    "merged_inventory_matches_final_authority":
        merged_inventory==final_inventory,
    "historical_root_count_2":len(historical_roots)==2,
    "primary_root_count_8":len(primary_roots)==8,
    "total_root_count_10":len(merged)==10,
    "merged_applied_terminal_event_count_7":total_applied_events==7,
    "all_snapshot_checks_exact":
        all(
            row["root_id_exact"]
            and row["contract_exact"]
            and row["checkpoint_exact"]
            and row["workplan_exact"]
            and row["cache_sha_exact"]
            for row in snapshot_checks.values()
        ),
    "runner_sha_changed":new_runner_sha!=old_runner_sha,
}
if not all(checks.values()):
    raise RuntimeError(
        "post-patch validation failed: "
        +json.dumps(checks,sort_keys=True)
    )

report={
    "contract":"r46-r14-r2-r3-r2-runner-historical-restore-repair-v1",
    "classification":
        "RUNNER_HISTORICAL_SNAPSHOT_OVERLAY_AND_PER_ROOT_WORKPLAN_BINDING_REPAIRED",
    "runner_path":str(RUNNER),
    "backup_runner_path":str(BACKUP),
    "runner_sha256_before":old_runner_sha,
    "runner_sha256_after":new_runner_sha,
    "checks":checks,
    "historical_root_ids":sorted(historical_roots),
    "primary_root_ids":sorted(primary_roots),
    "merged_snapshot_inventory":merged_inventory,
    "snapshot_checks":snapshot_checks,
    "total_applied_terminal_event_count":total_applied_events,
    "old_frozen_runtime_invalidated":True,
    "old_frozen_command_must_not_execute":True,
    "next_required_stage":
        "R46_R14_R2_R3_R3_REFREEZE_RUNTIME_AND_COMMAND_AFTER_RUNNER_REPAIR",
    "source_modified":True,
    "modified_files":[str(RUNNER)],
    "src_foldbindrl_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "gpu_used":False,
    "search_executed":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

PATCH_VALIDATED=1
trap - EXIT

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("RUNNER_SHA256_BEFORE="+d["runner_sha256_before"])
print("RUNNER_SHA256_AFTER="+d["runner_sha256_after"])
print(
    "TOTAL_APPLIED_TERMINAL_EVENT_COUNT="
    +str(d["total_applied_terminal_event_count"])
)
print(
    "OLD_FROZEN_RUNTIME_INVALIDATED="
    +str(bool(d["old_frozen_runtime_invalidated"])).lower()
)
print(
    "OLD_FROZEN_COMMAND_MUST_NOT_EXECUTE="
    +str(bool(d["old_frozen_command_must_not_execute"])).lower()
)
for key,value in sorted(d["checks"].items()):
    print("PATCH_CHECK %s=%s"%(key,str(bool(value)).lower()))
for root,row in sorted(d["snapshot_checks"].items()):
    print(
        "SNAPSHOT "
        f"root_id={root} "
        f"source={row['source_kind']} "
        f"workplan={row['expected_workplan_sha256']} "
        f"snapshot={row['snapshot_sha256']} "
        f"applied_events={row['applied_terminal_event_count']}"
    )
PY

{
  echo "CLASSIFICATION=R46_R14_R2_R3_R2_R1_RUNNER_HISTORICAL_SNAPSHOT_OVERLAY_AND_PER_ROOT_WORKPLAN_BINDING_REPAIRED"
  echo "PATCH_MODE=RUNNER_ONLY_ATOMIC_PATCH_WITH_AUTO_ROLLBACK_ON_VALIDATION_FAILURE"
  echo "RESTORE_LOOP_ITERATOR_CONTRACT=COMMITTED_OR_SORTED_COMMITTED"
  echo "SOURCE_MODIFIED=true"
  echo "MODIFIED_FILE=$RUNNER"
  echo "SRC_FOLDBINDRL_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "AUTO_ROLLBACK_EXECUTED=false"

  grep -E \
'^(RUNNER_SHA256_BEFORE|RUNNER_SHA256_AFTER|TOTAL_APPLIED_TERMINAL_EVENT_COUNT|OLD_FROZEN_RUNTIME_INVALIDATED|OLD_FROZEN_COMMAND_MUST_NOT_EXECUTE|PATCH_CHECK|SNAPSHOT)' \
    "$DETAILS" || true

  echo "R46_R14_GPU_CONTINUATION_EXECUTION_SAFETY_READY=false"
  echo "NEXT=R46_R14_R2_R3_R3_REFREEZE_RUNTIME_AND_COMMAND_AFTER_RUNNER_REPAIR"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1_STATUS=PASS"
  echo "BACKUP_RUNNER=$BACKUP_RUNNER"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
