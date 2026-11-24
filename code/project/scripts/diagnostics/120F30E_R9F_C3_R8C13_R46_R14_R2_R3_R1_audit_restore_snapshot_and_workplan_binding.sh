#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_restore_snapshot_and_workplan_binding_${STAMP}"
REPORT="$OUT/r46_r14_r2_r3_r1_restore_binding.json"
DETAILS="$OUT/r46_r14_r2_r3_r1_details.txt"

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
LATEST_OVERLAY="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R14_R2_R3_historical_snapshot_overlay_audit_*/r46_r14_r2_r3_historical_snapshot_overlay.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_RUNTIME:-}" ] && [ -d "$LATEST_RUNTIME" ] \
  || fail 2 "R46_R14_R2_R2_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_MAPPING:-}" ] && [ -d "$LATEST_MAPPING" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_FINAL:-}" ] && [ -d "$LATEST_FINAL" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_OVERLAY" ] || fail 2 "R46_R14_R2_R3_REPORT_NOT_FOUND"

RUNTIME_REPORT="$LATEST_RUNTIME/r46_r14_r2_r2_r2_runtime_preflight.json"
MAPPING_REPORT="$LATEST_MAPPING/r46_r14_r1_r1_lineage_inventory.json"
MAPPING_ENV="$LATEST_MAPPING/r46_r14_exact_runner_mapping.env"
FINAL_REPORT="$LATEST_FINAL/r46_r13_r3_r3_full_persisted_state.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$RUNTIME_REPORT" "$MAPPING_REPORT" "$MAPPING_ENV" \
         "$FINAL_REPORT" "$RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$RUNTIME_REPORT" "$MAPPING_REPORT" "$FINAL_REPORT" "$LATEST_OVERLAY" <<'PY'
import json,sys
runtime=json.load(open(sys.argv[1]))
mapping=json.load(open(sys.argv[2]))
final=json.load(open(sys.argv[3]))
overlay=json.load(open(sys.argv[4]))

if not runtime.get("continuation_execution_input_ready"):
    raise SystemExit("R14_R2_R2_R2 runtime is not ready")
if not mapping.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 mapping is not ready")
if not final.get("same_tree_continuation_input_ready"):
    raise SystemExit("R13 final continuation state is not ready")
if overlay.get("historical_snapshot_overlay_proven"):
    raise SystemExit("R14_R2_R3 unexpectedly already proved overlay")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$RUNTIME_REPORT" "$MAPPING_REPORT" "$MAPPING_ENV" \
  "$FINAL_REPORT" "$LATEST_OVERLAY" "$RUNNER" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import json
import pathlib
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
RUNTIME_REPORT=pathlib.Path(sys.argv[2]).resolve()
MAPPING_REPORT=pathlib.Path(sys.argv[3]).resolve()
MAPPING_ENV=pathlib.Path(sys.argv[4]).resolve()
FINAL_REPORT=pathlib.Path(sys.argv[5]).resolve()
OVERLAY_REPORT=pathlib.Path(sys.argv[6]).resolve()
RUNNER=pathlib.Path(sys.argv[7]).resolve()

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
        if sha:
            result[root]=sha
    return result

def root_ids(doc:Any):
    return {
        str(row["root_id"])
        for row in walk(doc)
        if isinstance(row,dict) and row.get("root_id")
    }

runtime=obj(RUNTIME_REPORT)
mapping=obj(MAPPING_REPORT)
final=obj(FINAL_REPORT)
overlay=obj(OVERLAY_REPORT)
env=load_env(MAPPING_ENV)

workplan_path=pathlib.Path(env["R14_SEARCH_WORKPLAN"]).resolve()
backup_commit_path=pathlib.Path(env["R14_BACKUP_COMMIT"]).resolve()
historical_workplan_path=pathlib.Path(
    env["R14_HISTORICAL_TASK_WORKPLAN"]
).resolve()
historical_commit_path=pathlib.Path(
    env["R14_HISTORICAL_BACKUP_COMMIT"]
).resolve()

