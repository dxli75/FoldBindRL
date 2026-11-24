#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_first_persistent_single_event_write_${STAMP}"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
POST="$OUT/r46_r13_r3_post_write_audit.json"
DETAILS="$OUT/r46_r13_r3_post_write_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R12_original_provenance_backed_pair_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

R12_RESULT="$LATEST_R12/r46_r13_r2_r12_result.json"
R12_ENV="$LATEST_R12/preflight.env"
R12_PREP="$LATEST_R12/preflight_inputs.json"
BASE_ENV="$LATEST_R1/preflight.env"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$R12_RESULT" "$R12_ENV" "$R12_PREP" "$BASE_ENV" "$COMMIT_SCRIPT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

# R12 is the final mandatory safety gate.
"$PYTHON" - "$R12_RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("official_no_write_preflight_ready"):
    raise SystemExit("R46_R13_R2_R12 not ready")
r=d.get("entrypoint_result") or {}
required={
    "status": r.get("status")=="PASS",
    "root_count": r.get("root_count")==10,
    "updated_root_count": r.get("updated_root_count")==1,
    "backed_root_task_count": r.get("backed_root_task_count")==2,
    "terminal_event_count": r.get("terminal_event_count")==1,
    "duplicate_retry_rejected": r.get("duplicate_retry_rejected") is True,
    "exactly_once_backup_status": r.get("exactly_once_backup_status")=="COMPLETE",
    "same_run_q_visit_update_status": r.get("same_run_q_visit_update_status")=="COMPLETE",
    "next_wave_status": r.get("next_wave_status")=="READY",
}
bad=[k for k,v in required.items() if not v]
if bad:
    raise SystemExit("R12 safety gate fields differ: "+",".join(bad))
if not d.get("production_cache_manifest_unchanged"):
    raise SystemExit("R12 production cache manifest changed")
if not all(d.get("immutable_inputs_unchanged",{}).values()):
    raise SystemExit("R12 immutable inputs changed")
PY

# Load exact R12 inputs and full physical provider/static geometry runtime args.
# shellcheck disable=SC1090
source "$BASE_ENV"
# shellcheck disable=SC1090
source "$R12_ENV"

required_vars=(
  PROJECT_ROOT
  ORIGINAL_WAVE
  ORIGINAL_WORKPLAN
  BACKED_WORKPLAN
  BACKED_COMMIT
  SINGLE_EVENT_TERMINAL
  SINGLE_EVENT_TERMINAL_SHA256
  SELECTED_ROOT
  SELECTED_SNAPSHOT
  SELECTED_CANDIDATE
  SELECTED_BACKUP_VALUE
  PACKING_ROOT_ARTIFACT
  CONTEXT_ARTIFACT
  VERIFIED_CONTEXT_ARTIFACT
  FIELD_ARTIFACT
  ROTAMER_INDEX_ARTIFACT
  GEOMETRY_AUDIT
  SCAFFOLD_ROOT
  RECEPTOR
  ON_DEMAND_CANDIDATE_LIMIT
  ON_DEMAND_CUMULATIVE_PROBABILITY
)
for var_name in "${required_vars[@]}"; do
  if [ -z "${!var_name:-}" ]; then
    fail 2 "WRITE_RUNTIME_VARIABLE_MISSING:$var_name"
  fi
done

# Freeze production cache manifests and immutable input hashes immediately
# before the one and only --write invocation.
"$PYTHON" - "$PROJECT" "$OUT/before_state.json" \
  "$ORIGINAL_WAVE" "$ORIGINAL_WORKPLAN" "$BACKED_WORKPLAN" "$BACKED_COMMIT" \
  "$SINGLE_EVENT_TERMINAL" "$SELECTED_SNAPSHOT" "$R12_RESULT" <<'PY'
import hashlib,json,pathlib,sys

P=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()
original_wave=pathlib.Path(sys.argv[3]).resolve()
original_workplan=pathlib.Path(sys.argv[4]).resolve()
backed_workplan=pathlib.Path(sys.argv[5]).resolve()
backed_commit=pathlib.Path(sys.argv[6]).resolve()
single_terminal=pathlib.Path(sys.argv[7]).resolve()
selected_snapshot=str(sys.argv[8])
r12_result=pathlib.Path(sys.argv[9]).resolve()

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def manifest(root):
    rows=[]
    if root.exists():
        for path in sorted(root.glob("*.json")):
            rows.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "size":path.stat().st_size,
            })
    return rows

