#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_historical_snapshot_overlay_audit_${STAMP}"
REPORT="$OUT/r46_r14_r2_r3_historical_snapshot_overlay.json"
DETAILS="$OUT/r46_r14_r2_r3_details.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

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

[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R2_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_MAPPING:-}" ] && [ -d "$LATEST_MAPPING" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_FINAL:-}" ] && [ -d "$LATEST_FINAL" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"

RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r2_r2_runtime_preflight.json"
RUNTIME_ENV="$LATEST_RUNTIME/r46_r14_runtime.env"
MAPPING_REPORT="$LATEST_MAPPING/r46_r14_r1_r1_lineage_inventory.json"
MAPPING_ENV="$LATEST_MAPPING/r46_r14_exact_runner_mapping.env"
FINAL_REPORT="$LATEST_FINAL/r46_r13_r3_r3_full_persisted_state.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"

for f in "$RUNTIME_REPORT" "$RUNTIME_ENV" "$MAPPING_REPORT" \
         "$MAPPING_ENV" "$FINAL_REPORT" "$RUNNER" "$CONT_MODULE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$RUNTIME_REPORT" "$MAPPING_REPORT" "$FINAL_REPORT" <<'PY'
import json,sys
runtime=json.load(open(sys.argv[1]))
mapping=json.load(open(sys.argv[2]))
final=json.load(open(sys.argv[3]))

if not runtime.get("continuation_execution_input_ready"):
    raise SystemExit("R14_R2_R2_R2 runtime input is not ready")
if not mapping.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 runner mapping is not ready")
if not final.get("same_tree_continuation_input_ready"):
    raise SystemExit("R13 final same-tree continuation state is not ready")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$RUNTIME_REPORT" "$MAPPING_REPORT" "$MAPPING_ENV" \
  "$FINAL_REPORT" "$RUNNER" "$CONT_MODULE" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import importlib.util
import inspect
import json
import pathlib
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[2]).resolve()
MAPPING_REPORT=pathlib.Path(sys.argv[3]).resolve()
MAPPING_ENV=pathlib.Path(sys.argv[4]).resolve()
FINAL_REPORT=pathlib.Path(sys.argv[5]).resolve()
RUNNER=pathlib.Path(sys.argv[6]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[7]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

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

def src(source,node):
    try:
        return ast.get_source_segment(source,node) or ast.unparse(node)
    except Exception:
        return ""

def walk(x:Any):
    if isinstance(x,dict):
        yield x
        for v in x.values():
            yield from walk(v)
    elif isinstance(x,list):
        for v in x:
            yield from walk(v)

def row_sha(row:dict):
    for key in ("artifact_sha256","tree_snapshot_sha256","snapshot_sha256"):
        value=row.get(key)
        if isinstance(value,str) and value:
            return value
    cp=row.get("cache_path")
    if isinstance(cp,str) and cp:
        return pathlib.Path(cp).stem
    return None

def inventory(doc:dict):
    rows=doc.get("output_tree_snapshots")
    if not isinstance(rows,list):
        rows=doc.get("tree_snapshot_artifacts")
    if not isinstance(rows,list):
        return {}
    result={}
    for row in rows:
        if not isinstance(row,dict) or not row.get("root_id"):
            continue
        root=str(row["root_id"])
        sha=row_sha(row)
        if not sha:
            continue
        if root in result and result[root]!=sha:
            raise RuntimeError(f"ambiguous inventory for root {root}")
        result[root]=sha
    return result

def root_ids(doc:Any):
    return {
        str(row["root_id"])
        for row in walk(doc)
        if isinstance(row,dict) and row.get("root_id")
    }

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
    result=set()
    if isinstance(node,ast.Assign):
        targets=node.targets
    elif isinstance(node,ast.AnnAssign):
        targets=[node.target]
    else:
        return result
    for target in targets:
        for child in ast.walk(target):
            if isinstance(child,ast.Name):
                result.add(child.id)
    return result

def used_names(node):
    return {
        child.id
        for child in ast.walk(node)
        if isinstance(child,ast.Name)
    }

runtime=obj(RUNTIME_REPORT)
mapping_report=obj(MAPPING_REPORT)
final=obj(FINAL_REPORT)
env=load_env(MAPPING_ENV)

source_wave_path=pathlib.Path(env["R14_SOURCE_WAVE_MANIFEST"]).resolve()
workplan_path=pathlib.Path(env["R14_SEARCH_WORKPLAN"]).resolve()
backup_commit_path=pathlib.Path(env["R14_BACKUP_COMMIT"]).resolve()
historical_workplan_path=pathlib.Path(
    env["R14_HISTORICAL_TASK_WORKPLAN"]
).resolve()
historical_commit_path=pathlib.Path(
    env["R14_HISTORICAL_BACKUP_COMMIT"]
).resolve()

for path in (
    source_wave_path,workplan_path,backup_commit_path,
    historical_workplan_path,historical_commit_path,
):
    if not path.exists():
        raise RuntimeError(f"mapping input missing: {path}")

wave=obj(source_wave_path)
workplan=obj(workplan_path)
backup_commit=obj(backup_commit_path)
historical_workplan=obj(historical_workplan_path)
historical_commit=obj(historical_commit_path)

current_inventory=inventory(backup_commit)
historical_inventory=inventory(historical_commit)
final_inventory={
    str(row["root_id"]):str(row["artifact_sha256"])
    for row in final["final_snapshot_inventory"]
}

primary_roots=root_ids(workplan)
historical_roots=root_ids(historical_workplan)

partition_checks={
    "current_inventory_root_count_10":len(current_inventory)==10,
    "primary_root_count_8":len(primary_roots)==8,
    "historical_root_count_2":len(historical_roots)==2,
    "primary_historical_disjoint":
        primary_roots.isdisjoint(historical_roots),
    "partition_covers_10":
        primary_roots|historical_roots==set(current_inventory),
    "historical_commit_covers_exact_2":
        set(historical_inventory)==historical_roots,
    "final_inventory_root_count_10":len(final_inventory)==10,
    "final_primary_matches_current_commit":
        all(
            final_inventory.get(root)==current_inventory.get(root)
            for root in primary_roots
        ),
    "final_historical_matches_historical_commit":
        all(
            final_inventory.get(root)==historical_inventory.get(root)
            for root in historical_roots
        ),
    "current_vs_final_diff_exactly_historical_roots":
        {
            root for root in current_inventory
            if current_inventory.get(root)!=final_inventory.get(root)
        }==historical_roots,
}
if not all(partition_checks.values()):
    raise RuntimeError(
        "persisted snapshot partition checks differ: "
        +json.dumps(partition_checks,sort_keys=True)
    )

# Production pure validator + task authority.
spec=importlib.util.spec_from_file_location("r46_r14_r2_r3_runner",RUNNER)
runner_mod=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(runner_mod)

spec2=importlib.util.spec_from_file_location("r46_r14_r2_r3_cont",CONT_MODULE)
cont_mod=importlib.util.module_from_spec(spec2)
assert spec2.loader is not None
spec2.loader.exec_module(cont_mod)

validate=getattr(cont_mod,"validate_continuation_sources")
resolve_tasks=getattr(runner_mod,"_resolve_task_authority")

wave_with_sha={**wave,"artifact_sha256":source_wave_path.stem}
checkpoint=str(runtime["checkpoint_sha256"])
committed=validate(
    commit=backup_commit,
    wave=wave_with_sha,
    workplan_sha256=workplan_path.stem,
    checkpoint_sha256=checkpoint,
)
committed=tuple(committed)

task_by_root,resolved_historical_roots=resolve_tasks(
    committed=committed,
    workplan=workplan,
    historical_workplan=historical_workplan,
    historical_workplan_sha256=historical_workplan_path.stem,
    historical_commit=historical_commit,
)

runtime_authority_checks={
    "validate_committed_root_count_10":len(committed)==10,
    "resolve_task_authority_root_count_10":len(task_by_root)==10,
    "resolved_historical_roots_exact":
        set(resolved_historical_roots)==historical_roots,
    "task_authority_covers_all_current_roots":
        set(task_by_root)==set(current_inventory),
}
if not all(runtime_authority_checks.values()):
    raise RuntimeError(
        "production authority resolution differs: "
        +json.dumps(runtime_authority_checks,sort_keys=True)
    )

# Static AST proof of which snapshot document reaches restore_tree.
runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)
main=next(
    (
        node for node in runner_tree.body
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="main"
    ),
    None,
)
if main is None:
    raise RuntimeError("runner main() absent")