for path in (
    workplan_path,backup_commit_path,
    historical_workplan_path,historical_commit_path,
):
    if not path.exists():
        raise RuntimeError(f"mapping artifact missing: {path}")

workplan=obj(workplan_path)
backup_commit=obj(backup_commit_path)
historical_workplan=obj(historical_workplan_path)
historical_commit=obj(historical_commit_path)

primary_roots=root_ids(workplan)
historical_roots=root_ids(historical_workplan)
current_inventory=inventory(backup_commit)
historical_inventory=inventory(historical_commit)
final_inventory={
    str(row["root_id"]):str(row["artifact_sha256"])
    for row in final["final_snapshot_inventory"]
}

partition={
    "primary_root_count_8":len(primary_roots)==8,
    "historical_root_count_2":len(historical_roots)==2,
    "partition_disjoint":primary_roots.isdisjoint(historical_roots),
    "partition_covers_10":
        primary_roots|historical_roots==set(current_inventory),
    "current_vs_final_diff_is_historical_roots":
        {
            root for root in current_inventory
            if current_inventory.get(root)!=final_inventory.get(root)
        }==historical_roots,
    "final_primary_matches_current":
        all(
            final_inventory.get(root)==current_inventory.get(root)
            for root in primary_roots
        ),
    "final_historical_matches_historical_commit":
        all(
            final_inventory.get(root)==historical_inventory.get(root)
            for root in historical_roots
        ),
}
if not all(partition.values()):
    raise RuntimeError(
        "snapshot partition differs: "
        +json.dumps(partition,sort_keys=True)
    )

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
    raise RuntimeError("runner main() not found")

restore_calls=[
    call for call in ast.walk(main)
    if isinstance(call,ast.Call)
    and call_name(call).endswith("restore_tree")
]
if len(restore_calls)!=1:
    raise RuntimeError(f"restore_tree call count={len(restore_calls)}")
restore=restore_calls[0]

restore_keywords={
    kw.arg:src(runner_source,kw.value)
    for kw in restore.keywords
}
restore_document_expr=(
    src(runner_source,restore.args[0])
    if restore.args else None
)

expected_workplan_expr=restore_keywords.get(
    "expected_search_workplan_sha256"
)
expected_checkpoint_expr=restore_keywords.get(
    "expected_checkpoint_sha256"
)

# Identify the enclosing root loop and all statements between task resolution
# and restore_tree.
parents={}
for parent in ast.walk(main):
    for child in ast.iter_child_nodes(parent):
        parents[child]=parent

enclosing_for=None
cur=restore
while cur in parents:
    cur=parents[cur]
    if isinstance(cur,ast.For):
        enclosing_for=cur
        break

if enclosing_for is None:
    raise RuntimeError("restore_tree is not enclosed in a root loop")

root_loop_source=src(runner_source,enclosing_for)

# Collect references in root loop.
loop_name_refs={
    child.id
    for child in ast.walk(enclosing_for)
    if isinstance(child,ast.Name)
}
loop_attr_refs={
    f"{child.value.id}.{child.attr}"
    for child in ast.walk(enclosing_for)
    if (
        isinstance(child,ast.Attribute)
        and isinstance(child.value,ast.Name)
    )
}

historical_refs_in_root_loop=sorted(
    ref for ref in loop_name_refs
    if ref.startswith("historical")
)
current_refs_in_root_loop=sorted(
    ref for ref in loop_name_refs
    if ref in {
        "committed","snapshot_by_root","committed_by_root",
        "document","root_id","task_by_root",
    }
)

# Identify assignments that define `document`.
document_assignments=[]
for node in ast.walk(enclosing_for):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)) or node.value is None:
        continue
    targets=node.targets if isinstance(node,ast.Assign) else [node.target]
    names={
        child.id
        for target in targets
        for child in ast.walk(target)
        if isinstance(child,ast.Name)
    }
    if "document" not in names:
        continue
    document_assignments.append({
        "line":node.lineno,
        "source":src(runner_source,node),
        "value_names":sorted({
            child.id for child in ast.walk(node.value)
            if isinstance(child,ast.Name)
        }),
        "value_attrs":sorted({
            f"{child.value.id}.{child.attr}"
            for child in ast.walk(node.value)
            if (
                isinstance(child,ast.Attribute)
                and isinstance(child.value,ast.Name)
            )
        }),
    })