source_snapshot=P/"cache/interleaved_mcts_tree_snapshots"/f"{selected_snapshot}.json"
if not source_snapshot.exists():
    raise SystemExit("selected source snapshot missing")

r12=json.load(open(r12_result))
r12_entry=r12.get("entrypoint_result") or {}
event_ids=r12_entry.get("event_ids")
if event_ids is not None:
    if not isinstance(event_ids,list) or len(event_ids)!=1:
        raise SystemExit("R12 event_ids is not exactly one event")

state={
    "tree_manifest":manifest(P/"cache/interleaved_mcts_tree_snapshots"),
    "commit_manifest":manifest(P/"cache/interleaved_native_terminal_backup_commits"),
    "immutable_inputs":{
        "original_wave":{"path":str(original_wave),"sha256":sha(original_wave)},
        "original_workplan":{"path":str(original_workplan),"sha256":sha(original_workplan)},
        "backed_workplan":{"path":str(backed_workplan),"sha256":sha(backed_workplan)},
        "backed_commit":{"path":str(backed_commit),"sha256":sha(backed_commit)},
        "single_event_terminal":{"path":str(single_terminal),"sha256":sha(single_terminal)},
        "source_snapshot":{"path":str(source_snapshot),"sha256":sha(source_snapshot)},
    },
    "r12_event_ids":event_ids,
}
out.write_text(json.dumps(state,indent=2,sort_keys=True)+"\n")
PY

# ---------------- ONE AND ONLY PRODUCTION WRITE ----------------
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$ORIGINAL_WAVE" \
  --search-workplan "$ORIGINAL_WORKPLAN" \
  --backed-root-workplan "$BACKED_WORKPLAN" \
  --backed-root-commit "$BACKED_COMMIT" \
  --terminal-evaluations "$SINGLE_EVENT_TERMINAL" \
  --packing-root-artifact "$PACKING_ROOT_ARTIFACT" \
  --context-artifact "$CONTEXT_ARTIFACT" \
  --verified-context-artifact "$VERIFIED_CONTEXT_ARTIFACT" \
  --field-artifact "$FIELD_ARTIFACT" \
  --rotamer-index-artifact "$ROTAMER_INDEX_ARTIFACT" \
  --geometry-audit "$GEOMETRY_AUDIT" \
  --scaffold-root "$SCAFFOLD_ROOT" \
  --receptor "$RECEPTOR" \
  --on-demand-candidate-limit "$ON_DEMAND_CANDIDATE_LIMIT" \
  --on-demand-cumulative-probability "$ON_DEMAND_CUMULATIVE_PROBABILITY" \
  --expected-event-count 1 \
  --write \
  >"$RUN_STDOUT" 2>"$RUN_STDERR"
WRITE_RC=$?
set -e
# --------------------------------------------------------------

# Never retry the write in this script. Audit exactly what changed.
"$PYTHON" - \
  "$PROJECT" "$OUT/before_state.json" "$RUN_STDOUT" "$RUN_STDERR" \
  "$WRITE_RC" "$SELECTED_ROOT" "$SELECTED_SNAPSHOT" "$SELECTED_CANDIDATE" \
  "$SELECTED_BACKUP_VALUE" "$SINGLE_EVENT_TERMINAL_SHA256" \
  >"$POST" <<'PY'
from __future__ import annotations

import hashlib
import json
import math
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
before_path=pathlib.Path(sys.argv[2]).resolve()
stdout_path=pathlib.Path(sys.argv[3]).resolve()
stderr_path=pathlib.Path(sys.argv[4]).resolve()
write_rc=int(sys.argv[5])
selected_root=str(sys.argv[6])
source_snapshot_sha=str(sys.argv[7])
selected_candidate=str(sys.argv[8])
backup_value=float(sys.argv[9])
terminal_sha=str(sys.argv[10])

before=json.load(open(before_path))
stdout=stdout_path.read_text(encoding="utf-8",errors="ignore")
stderr=stderr_path.read_text(encoding="utf-8",errors="ignore")

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def manifest(root:pathlib.Path):
    rows=[]
    if root.exists():
        for path in sorted(root.glob("*.json")):
            rows.append({
                "path":str(path.resolve()),
                "sha256":sha(path),
                "size":path.stat().st_size,
            })
    return rows