parents={}
for parent in ast.walk(main):
    for child in ast.iter_child_nodes(parent):
        parents[child]=parent

restore_calls=[
    call for call in ast.walk(main)
    if isinstance(call,ast.Call)
    and call_name(call).endswith("restore_tree")
]
if len(restore_calls)!=1:
    raise RuntimeError(f"restore_tree call count={len(restore_calls)}")
restore_call=restore_calls[0]
if not restore_call.args:
    raise RuntimeError("restore_tree has no document argument")
restore_document_expr=src(runner_source,restore_call.args[0])
restore_document_names=used_names(restore_call.args[0])

# Build taint sets from historical/current snapshot authorities.
historical_taint={
    "historical_commit",
    "historical_rows",
    "historical_root_ids",
}
current_taint={"committed"}

assignments=[]
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)) or node.value is None:
        continue
    assignments.append(node)

changed=True
while changed:
    changed=False
    for node in assignments:
        names=assigned_names(node)
        uses=used_names(node.value)
        if uses & historical_taint:
            new=names-historical_taint
            if new:
                historical_taint.update(new)
                changed=True
        if uses & current_taint:
            new=names-current_taint
            if new:
                current_taint.update(new)
                changed=True

def ancestor_if_tests(node):
    tests=[]
    cur=node
    while cur in parents:
        cur=parents[cur]
        if isinstance(cur,ast.If):
            tests.append(src(runner_source,cur.test))
    return tests

