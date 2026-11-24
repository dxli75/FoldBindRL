#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_real_restored_tree_exact_duplicate_guard_${STAMP}"
REPORT="$OUT/r46_r13_r3_r1_r4_r2_real_tree_guard.json"
DETAILS="$OUT/r46_r13_r3_r1_r4_r2_real_tree_guard.txt"
PYERR="$OUT/python.stderr.log"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_IDENTITY="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R3_R2_audit_persisted_guard_and_event_construction_*/r46_r13_r3_r1_r3_event_guard.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R12_original_provenance_backed_pair_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_REMAINING="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*/r46_r13_r3_r1_result.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9R1_DIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R9_R1_first_real_mcts_portfolio_terminal_evaluation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_IDENTITY" ] || fail 2 "R46_R13_R3_R1_R3_R2_REPORT_NOT_FOUND"
[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_REMAINING" ] || fail 2 "R46_R13_REMAINING_ROUTE_RESULT_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_RESOLVER_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9R1_DIR/lineage.json" ] || fail 2 "R46_R9_R1_LINEAGE_NOT_FOUND"

R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R12_PREP="$LATEST_R12/preflight_inputs.json"
R9_RESOLVER="$(
  grep '^RESOLVER=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"

for f in "$R3_POST" "$R12_PREP" "$R9_RESOLVER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$LATEST_IDENTITY" \
  "$R3_POST" \
  "$R12_PREP" \
  "$LATEST_REMAINING" \
  "$LATEST_R9R1_DIR/lineage.json" \
  "$R9_RESOLVER" \
  >"$REPORT" 2>"$PYERR" <<'PY'
from __future__ import annotations

import hashlib
import importlib
import inspect
import json
import math
import pathlib
import sys
from collections import deque
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
IDENTITY=pathlib.Path(sys.argv[2]).resolve()
R3_POST=pathlib.Path(sys.argv[3]).resolve()
R12_PREP=pathlib.Path(sys.argv[4]).resolve()
REMAINING=pathlib.Path(sys.argv[5]).resolve()
LINEAGE=pathlib.Path(sys.argv[6]).resolve()
R9_RESOLVER=pathlib.Path(sys.argv[7]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.interleaved_native_backup_commit import (
    commands_from_terminal_evaluations,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.on_demand_terminal_replay import (
    OnDemandTerminalPackingReplayer,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
from foldbindrl.mcts import multi_root_native_terminal as multi_mod
from foldbindrl.mcts import native_terminal_microbatch as micro_mod

def raw_obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def load_dynamic(path:pathlib.Path):
    raw=raw_obj(path)
    contract=raw.get("contract")
    if not isinstance(contract,str) or not contract:
        raise RuntimeError(f"artifact contract absent: {path}")
    return load_content_addressed(path,contract)

def walk(obj:Any):
    if isinstance(obj,dict):
        yield obj
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj,list):
        for value in obj:
            yield from walk(value)

def semantic_records(doc:Any,key:str,value:str):
    return [
        row for row in walk(doc)
        if isinstance(row,dict) and str(row.get(key,""))==value
    ]

def one_semantic(rows,keys,label):
    if not rows:
        raise RuntimeError(f"{label} not found")
    first=rows[0]
    for row in rows[1:]:
        if any(row.get(k)!=first.get(k) for k in keys):
            raise RuntimeError(f"{label} semantically ambiguous")
    return first

def node_id(node):
    for name in ("node_id","id"):
        try:
            value=getattr(node,name)
        except Exception:
            continue
        if isinstance(value,str) and value:
            return value
    state=getattr(node,"state",None)
    if state is not None:
        for name in ("node_id","id"):
            value=getattr(state,name,None)
            if isinstance(value,str) and value:
                return value
    return None

def child_objects(node):
    children=getattr(node,"children",None)
    if isinstance(children,dict):
        return list(children.values())
    if isinstance(children,(list,tuple,set)):
        return list(children)
    return []

def collect_nodes(tree):
    found={}
    for name in dir(tree):
        if name.startswith("__"):
            continue
        try:
            value=getattr(tree,name)
        except Exception:
            continue
        if isinstance(value,dict):
            for item in value.values():
                nid=node_id(item)
                if nid:
                    found[nid]=item
    roots=[]
    for name in ("root","_root"):
        try:
            root=getattr(tree,name)
        except Exception:
            root=None
        if root is not None:
            roots.append(root)
    queue=deque(roots)
    seen=set()
    while queue:
        node=queue.popleft()
        if id(node) in seen:
            continue
        seen.add(id(node))
        nid=node_id(node)
        if nid:
            found[nid]=node
        queue.extend(child_objects(node))
    return found

def tree_state_signature(tree):
    nodes=collect_nodes(tree)
    stats={}
    for nid,node in sorted(nodes.items()):
        visits=getattr(node,"visits",None)
        value_sum=getattr(node,"value_sum",None)
        stats[nid]={
            "visits":int(visits) if isinstance(visits,int) else visits,
            "value_sum":float(value_sum)
                if isinstance(value_sum,(int,float)) else value_sum,
        }
    applied=sorted(str(x) for x in getattr(tree,"applied_terminal_event_ids",set()))
    task=getattr(tree,"task",None)
    if isinstance(task,dict):
        task_identity={
            "task_id":task.get("task_id"),
            "root_id":task.get("root_id"),
            "context_id":task.get("context_id"),
        }
    else:
        task_identity=repr(task)
    return {
        "nodes":stats,
        "applied_terminal_event_ids":applied,
        "task_identity":task_identity,
    }

identity=raw_obj(IDENTITY)
r3=raw_obj(R3_POST)
r12=raw_obj(R12_PREP)
remaining=raw_obj(REMAINING)
lineage=raw_obj(LINEAGE)
resolver=raw_obj(R9_RESOLVER)

if identity.get("classification") != \
   "REMATERIALIZED_TERMINAL_CREATES_DISTINCT_EVENT_ID_PERSISTED_GUARD_IS_IDENTITY_EXACT":
    raise RuntimeError("identity audit classification differs")
if not remaining.get("remaining_four_no_write_ready"):
    raise RuntimeError("remaining-four no-write route is not ready")

persisted_event_id=str(identity["persisted_event_id"])
selected_root=str(r3["selected_root_id"])
persisted_snapshot_path=pathlib.Path(r3["selected_output_snapshot_path"]).resolve()
persisted_receipt_path=pathlib.Path(r3["receipt_path"]).resolve()

terminal_value=(
    r12.get("single_event_terminal")
    or r12.get("single_event_terminal_path")
)
if not terminal_value:
    raise RuntimeError("R12 exact terminal path absent")
original_terminal_path=pathlib.Path(terminal_value).resolve()

for path in (
    persisted_snapshot_path,persisted_receipt_path,original_terminal_path
):
    if not path.exists():
        raise RuntimeError(f"required artifact missing: {path}")

persisted_snapshot_path,persisted_snapshot=load_dynamic(persisted_snapshot_path)
persisted_receipt_path,persisted_receipt=load_dynamic(persisted_receipt_path)
original_terminal_path,terminal=load_dynamic(original_terminal_path)

if original_terminal_path.stem != str(identity["original_terminal_sha256"]):
    raise RuntimeError("original terminal SHA differs from identity audit")

applied_snapshot=[
    str(x) for x in persisted_snapshot.get("applied_terminal_event_ids",[])
]
if persisted_event_id not in applied_snapshot:
    raise RuntimeError("persisted exact event absent from persisted snapshot")

receipt_events=[str(x) for x in persisted_receipt.get("event_ids",[])]
if receipt_events != [persisted_event_id]:
    raise RuntimeError(f"persisted receipt event IDs differ: {receipt_events}")

decisions=terminal.get("decisions")
if not isinstance(decisions,list) or len(decisions)!=1:
    raise RuntimeError("original terminal must contain exactly one decision")
decision=decisions[0]
if str(decision.get("root_id"))!=selected_root:
    raise RuntimeError("original terminal selected root differs")

task_id=str(decision["task_id"])
context_id=str(decision["context_id"])
path_ids=[str(x) for x in decision["search_path_node_ids"]]

# Reconstruct the exact persisted production command.
commands=commands_from_terminal_evaluations(
    terminal,
    terminal_evaluation_sha256=original_terminal_path.stem,
)
if isinstance(commands,(list,tuple)):
    command_list=list(commands)
else:
    command_list=[commands]
if len(command_list)!=1:
    raise RuntimeError(f"exact command count={len(command_list)}")
command=command_list[0]
cmd=command.to_dict() if hasattr(command,"to_dict") else dict(command.__dict__)
event=cmd.get("event")
if not isinstance(event,dict):
    raise RuntimeError("exact command event mapping absent")
reconstructed_event_id=str(event["event_id"])
if reconstructed_event_id!=persisted_event_id:
    raise RuntimeError(
        "reconstructed exact event does not equal persisted event: "
        f"{reconstructed_event_id} != {persisted_event_id}"
    )

# Reconstruct the exact physical packing provider used by the persisted tree.
required_resolver_keys=(
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "rotamer_index_artifact",
    "geometry_audit",
    "scaffold_root",
    "receptor",
    "historical_candidate_limit",
    "historical_cumulative_probability",
    "provider_id",
)
missing=[key for key in required_resolver_keys if key not in resolver]
if missing:
    raise RuntimeError("R9 resolver missing keys: "+",".join(missing))

replayer=OnDemandTerminalPackingReplayer(
    project_root=P,
    context_artifact=pathlib.Path(resolver["context_artifact"]).resolve(),
    verified_context_artifact=pathlib.Path(
        resolver["verified_context_artifact"]
    ).resolve(),
    field_artifact=pathlib.Path(resolver["field_artifact"]).resolve(),
    rotamer_index_artifact=pathlib.Path(
        resolver["rotamer_index_artifact"]
    ).resolve(),
    geometry_audit=pathlib.Path(resolver["geometry_audit"]).resolve(),
    scaffold_root=pathlib.Path(resolver["scaffold_root"]).resolve(),
    receptor=pathlib.Path(resolver["receptor"]).resolve(),
    candidate_limit=int(resolver["historical_candidate_limit"]),
    cumulative_probability=float(
        resolver["historical_cumulative_probability"]
    ),
)
packing_provider=replayer.provider
physical_provider_id=str(packing_provider.provider_id)
if physical_provider_id != str(resolver["provider_id"]):
    raise RuntimeError("physical provider ID differs from R9 authority")
snapshot_provider_id=str(persisted_snapshot.get("packing_provider_id") or "")
if snapshot_provider_id != physical_provider_id:
    raise RuntimeError(
        "persisted snapshot packing provider differs: "
        f"{snapshot_provider_id} != {physical_provider_id}"
    )

static_geometry_resolver=StaticGeometryResolver(
    project_root=P,
    context_artifact=pathlib.Path(resolver["context_artifact"]).resolve(),
    verified_context_artifact=pathlib.Path(
        resolver["verified_context_artifact"]
    ).resolve(),
    field_artifact=pathlib.Path(resolver["field_artifact"]).resolve(),
    scaffold_root=pathlib.Path(resolver["scaffold_root"]).resolve(),
    receptor_path=pathlib.Path(resolver["receptor"]).resolve(),
)
static_geometry=static_geometry_resolver.resolve(context_id)
if static_geometry is None:
    raise RuntimeError("static geometry resolution returned None")
geometry_fingerprint=str(
    getattr(static_geometry,"geometry_fingerprint","") or ""
)
if not geometry_fingerprint:
    raise RuntimeError("static geometry fingerprint absent")

# Resolve source-bound primary workplan from the PERSISTED snapshot itself.
search_workplan_sha=str(persisted_snapshot["search_workplan_sha256"])
checkpoint_sha=str(persisted_snapshot["checkpoint_sha256"])
original_workplan_path=pathlib.Path(r12["original_workplan"]).resolve()
if original_workplan_path.stem != search_workplan_sha:
    raise RuntimeError(
        "R12 original workplan differs from persisted snapshot binding"
    )
original_workplan_path,workplan=load_dynamic(original_workplan_path)
task=one_semantic(
    semantic_records(workplan,"task_id",task_id),
    ("task_id","root_id","context_id"),
    "primary search task",
)
if str(task.get("root_id"))!=selected_root:
    raise RuntimeError("task/root identity differs")

# Reuse exact packing-root + verified-context authority from the R9 lineage.
packing_root_path=pathlib.Path(lineage["packing_root_artifact"]).resolve()
verified_path=pathlib.Path(lineage["verified_context_artifact"]).resolve()
packing_root_path,packing_roots=load_dynamic(packing_root_path)
verified_path,verified_collection=load_dynamic(verified_path)

root_record=one_semantic(
    semantic_records(packing_roots,"root_id",selected_root),
    ("root_id","context_id","sequence"),
    "packing root record",
)
verified_record=one_semantic(
    semantic_records(verified_collection,"context_id",context_id),
    ("context_id",),
    "verified context record",
)

# Probe both restore modes, exactly as R46_R12_R8 did. Require at least one
# complete real PackingPUCTTree restore containing the exact terminal path.
restore_results=[]
successful_modes=[]

def restore_mode(mode,verified_arg):
    try:
        tree=restore_tree(
            persisted_snapshot,
            task=task,
            root_record=root_record,
            verified_context=verified_arg,
            expected_search_workplan_sha256=search_workplan_sha,
            expected_checkpoint_sha256=checkpoint_sha,
            packing_provider=packing_provider,
            static_geometry=static_geometry,
        )
        if not isinstance(tree,PackingPUCTTree):
            raise RuntimeError("restore_tree did not return PackingPUCTTree")
        nodes=collect_nodes(tree)
        missing_nodes=[nid for nid in path_ids if nid not in nodes]
        if persisted_event_id not in {
            str(x) for x in getattr(tree,"applied_terminal_event_ids",set())
        }:
            raise RuntimeError("restored tree lost persisted applied event ID")
        row={
            "mode":mode,
            "status":"PASS" if not missing_nodes else "PATH_INCOMPLETE",
            "node_count":len(nodes),
            "missing_path_node_ids":missing_nodes,
            "error":None,
        }
        restore_results.append(row)
        if not missing_nodes:
            successful_modes.append(mode)
        return tree if not missing_nodes else None
    except Exception as exc:
        restore_results.append({
            "mode":mode,
            "status":"FAIL",
            "node_count":0,
            "missing_path_node_ids":[],
            "error":f"{type(exc).__name__}:{exc}",
        })
        return None

probe_record_tree=restore_mode("CONTEXT_RECORD",verified_record)
probe_collection_tree=restore_mode("CONTEXT_COLLECTION",verified_collection)

if not successful_modes:
    raise RuntimeError(
        "no real persisted-tree restore mode succeeded: "
        +json.dumps(restore_results,sort_keys=True)
    )

# If both restore modes succeed, they must be state-equivalent.
if probe_record_tree is not None and probe_collection_tree is not None:
    if tree_state_signature(probe_record_tree) != tree_state_signature(probe_collection_tree):
        raise RuntimeError("persisted-tree restore modes are not state-equivalent")

selected_restore_mode=(
    "CONTEXT_RECORD"
    if probe_record_tree is not None
    else "CONTEXT_COLLECTION"
)
selected_verified_arg=(
    verified_record
    if selected_restore_mode=="CONTEXT_RECORD"
    else verified_collection
)

def fresh_tree():
    tree=restore_tree(
        persisted_snapshot,
        task=task,
        root_record=root_record,
        verified_context=selected_verified_arg,
        expected_search_workplan_sha256=search_workplan_sha,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=packing_provider,
        static_geometry=static_geometry,
    )
    if not isinstance(tree,PackingPUCTTree):
        raise RuntimeError("fresh restore did not return PackingPUCTTree")
    return tree

duplicate_tokens=("duplicate","already","applied")

def call_guard(name,fn):
    tree=fresh_tree()
    before=tree_state_signature(tree)
    try:
        returned=fn(tree,[command])
    except Exception as exc:
        after=tree_state_signature(tree)
        message=str(exc)
        lower=message.lower()
        duplicate_rejected=(
            any(tok in lower for tok in duplicate_tokens)
            and before==after
        )
        return {
            "name":name,
            "raised":True,
            "exception_type":type(exc).__name__,
            "exception_message":message,
            "duplicate_rejected":duplicate_rejected,
            "state_unchanged":before==after,
            "before_applied_ids":before["applied_terminal_event_ids"],
            "after_applied_ids":after["applied_terminal_event_ids"],
        }
    else:
        after=tree_state_signature(tree)
        return {
            "name":name,
            "raised":False,
            "exception_type":None,
            "exception_message":None,
            "duplicate_rejected":False,
            "state_unchanged":before==after,
            "before_applied_ids":before["applied_terminal_event_ids"],
            "after_applied_ids":after["applied_terminal_event_ids"],
            "returned":repr(returned),
        }

preflight=getattr(multi_mod,"_preflight_group")
multi_apply=getattr(multi_mod,"apply_native_terminal_microbatch")
single_apply=getattr(micro_mod,"apply_native_terminal_microbatch")

guard_results=[
    call_guard("multi_root._preflight_group",preflight),
    call_guard("multi_root.apply_native_terminal_microbatch",multi_apply),
    call_guard("native_terminal_microbatch.apply_native_terminal_microbatch",single_apply),
]

all_duplicate_rejected=all(row["duplicate_rejected"] for row in guard_results)
all_states_unchanged=all(row["state_unchanged"] for row in guard_results)

# Confirm persisted files remain untouched.
snapshot_reloaded=raw_obj(persisted_snapshot_path)
receipt_reloaded=raw_obj(persisted_receipt_path)
persisted_files_unchanged=(
    persisted_event_id in [
        str(x) for x in snapshot_reloaded.get("applied_terminal_event_ids",[])
    ]
    and [str(x) for x in receipt_reloaded.get("event_ids",[])]
        == [persisted_event_id]
)

remaining_result=remaining.get("remaining_probe_result") or {}
remaining_ready=bool(remaining.get("remaining_four_no_write_ready"))

proven=(
    reconstructed_event_id==persisted_event_id
    and all_duplicate_rejected
    and all_states_unchanged
    and persisted_files_unchanged
    and remaining_ready
    and remaining_result.get("status")=="PASS"
    and remaining_result.get("terminal_event_count")==4
)

report={
    "contract":"r46-r13-r3-r1-r4-r2-real-restored-tree-exact-duplicate-guard-v1",
    "audit_mode":"REAL_RESTORED_TREE_IN_MEMORY_NO_PERSISTENT_WRITE",
    "persisted_event_id":persisted_event_id,
    "reconstructed_exact_event_id":reconstructed_event_id,
    "exact_event_identity_matches":
        reconstructed_event_id==persisted_event_id,
    "persisted_snapshot":str(persisted_snapshot_path),
    "persisted_snapshot_sha256":persisted_snapshot_path.stem,
    "persisted_receipt":str(persisted_receipt_path),
    "persisted_receipt_sha256":persisted_receipt_path.stem,
    "original_terminal":str(original_terminal_path),
    "original_terminal_sha256":original_terminal_path.stem,
    "original_workplan":str(original_workplan_path),
    "original_workplan_sha256":original_workplan_path.stem,
    "physical_packing_provider_id":physical_provider_id,
    "snapshot_packing_provider_id":snapshot_provider_id,
    "static_geometry_context_id":context_id,
    "static_geometry_fingerprint":geometry_fingerprint,
    "restore_probe_results":restore_results,
    "successful_restore_modes":successful_modes,
    "selected_restore_mode":selected_restore_mode,
    "guard_results":guard_results,
    "all_duplicate_rejected":all_duplicate_rejected,
    "all_in_memory_states_unchanged":all_states_unchanged,
    "persisted_files_unchanged":persisted_files_unchanged,
    "remaining_four_no_write_ready":remaining_ready,
    "remaining_four_status":remaining_result.get("status"),
    "remaining_four_terminal_event_count":
        remaining_result.get("terminal_event_count"),
    "remaining_four_updated_root_count":
        remaining_result.get("updated_root_count"),
    "exact_persisted_duplicate_guard_proven":proven,
    "source_modified":False,
    "cache_modified":False,
    "tree_modified":False,
    "ledger_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY
PY_RC=$?
set -e

if [ "$PY_RC" -ne 0 ]; then
  echo "CLASSIFICATION=R46_R13_R3_R1_R4_R2_REAL_RESTORED_TREE_GUARD_AUDIT_FAILED"
  echo "AUDIT_MODE=REAL_RESTORED_TREE_IN_MEMORY_NO_PERSISTENT_WRITE"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "PYTHON_RC=$PY_RC"
  echo "NEXT=R46_R13_R3_R1_R4_R3_READ_ONLY_AUDIT_REAL_RESTORE_OR_GUARD_FAILURE"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2_STATUS=FAIL"
  echo "PYTHON_STDERR=$PYERR"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
  exit "$PY_RC"
fi

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("PERSISTED_EVENT_ID="+d["persisted_event_id"])
print("RECONSTRUCTED_EXACT_EVENT_ID="+d["reconstructed_exact_event_id"])
print(
    "EXACT_EVENT_IDENTITY_MATCHES="
    +str(bool(d["exact_event_identity_matches"])).lower()
)
print("PERSISTED_SNAPSHOT_SHA256="+d["persisted_snapshot_sha256"])
print("PERSISTED_RECEIPT_SHA256="+d["persisted_receipt_sha256"])
print("ORIGINAL_TERMINAL_SHA256="+d["original_terminal_sha256"])
print("ORIGINAL_WORKPLAN_SHA256="+d["original_workplan_sha256"])
print("PACKING_PROVIDER_ID="+d["physical_packing_provider_id"])
print("STATIC_GEOMETRY_CONTEXT_ID="+d["static_geometry_context_id"])
print("STATIC_GEOMETRY_FINGERPRINT="+d["static_geometry_fingerprint"])
print("SELECTED_RESTORE_MODE="+d["selected_restore_mode"])
print("SUCCESSFUL_RESTORE_MODES="+",".join(d["successful_restore_modes"]))
print(
    "ALL_DUPLICATE_REJECTED="
    +str(bool(d["all_duplicate_rejected"])).lower()
)
print(
    "ALL_IN_MEMORY_STATES_UNCHANGED="
    +str(bool(d["all_in_memory_states_unchanged"])).lower()
)
print(
    "PERSISTED_FILES_UNCHANGED="
    +str(bool(d["persisted_files_unchanged"])).lower()
)
print(
    "REMAINING_FOUR_NO_WRITE_READY="
    +str(bool(d["remaining_four_no_write_ready"])).lower()
)
print("REMAINING_FOUR_STATUS="+str(d["remaining_four_status"]))
print(
    "REMAINING_FOUR_TERMINAL_EVENT_COUNT="
    +str(d["remaining_four_terminal_event_count"])
)
print(
    "REMAINING_FOUR_UPDATED_ROOT_COUNT="
    +str(d["remaining_four_updated_root_count"])
)
print(
    "EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN="
    +str(bool(d["exact_persisted_duplicate_guard_proven"])).lower()
)

for row in d["restore_probe_results"]:
    print(
        "RESTORE_PROBE "
        f"mode={row['mode']} status={row['status']} "
        f"node_count={row['node_count']} "
        f"missing_path_nodes={','.join(row['missing_path_node_ids'])} "
        f"error={row['error']}"
    )

for row in d["guard_results"]:
    print(
        "GUARD_RESULT "
        f"name={row['name']} "
        f"raised={str(bool(row['raised'])).lower()} "
        f"duplicate_rejected={str(bool(row['duplicate_rejected'])).lower()} "
        f"state_unchanged={str(bool(row['state_unchanged'])).lower()} "
        f"type={row.get('exception_type')} "
        f"message={json.dumps(row.get('exception_message'))}"
    )
PY

PROVEN="$(
  grep '^EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
REM_READY="$(
  grep '^REMAINING_FOUR_NO_WRITE_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  if [ "$PROVEN" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_R1_R4_R2_REAL_RESTORED_TREE_EXACT_DUPLICATE_GUARD_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_R1_R4_R2_REAL_RESTORED_TREE_EXACT_DUPLICATE_GUARD_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=REAL_RESTORED_TREE_IN_MEMORY_NO_PERSISTENT_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PERSISTED_EVENT_ID|RECONSTRUCTED_EXACT_EVENT_ID|EXACT_EVENT_IDENTITY_MATCHES|PERSISTED_SNAPSHOT_SHA256|PERSISTED_RECEIPT_SHA256|ORIGINAL_TERMINAL_SHA256|ORIGINAL_WORKPLAN_SHA256|PACKING_PROVIDER_ID|STATIC_GEOMETRY_CONTEXT_ID|STATIC_GEOMETRY_FINGERPRINT|SELECTED_RESTORE_MODE|SUCCESSFUL_RESTORE_MODES|ALL_DUPLICATE_REJECTED|ALL_IN_MEMORY_STATES_UNCHANGED|PERSISTED_FILES_UNCHANGED|REMAINING_FOUR_NO_WRITE_READY|REMAINING_FOUR_STATUS|REMAINING_FOUR_TERMINAL_EVENT_COUNT|REMAINING_FOUR_UPDATED_ROOT_COUNT|EXACT_PERSISTED_DUPLICATE_GUARD_PROVEN|RESTORE_PROBE|GUARD_RESULT)' \
    "$DETAILS" || true

  if [ "$PROVEN" = "true" ] && [ "$REM_READY" = "true" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_R2_EXECUTE_REMAINING_FOUR_EVENTS_PERSISTENT_EXACTLY_ONCE_WRITE_ON_CONTINUATION_WAVE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2_STATUS=PASS"
  else
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R4_R3_READ_ONLY_AUDIT_REAL_RESTORE_OR_GUARD_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2_STATUS=FAIL"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "PYTHON_STDERR=$PYERR"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$PROVEN" = "true" ] && [ "$REM_READY" = "true" ]