def keyed(rows):
    return {row["path"]:row for row in rows}

tree_after=manifest(P/"cache/interleaved_mcts_tree_snapshots")
commit_after=manifest(P/"cache/interleaved_native_terminal_backup_commits")

tree_before=before["tree_manifest"]
commit_before=before["commit_manifest"]

tb=keyed(tree_before); ta=keyed(tree_after)
cb=keyed(commit_before); ca=keyed(commit_after)

new_tree_paths=sorted(set(ta)-set(tb))
new_commit_paths=sorted(set(ca)-set(cb))
removed_tree_paths=sorted(set(tb)-set(ta))
removed_commit_paths=sorted(set(cb)-set(ca))
changed_existing_tree_paths=sorted(
    p for p in set(tb)&set(ta) if tb[p]["sha256"]!=ta[p]["sha256"]
)
changed_existing_commit_paths=sorted(
    p for p in set(cb)&set(ca) if cb[p]["sha256"]!=ca[p]["sha256"]
)

# Parse final official JSON line.
official=None
for line in reversed([x.strip() for x in stdout.splitlines() if x.strip()]):
    try:
        value=json.loads(line)
    except Exception:
        continue
    if isinstance(value,dict):
        official=value
        break
r=official or {}

# Immutable input files must remain byte-identical.
immutable_unchanged={}
for label,row in before["immutable_inputs"].items():
    path=pathlib.Path(row["path"])
    immutable_unchanged[label]=(
        path.exists() and sha(path)==row["sha256"]
    )

# Exactly one new persistent commit receipt and one new selected-root snapshot
# are expected from a one-event / one-updated-root write.
new_commit_docs=[]
for p in new_commit_paths:
    try:
        d=json.load(open(p))
    except Exception:
        d=None
    new_commit_docs.append((p,d))

valid_receipts=[
    (p,d) for p,d in new_commit_docs
    if isinstance(d,dict)
    and d.get("contract")=="interleaved-native-terminal-backup-commit-v1"
]
receipt_path=valid_receipts[0][0] if len(valid_receipts)==1 else None
receipt=valid_receipts[0][1] if len(valid_receipts)==1 else None

new_tree_docs=[]
for p in new_tree_paths:
    try:
        d=json.load(open(p))
    except Exception:
        d=None
    new_tree_docs.append((p,d))

def recursive_strings(x:Any):
    vals=[]
    if isinstance(x,dict):
        for v in x.values():
            vals.extend(recursive_strings(v))
    elif isinstance(x,list):
        for v in x:
            vals.extend(recursive_strings(v))
    elif isinstance(x,str):
        vals.append(x)
    return vals

def root_ids(doc:Any):
    vals=set()
    def rec(x):
        if isinstance(x,dict):
            if x.get("root_id"):
                vals.add(str(x["root_id"]))
            for v in x.values():
                rec(v)
        elif isinstance(x,list):
            for v in x:
                rec(v)
    rec(doc)
    return vals

selected_new_snapshots=[
    (p,d) for p,d in new_tree_docs
    if isinstance(d,dict) and selected_root in root_ids(d)
]
selected_output_snapshot_path=(
    selected_new_snapshots[0][0]
    if len(selected_new_snapshots)==1 else None
)
selected_output_snapshot=(
    selected_new_snapshots[0][1]
    if len(selected_new_snapshots)==1 else None
)

# Resolve event ID from receipt or official result.
def get_event_ids(doc):
    if not isinstance(doc,dict):
        return None
    v=doc.get("event_ids")
    if isinstance(v,list):
        return [str(x) for x in v]
    return None

event_ids=get_event_ids(receipt) or get_event_ids(r) or before.get("r12_event_ids")
if event_ids is not None:
    event_ids=[str(x) for x in event_ids]

# Persistent snapshot event guard.
applied_ids=None
source_backup_count=None
output_backup_count=None
source_doc=json.load(open(P/"cache/interleaved_mcts_tree_snapshots"/f"{source_snapshot_sha}.json"))

if isinstance(selected_output_snapshot,dict):
    v=selected_output_snapshot.get("applied_terminal_event_ids")
    if isinstance(v,list):
        applied_ids=[str(x) for x in v]
    if isinstance(selected_output_snapshot.get("native_terminal_backup_count"),int):
        output_backup_count=selected_output_snapshot["native_terminal_backup_count"]