# Identify snapshot maps built before the root loop.
snapshot_map_assignments=[]
for node in ast.walk(main):
    if not isinstance(node,(ast.Assign,ast.AnnAssign)) or node.value is None:
        continue
    s=src(runner_source,node)
    lower=s.lower()
    if (
        "snapshot" in lower
        or "committed" in lower
        or "historical_rows" in lower
    ):
        snapshot_map_assignments.append({
            "line":node.lineno,
            "source":s,
        })

# Strong static facts.
historical_snapshot_reference_after_task_resolution=(
    "historical_commit" in root_loop_source
    or "historical_rows" in root_loop_source
    or "historical_inventory" in root_loop_source
)
historical_root_branch_in_root_loop=(
    "historical_root_ids" in root_loop_source
)
expected_workplan_is_primary_global=(
    expected_workplan_expr=="workplan_path.stem"
)
expected_workplan_mentions_historical=(
    expected_workplan_expr is not None
    and "historical" in expected_workplan_expr
)
document_mentions_historical=any(
    any("historical" in name for name in row["value_names"])
    or any("historical" in attr for attr in row["value_attrs"])
    or "historical" in row["source"]
    for row in document_assignments
)
document_mentions_committed=any(
    "committed" in row["source"]
    or "snapshot_by_root" in row["source"]
    or "committed_by_root" in row["source"]
    for row in document_assignments
)

# Snapshot documents themselves prove two different workplan bindings.
historical_snapshot_workplan_values=set()
primary_snapshot_workplan_values=set()
for row in final["final_snapshot_inventory"]:
    root=str(row["root_id"])
    value=row.get("search_workplan_sha256")
    if root in historical_roots:
        historical_snapshot_workplan_values.add(str(value))
    elif root in primary_roots:
        primary_snapshot_workplan_values.add(str(value))

binding_facts={
    "historical_snapshot_workplan_unique":
        historical_snapshot_workplan_values=={historical_workplan_path.stem},
    "primary_snapshot_workplan_unique":
        primary_snapshot_workplan_values=={workplan_path.stem},
    "historical_and_primary_workplans_differ":
        historical_workplan_path.stem!=workplan_path.stem,
    "restore_expected_workplan_is_primary_global":
        expected_workplan_is_primary_global,
    "restore_expected_workplan_mentions_historical":
        expected_workplan_mentions_historical,
}

snapshot_overlay_missing=(
    not historical_snapshot_reference_after_task_resolution
    and not historical_root_branch_in_root_loop
    and not document_mentions_historical
)

per_root_workplan_binding_missing=(
    binding_facts["historical_snapshot_workplan_unique"]
    and binding_facts["primary_snapshot_workplan_unique"]
    and binding_facts["historical_and_primary_workplans_differ"]
    and binding_facts["restore_expected_workplan_is_primary_global"]
    and not binding_facts["restore_expected_workplan_mentions_historical"]
)

repair_required=(
    all(partition.values())
    and snapshot_overlay_missing
    and per_root_workplan_binding_missing
)

repair_scope={
    "runner_path":str(RUNNER),
    "runner_only_repair_sufficient":repair_required,
    "src_foldbindrl_change_required":False if repair_required else None,
    "required_repairs":[
        "BUILD_CURRENT_SNAPSHOT_MAP_FROM_VALIDATE_CONTINUATION_SOURCES_OUTPUT",
        "BUILD_HISTORICAL_SNAPSHOT_MAP_FROM_HISTORICAL_COMMIT_OUTPUT_TREE_SNAPSHOTS",
        "OVERLAY_EXACT_HISTORICAL_ROOT_IDS_WITH_HISTORICAL_SNAPSHOTS",
        "SELECT_EXPECTED_SEARCH_WORKPLAN_SHA256_PER_ROOT_PRIMARY_OR_HISTORICAL",
        "PRESERVE_EXPECTED_CHECKPOINT_SHA256_FOR_ALL_ROOTS",
        "ASSERT_MERGED_SNAPSHOT_ROOT_SET_EQUALS_10_ROOT_CONTINUATION_INVENTORY",
    ] if repair_required else [],
}