restore_dependency_assignments=[]
for node in assignments:
    names=assigned_names(node)
    if not (names & restore_document_names):
        continue
    restore_dependency_assignments.append({
        "line":node.lineno,
        "targets":sorted(names),
        "source":src(runner_source,node),
        "uses_historical_taint":
            bool(used_names(node.value)&historical_taint),
        "uses_current_taint":
            bool(used_names(node.value)&current_taint),
        "ancestor_if_tests":ancestor_if_tests(node),
    })

# If document is a local variable, recursively inspect its dependency assignments.
dependency_names=set(restore_document_names)
changed=True
while changed:
    changed=False
    for node in assignments:
        names=assigned_names(node)
        if not (names & dependency_names):
            continue
        deps=used_names(node.value)
        new=deps-dependency_names
        if new:
            dependency_names.update(new)
            changed=True

dependency_assignments=[]
for node in assignments:
    names=assigned_names(node)
    if not (names & dependency_names):
        continue
    dependency_assignments.append({
        "line":node.lineno,
        "targets":sorted(names),
        "source":src(runner_source,node),
        "uses_historical_taint":
            bool(used_names(node.value)&historical_taint),
        "uses_current_taint":
            bool(used_names(node.value)&current_taint),
        "ancestor_if_tests":ancestor_if_tests(node),
    })

# Direct source lines around restore.
lines=runner_source.splitlines()
lo=max(1,restore_call.lineno-35)
hi=min(len(lines),restore_call.lineno+12)
restore_excerpt="\n".join(
    f"{n}:{lines[n-1]}" for n in range(lo,hi+1)
)

# Search for explicit historical snapshot overlay semantics.
historical_overlay_rows=[
    row for row in dependency_assignments
    if (
        row["uses_historical_taint"]
        and (
            any("historical_root_ids" in test for test in row["ancestor_if_tests"])
            or "historical" in row["source"].lower()
        )
    )
]
current_snapshot_rows=[
    row for row in dependency_assignments
    if row["uses_current_taint"]
]

# More direct textual patterns on the restore prelude.
overlay_text_checks={
    "restore_uses_document_variable":
        restore_document_expr=="document",
    "historical_root_branch_present":
        "historical_root_ids" in restore_excerpt,
    "historical_snapshot_source_present":
        "historical" in restore_excerpt.lower()
        and "snapshot" in restore_excerpt.lower(),
    "current_committed_source_present":
        "committed" in restore_excerpt,
}

# Require actual dependency evidence, not only text keywords.
overlay_proven=(
    all(partition_checks.values())
    and all(runtime_authority_checks.values())
    and bool(historical_overlay_rows)
    and bool(current_snapshot_rows)
    and overlay_text_checks["historical_root_branch_present"]
    and overlay_text_checks["current_committed_source_present"]
)