if isinstance(source_doc.get("native_terminal_backup_count"),int):
    source_backup_count=source_doc["native_terminal_backup_count"]

event_persisted=(
    event_ids is not None
    and len(event_ids)==1
    and applied_ids is not None
    and event_ids[0] in applied_ids
)
backup_count_increment_exact=(
    source_backup_count is not None
    and output_backup_count is not None
    and output_backup_count==source_backup_count+1
)

# Attempt direct serialized node-stat audit if snapshot JSON exposes
# node_id + visits + value_sum dictionaries.
def collect_node_stats(doc:Any):
    stats={}
    def rec(x):
        if isinstance(x,dict):
            node_id=x.get("node_id")
            if (
                isinstance(node_id,str)
                and isinstance(x.get("visits"),int)
                and isinstance(x.get("value_sum"),(int,float))
            ):
                stats[node_id]=(int(x["visits"]),float(x["value_sum"]))
            for v in x.values():
                rec(v)
        elif isinstance(x,list):
            for v in x:
                rec(v)
    rec(doc)
    return stats

src_stats=collect_node_stats(source_doc)
out_stats=collect_node_stats(selected_output_snapshot) if isinstance(selected_output_snapshot,dict) else {}
common_nodes=set(src_stats)&set(out_stats)

# Path node IDs from single-event terminal.
terminal_doc=json.load(open(before["immutable_inputs"]["single_event_terminal"]["path"]))
decisions=terminal_doc.get("decisions") or []
path_ids=[]
if len(decisions)==1 and isinstance(decisions[0],dict):
    p=decisions[0].get("search_path_node_ids")
    if isinstance(p,list):
        path_ids=[str(x) for x in p]

direct_stats_available=bool(path_ids) and all(pid in common_nodes for pid in path_ids)
path_visit_increment_exact=None
path_value_increment_exact=None
unexpected_non_path_changes=None

if direct_stats_available:
    path_visit_increment_exact=all(
        out_stats[n][0]-src_stats[n][0]==1 for n in path_ids
    )
    path_value_increment_exact=all(
        math.isclose(
            out_stats[n][1]-src_stats[n][1],
            backup_value,
            rel_tol=0.0,
            abs_tol=1e-9,
        )
        for n in path_ids
    )
    changed_nodes={
        n for n in common_nodes
        if (
            out_stats[n][0]!=src_stats[n][0]
            or not math.isclose(out_stats[n][1],src_stats[n][1],rel_tol=0.0,abs_tol=1e-12)
        )
    }
    unexpected_non_path_changes=len(changed_nodes-set(path_ids))

# Receipt contract/status checks.
receipt_checks={}
if isinstance(receipt,dict):
    receipt_checks={
        "terminal_event_count_1":receipt.get("terminal_event_count")==1,
        "continuous_reward_event_count_1":
            receipt.get("continuous_reward_event_count")==1,
        "negative_hard_gate_event_count_0":
            receipt.get("negative_hard_gate_event_count")==0,
        "exactly_once_complete":
            receipt.get("exactly_once_backup_status")=="COMPLETE",
        "duplicate_retry_rejected":
            receipt.get("duplicate_retry_rejected") is True,
        "same_run_q_visit_complete":
            receipt.get("same_run_q_visit_update_status")=="COMPLETE",
        "next_wave_ready":
            receipt.get("next_wave_status")=="READY",
        "model_checkpoint_unchanged":
            receipt.get("model_and_checkpoint_unchanged") is True,
    }
    if "cross_root_partial_commit_prevented" in receipt:
        receipt_checks["cross_root_partial_commit_prevented"]=(
            receipt.get("cross_root_partial_commit_prevented") is True
        )

official_checks={
    "write_rc_zero":write_rc==0,
    "status_pass":r.get("status")=="PASS",
    "root_count_10":r.get("root_count")==10,
    "updated_root_count_1":r.get("updated_root_count")==1,
    "backed_root_task_count_2":r.get("backed_root_task_count")==2,
    "terminal_event_count_1":r.get("terminal_event_count")==1,
    "duplicate_retry_rejected":r.get("duplicate_retry_rejected") is True,
    "exactly_once_complete":r.get("exactly_once_backup_status")=="COMPLETE",
    "same_run_q_visit_complete":
        r.get("same_run_q_visit_update_status")=="COMPLETE",
    "next_wave_ready":r.get("next_wave_status")=="READY",
}