# Excerpt around the entire restore loop.
lines=runner_source.splitlines()
lo=max(1,enclosing_for.lineno-30)
hi=min(len(lines),getattr(enclosing_for,"end_lineno",restore.lineno)+10)
restore_loop_excerpt="\n".join(
    f"{n}:{lines[n-1]}" for n in range(lo,hi+1)
)

report={
    "contract":"r46-r14-r2-r3-r1-restore-snapshot-workplan-binding-audit-v1",
    "audit_mode":"STATIC_PRODUCTION_RUNNER_RESTORE_BINDING_AUDIT_NO_GPU_NO_SEARCH_NO_WRITE",
    "partition_checks":partition,
    "historical_root_ids":sorted(historical_roots),
    "primary_root_ids":sorted(primary_roots),
    "current_inventory":current_inventory,
    "historical_inventory":historical_inventory,
    "final_inventory":final_inventory,
    "restore_call_line":restore.lineno,
    "restore_document_expr":restore_document_expr,
    "restore_keywords":restore_keywords,
    "expected_search_workplan_expr":expected_workplan_expr,
    "expected_checkpoint_expr":expected_checkpoint_expr,
    "root_loop_line":enclosing_for.lineno,
    "root_loop_source":root_loop_source,
    "historical_refs_in_root_loop":historical_refs_in_root_loop,
    "current_refs_in_root_loop":current_refs_in_root_loop,
    "document_assignments":document_assignments,
    "snapshot_map_assignments":snapshot_map_assignments,
    "historical_snapshot_reference_after_task_resolution":
        historical_snapshot_reference_after_task_resolution,
    "historical_root_branch_in_root_loop":
        historical_root_branch_in_root_loop,
    "document_mentions_historical":document_mentions_historical,
    "document_mentions_committed":document_mentions_committed,
    "snapshot_overlay_missing":snapshot_overlay_missing,
    "historical_snapshot_workplan_values":
        sorted(historical_snapshot_workplan_values),
    "primary_snapshot_workplan_values":
        sorted(primary_snapshot_workplan_values),
    "binding_facts":binding_facts,
    "per_root_workplan_binding_missing":
        per_root_workplan_binding_missing,
    "runner_repair_required":repair_required,
    "repair_scope":repair_scope,
    "restore_loop_excerpt":restore_loop_excerpt,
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
    "RUNNER_REPAIR_REQUIRED="
    +str(bool(d["runner_repair_required"])).lower()
)
print(
    "SNAPSHOT_OVERLAY_MISSING="
    +str(bool(d["snapshot_overlay_missing"])).lower()
)
print(
    "PER_ROOT_WORKPLAN_BINDING_MISSING="
    +str(bool(d["per_root_workplan_binding_missing"])).lower()
)
print("RESTORE_CALL_LINE="+str(d["restore_call_line"]))
print("RESTORE_DOCUMENT_EXPR="+str(d["restore_document_expr"]))
print(
    "EXPECTED_SEARCH_WORKPLAN_EXPR="
    +str(d["expected_search_workplan_expr"])
)
print(
    "EXPECTED_CHECKPOINT_EXPR="
    +str(d["expected_checkpoint_expr"])
)
print("ROOT_LOOP_LINE="+str(d["root_loop_line"]))
print(
    "HISTORICAL_ROOT_IDS="
    +",".join(d["historical_root_ids"])
)
print(
    "HISTORICAL_SNAPSHOT_WORKPLAN_VALUES="
    +",".join(d["historical_snapshot_workplan_values"])
)
print(
    "PRIMARY_SNAPSHOT_WORKPLAN_VALUES="
    +",".join(d["primary_snapshot_workplan_values"])
)
print(
    "HISTORICAL_SNAPSHOT_REFERENCE_AFTER_TASK_RESOLUTION="
    +str(bool(d["historical_snapshot_reference_after_task_resolution"])).lower()
)
print(
    "HISTORICAL_ROOT_BRANCH_IN_ROOT_LOOP="
    +str(bool(d["historical_root_branch_in_root_loop"])).lower()
)
print(
    "DOCUMENT_MENTIONS_HISTORICAL="
    +str(bool(d["document_mentions_historical"])).lower()
)
print(
    "DOCUMENT_MENTIONS_COMMITTED="
    +str(bool(d["document_mentions_committed"])).lower()
)
print(
    "RUNNER_ONLY_REPAIR_SUFFICIENT="
    +str(bool(d["repair_scope"]["runner_only_repair_sufficient"])).lower()
)
print(
    "SRC_FOLDBINDRL_CHANGE_REQUIRED="
    +str(d["repair_scope"]["src_foldbindrl_change_required"])
)