report={
    "contract":"r46-r14-r2-r3-historical-snapshot-overlay-audit-v1",
    "audit_mode":"PURE_VALIDATION_PLUS_STATIC_RESTORE_DATAFLOW_NO_GPU_NO_SEARCH_NO_WRITE",
    "partition_checks":partition_checks,
    "runtime_authority_checks":runtime_authority_checks,
    "primary_root_ids":sorted(primary_roots),
    "historical_root_ids":sorted(historical_roots),
    "current_inventory":current_inventory,
    "historical_inventory":historical_inventory,
    "final_inventory":final_inventory,
    "restore_call_line":restore_call.lineno,
    "restore_document_expr":restore_document_expr,
    "restore_document_names":sorted(restore_document_names),
    "historical_taint_names":sorted(historical_taint),
    "current_taint_names":sorted(current_taint),
    "restore_dependency_assignments":restore_dependency_assignments,
    "all_dependency_assignments":dependency_assignments,
    "historical_overlay_rows":historical_overlay_rows,
    "current_snapshot_rows":current_snapshot_rows,
    "restore_excerpt":restore_excerpt,
    "overlay_text_checks":overlay_text_checks,
    "historical_snapshot_overlay_proven":overlay_proven,
    "source_modified":False,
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

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print(
    "HISTORICAL_SNAPSHOT_OVERLAY_PROVEN="
    +str(bool(d["historical_snapshot_overlay_proven"])).lower()
)
print("RESTORE_CALL_LINE="+str(d["restore_call_line"]))
print("RESTORE_DOCUMENT_EXPR="+d["restore_document_expr"])
print("HISTORICAL_ROOT_IDS="+",".join(d["historical_root_ids"]))
print("PRIMARY_ROOT_COUNT="+str(len(d["primary_root_ids"])))
print("HISTORICAL_OVERLAY_ROW_COUNT="+str(len(d["historical_overlay_rows"])))
print("CURRENT_SNAPSHOT_ROW_COUNT="+str(len(d["current_snapshot_rows"])))

for key,value in sorted(d["partition_checks"].items()):
    print("PARTITION_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["runtime_authority_checks"].items()):
    print("AUTHORITY_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["overlay_text_checks"].items()):
    print("OVERLAY_TEXT_CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["historical_overlay_rows"][:10]:
    print(
        "HISTORICAL_OVERLAY "
        f"line={row['line']} "
        f"targets={','.join(row['targets'])} "
        f"if_tests={json.dumps(row['ancestor_if_tests'])} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
for row in d["current_snapshot_rows"][:10]:
    print(
        "CURRENT_SNAPSHOT "
        f"line={row['line']} "
        f"targets={','.join(row['targets'])} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
PY

PROVEN="$(
  grep '^HISTORICAL_SNAPSHOT_OVERLAY_PROVEN=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$PROVEN" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R3_HISTORICAL_BACKED_ROOT_SNAPSHOT_OVERLAY_PROVEN"
  else
    echo "CLASSIFICATION=R46_R14_R2_R3_HISTORICAL_BACKED_ROOT_SNAPSHOT_OVERLAY_NOT_PROVEN"
  fi

  echo "AUDIT_MODE=PURE_VALIDATION_PLUS_STATIC_RESTORE_DATAFLOW_NO_GPU_NO_SEARCH_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(HISTORICAL_SNAPSHOT_OVERLAY_PROVEN|RESTORE_CALL_LINE|RESTORE_DOCUMENT_EXPR|HISTORICAL_ROOT_IDS|PRIMARY_ROOT_COUNT|HISTORICAL_OVERLAY_ROW_COUNT|CURRENT_SNAPSHOT_ROW_COUNT|PARTITION_CHECK|AUTHORITY_CHECK|OVERLAY_TEXT_CHECK|HISTORICAL_OVERLAY|CURRENT_SNAPSHOT)' \
    "$DETAILS" || true

  if [ "$PROVEN" = "true" ]; then
    echo "R46_R14_GPU_CONTINUATION_EXECUTION_SAFETY_READY=true"
    echo "NEXT=R46_R14_R3_EXECUTE_FROZEN_SAME_TREE_CONTINUATION_ON_GPU3_ONCE_AND_AUDIT_REAL_WAVE_REUSE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_STATUS=PASS"
  else
    echo "R46_R14_GPU_CONTINUATION_EXECUTION_SAFETY_READY=false"
    echo "NEXT=R46_R14_R2_R3_R1_READ_ONLY_AUDIT_HISTORICAL_SNAPSHOT_RESTORE_PATH_OR_REPAIR_RUNNER"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_STATUS=FAIL"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$PROVEN" = "true" ]