filesystem_checks={
    "one_new_tree_snapshot":len(new_tree_paths)==1,
    "one_new_commit_receipt":len(new_commit_paths)==1,
    "no_tree_files_removed":not removed_tree_paths,
    "no_commit_files_removed":not removed_commit_paths,
    "no_existing_tree_file_overwritten":not changed_existing_tree_paths,
    "no_existing_commit_file_overwritten":not changed_existing_commit_paths,
    "all_immutable_inputs_unchanged":all(immutable_unchanged.values()),
    "one_valid_new_receipt":len(valid_receipts)==1,
    "one_selected_root_new_snapshot":len(selected_new_snapshots)==1,
}

# Persistent guard must be visible. Backup-count increment is required if the
# contract exposes both counters.
persistent_guard_checks={
    "event_id_single":event_ids is not None and len(event_ids)==1,
    "event_persisted_in_output_snapshot":event_persisted,
}
if source_backup_count is not None or output_backup_count is not None:
    persistent_guard_checks["native_terminal_backup_count_increment_exact"]=(
        backup_count_increment_exact
    )

# Direct node math is an additional hard check only if the serialized snapshot
# exposes the node stats. R46_R12_R8 already proved production backup math on
# the exact restored source tree.
direct_node_checks={}
if direct_stats_available:
    direct_node_checks={
        "path_visit_increment_exact":path_visit_increment_exact is True,
        "path_value_sum_increment_exact":path_value_increment_exact is True,
        "unexpected_non_path_change_count_zero":unexpected_non_path_changes==0,
    }

all_checks={}
for group in (
    official_checks, filesystem_checks, receipt_checks,
    persistent_guard_checks, direct_node_checks,
):
    all_checks.update(group)

ready=bool(all_checks) and all(all_checks.values())