for key,value in sorted(d["partition_checks"].items()):
    print("PARTITION_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["binding_facts"].items()):
    print("BINDING_CHECK %s=%s"%(key,str(bool(value)).lower()))
for item in d["repair_scope"]["required_repairs"]:
    print("REQUIRED_REPAIR "+item)

for row in d["document_assignments"][:10]:
    print(
        "DOCUMENT_ASSIGNMENT "
        f"line={row['line']} "
        f"value_names={','.join(row['value_names'])} "
        f"value_attrs={','.join(row['value_attrs'])} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
for row in d["snapshot_map_assignments"][:20]:
    print(
        "SNAPSHOT_MAP "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
PY

REPAIR="$(
  grep '^RUNNER_REPAIR_REQUIRED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$REPAIR" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R3_R1_RUNNER_HISTORICAL_SNAPSHOT_AND_PER_ROOT_WORKPLAN_BINDING_REPAIR_REQUIRED"
  else
    echo "CLASSIFICATION=R46_R14_R2_R3_R1_RUNNER_RESTORE_BINDING_REQUIRES_FURTHER_AUDIT"
  fi

  echo "AUDIT_MODE=STATIC_PRODUCTION_RUNNER_RESTORE_BINDING_AUDIT_NO_GPU_NO_SEARCH_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(RUNNER_REPAIR_REQUIRED|SNAPSHOT_OVERLAY_MISSING|PER_ROOT_WORKPLAN_BINDING_MISSING|RESTORE_CALL_LINE|RESTORE_DOCUMENT_EXPR|EXPECTED_SEARCH_WORKPLAN_EXPR|EXPECTED_CHECKPOINT_EXPR|ROOT_LOOP_LINE|HISTORICAL_ROOT_IDS|HISTORICAL_SNAPSHOT_WORKPLAN_VALUES|PRIMARY_SNAPSHOT_WORKPLAN_VALUES|HISTORICAL_SNAPSHOT_REFERENCE_AFTER_TASK_RESOLUTION|HISTORICAL_ROOT_BRANCH_IN_ROOT_LOOP|DOCUMENT_MENTIONS_HISTORICAL|DOCUMENT_MENTIONS_COMMITTED|RUNNER_ONLY_REPAIR_SUFFICIENT|SRC_FOLDBINDRL_CHANGE_REQUIRED|PARTITION_CHECK|BINDING_CHECK|REQUIRED_REPAIR|DOCUMENT_ASSIGNMENT|SNAPSHOT_MAP)' \
    "$DETAILS" || true

  if [ "$REPAIR" = "true" ]; then
    echo "R46_R14_GPU_CONTINUATION_EXECUTION_SAFETY_READY=false"
    echo "NEXT=R46_R14_R2_R3_R2_PATCH_CONTINUATION_RUNNER_HISTORICAL_SNAPSHOT_OVERLAY_AND_PER_ROOT_WORKPLAN_BINDING"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R1_STATUS=PASS"
  else
    echo "R46_R14_GPU_CONTINUATION_EXECUTION_SAFETY_READY=false"
    echo "NEXT=R46_R14_R2_R3_R1_R1_READ_ONLY_INSPECT_EXACT_RESTORE_DATAFLOW"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R1_STATUS=FAIL"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$REPAIR" = "true" ]