result={
    "contract":"r46-r13-r3-first-persistent-single-event-write-post-audit-v1",
    "write_rc":write_rc,
    "official_result":official,
    "official_reason":r.get("reason") or r.get("error"),
    "new_tree_paths":new_tree_paths,
    "new_commit_paths":new_commit_paths,
    "removed_tree_paths":removed_tree_paths,
    "removed_commit_paths":removed_commit_paths,
    "changed_existing_tree_paths":changed_existing_tree_paths,
    "changed_existing_commit_paths":changed_existing_commit_paths,
    "receipt_path":receipt_path,
    "selected_output_snapshot_path":selected_output_snapshot_path,
    "source_snapshot_sha256":source_snapshot_sha,
    "selected_root_id":selected_root,
    "selected_candidate_id":selected_candidate,
    "selected_backup_value":backup_value,
    "terminal_sha256":terminal_sha,
    "event_ids":event_ids,
    "applied_terminal_event_ids":applied_ids,
    "source_native_terminal_backup_count":source_backup_count,
    "output_native_terminal_backup_count":output_backup_count,
    "direct_snapshot_node_stats_available":direct_stats_available,
    "path_node_ids":path_ids,
    "path_visit_increment_exact":path_visit_increment_exact,
    "path_value_sum_increment_exact":path_value_increment_exact,
    "unexpected_non_path_change_count":unexpected_non_path_changes,
    "immutable_inputs_unchanged":immutable_unchanged,
    "official_checks":official_checks,
    "filesystem_checks":filesystem_checks,
    "receipt_checks":receipt_checks,
    "persistent_guard_checks":persistent_guard_checks,
    "direct_node_checks":direct_node_checks,
    "all_checks":all_checks,
    "persistent_write_executed":True,
    "persistent_write_verified":ready,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
    "stdout_tail":"\n".join(stdout.splitlines()[-160:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-220:]),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$POST" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("WRITE_RC="+str(d["write_rc"]))
print("OFFICIAL_STATUS="+str((d.get("official_result") or {}).get("status")))
print("OFFICIAL_REASON="+str(d.get("official_reason")))
print("NEW_TREE_SNAPSHOT_COUNT="+str(len(d["new_tree_paths"])))
print("NEW_COMMIT_RECEIPT_COUNT="+str(len(d["new_commit_paths"])))
print("NEW_TREE_SNAPSHOT="+str(d.get("selected_output_snapshot_path")))
print("NEW_COMMIT_RECEIPT="+str(d.get("receipt_path")))
print("EVENT_IDS="+",".join(d.get("event_ids") or []))
print("EVENT_PERSISTED_IN_OUTPUT_SNAPSHOT="+str(bool(d["persistent_guard_checks"].get("event_persisted_in_output_snapshot"))).lower())
print("SOURCE_NATIVE_TERMINAL_BACKUP_COUNT="+str(d.get("source_native_terminal_backup_count")))
print("OUTPUT_NATIVE_TERMINAL_BACKUP_COUNT="+str(d.get("output_native_terminal_backup_count")))
print("DIRECT_SNAPSHOT_NODE_STATS_AVAILABLE="+str(bool(d["direct_snapshot_node_stats_available"])).lower())
print("PATH_VISIT_INCREMENT_EXACT="+str(d.get("path_visit_increment_exact")))
print("PATH_VALUE_SUM_INCREMENT_EXACT="+str(d.get("path_value_sum_increment_exact")))
print("UNEXPECTED_NON_PATH_CHANGE_COUNT="+str(d.get("unexpected_non_path_change_count")))
print("PERSISTENT_WRITE_VERIFIED="+str(bool(d["persistent_write_verified"])).lower())

for key,value in sorted(d["all_checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for label,value in sorted(d["immutable_inputs_unchanged"].items()):
    print("IMMUTABLE %s=%s"%(label,str(bool(value)).lower()))
PY

VERIFIED="$(
  grep '^PERSISTENT_WRITE_VERIFIED=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  if [ "$VERIFIED" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_FIRST_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_WRITE_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_PERSISTENT_WRITE_EXECUTED_POST_WRITE_AUDIT_NOT_FULLY_PROVEN"
  fi

  echo "PERSISTENT_WRITE_REQUESTED=true"
  echo "PERSISTENT_WRITE_EXECUTED=true"
  echo "WRITE_INVOCATION_COUNT=1"
  echo "AUTOMATIC_WRITE_RETRY_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "SELECTED_CANDIDATE_ID=$SELECTED_CANDIDATE"
  echo "SELECTED_ROOT_ID=$SELECTED_ROOT"
  echo "SOURCE_SNAPSHOT_SHA256=$SELECTED_SNAPSHOT"
  echo "SELECTED_BACKUP_VALUE=$SELECTED_BACKUP_VALUE"

  grep -E \
'^(WRITE_RC|OFFICIAL_STATUS|OFFICIAL_REASON|NEW_TREE_SNAPSHOT_COUNT|NEW_COMMIT_RECEIPT_COUNT|NEW_TREE_SNAPSHOT|NEW_COMMIT_RECEIPT|EVENT_IDS|EVENT_PERSISTED_IN_OUTPUT_SNAPSHOT|SOURCE_NATIVE_TERMINAL_BACKUP_COUNT|OUTPUT_NATIVE_TERMINAL_BACKUP_COUNT|DIRECT_SNAPSHOT_NODE_STATS_AVAILABLE|PATH_VISIT_INCREMENT_EXACT|PATH_VALUE_SUM_INCREMENT_EXACT|UNEXPECTED_NON_PATH_CHANGE_COUNT|PERSISTENT_WRITE_VERIFIED|CHECK |IMMUTABLE )' \
    "$DETAILS" || true

  if [ "$VERIFIED" = "true" ]; then
    echo "R46_R13_FIRST_PERSISTENT_EVENT_COMPLETE=true"
    echo "NEXT=R46_R13_R3_R1_AUDIT_PERSISTENT_CROSS_RUN_DUPLICATE_NOOP_AND_RESOLVE_REMAINING_FOUR_EVENT_COMMIT_ROUTE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_STATUS=PASS"
  else
    echo "R46_R13_FIRST_PERSISTENT_EVENT_COMPLETE=unknown"
    echo "NEXT=R46_R13_R3_R1_READ_ONLY_AUDIT_POST_WRITE_STATE_DO_NOT_RERUN_R46_R13_R3"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_STATUS=FAIL"
  fi

  echo "POST_WRITE_AUDIT=$POST"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$VERIFIED" = "true" ]
