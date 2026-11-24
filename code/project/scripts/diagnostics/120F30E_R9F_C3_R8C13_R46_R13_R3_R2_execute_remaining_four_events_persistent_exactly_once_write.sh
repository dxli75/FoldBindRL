#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_write_remaining_four_events_${STAMP}"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
POST="$OUT/r46_r13_r3_r2_post_write_audit.json"
DETAILS="$OUT/r46_r13_r3_r2_post_write_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_GUARD="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R4_R2_real_restored_tree_exact_duplicate_guard_*/r46_r13_r3_r1_r4_r2_real_tree_guard.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_REMAINING_DIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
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
LATEST_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_first_persistent_single_event_write_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_GUARD" ] || fail 2 "R46_R13_R3_R1_R4_R2_GUARD_REPORT_NOT_FOUND"
[ -n "${LATEST_REMAINING_DIR:-}" ] && [ -d "$LATEST_REMAINING_DIR" ] \
  || fail 2 "R46_R13_REMAINING_FOUR_ROUTE_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"

REMAINING_PREP="$LATEST_REMAINING_DIR/prep.json"
REMAINING_RESULT="$LATEST_REMAINING_DIR/r46_r13_r3_r1_result.json"
R12_ENV="$LATEST_R12/preflight.env"
BASE_ENV="$LATEST_R1/preflight.env"
R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$REMAINING_PREP" "$REMAINING_RESULT" "$R12_ENV" "$BASE_ENV" \
         "$R3_POST" "$COMMIT_SCRIPT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

# Hard safety gates: exact persisted duplicate guard and remaining-four official
# no-write route must both already be proven.
"$PYTHON" - "$LATEST_GUARD" "$REMAINING_RESULT" "$R3_POST" <<'PY'
import json,sys

guard=json.load(open(sys.argv[1]))
remaining=json.load(open(sys.argv[2]))
r3=json.load(open(sys.argv[3]))

if not guard.get("exact_persisted_duplicate_guard_proven"):
    raise SystemExit("exact persisted duplicate guard is not proven")
if not guard.get("all_duplicate_rejected"):
    raise SystemExit("not all production duplicate guards rejected the exact event")
if not guard.get("all_in_memory_states_unchanged"):
    raise SystemExit("duplicate guard audit changed in-memory tree state")
if not guard.get("persisted_files_unchanged"):
    raise SystemExit("duplicate guard audit changed persisted files")

if not remaining.get("remaining_four_no_write_ready"):
    raise SystemExit("remaining-four official no-write route is not ready")
rr=remaining.get("remaining_probe_result") or {}
required={
    "status":rr.get("status")=="PASS",
    "root_count":rr.get("root_count")==10,
    "updated_root_count":rr.get("updated_root_count")==3,
    "backed_root_task_count":rr.get("backed_root_task_count")==2,
    "terminal_event_count":rr.get("terminal_event_count")==4,
    "continuous_reward_event_count":rr.get("continuous_reward_event_count")==1,
    "negative_hard_gate_event_count":rr.get("negative_hard_gate_event_count")==3,
    "exactly_once_backup_status":rr.get("exactly_once_backup_status")=="COMPLETE",
    "duplicate_retry_rejected":rr.get("duplicate_retry_rejected") is True,
    "same_run_q_visit_update_status":rr.get("same_run_q_visit_update_status")=="COMPLETE",
    "next_wave_status":rr.get("next_wave_status")=="READY",
    "model_and_checkpoint_unchanged":rr.get("model_and_checkpoint_unchanged") is True,
}
bad=[k for k,v in required.items() if not v]
if bad:
    raise SystemExit("remaining-four no-write safety fields differ: "+",".join(bad))

if not remaining.get("production_cache_manifest_unchanged"):
    raise SystemExit("remaining-four no-write probe changed production cache")

if not r3.get("persistent_write_verified"):
    raise SystemExit("first persistent event write is not verified")
PY

# Runtime arguments previously proven in R12.
# shellcheck disable=SC1090
source "$BASE_ENV"
# shellcheck disable=SC1090
source "$R12_ENV"

required_runtime_vars=(
  PROJECT_ROOT
  ORIGINAL_WORKPLAN
  BACKED_WORKPLAN
  BACKED_COMMIT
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
for var_name in "${required_runtime_vars[@]}"; do
  if [ -z "${!var_name:-}" ]; then
    fail 2 "R3_R2_RUNTIME_VARIABLE_MISSING:$var_name"
  fi
done

# Get the exact continuation wave + remaining-four terminal artifacts from the
# successful no-write route preparation.
eval "$("$PYTHON" - "$REMAINING_PREP" <<'PY'
import json,shlex,sys
d=json.load(open(sys.argv[1]))
for key,out_name in (
    ("continuation_wave","CONTINUATION_WAVE"),
    ("remaining_terminal","REMAINING_TERMINAL"),
    ("full_terminal","FULL_TERMINAL"),
):
    value=d.get(key)
    if not value:
        raise SystemExit(f"missing {key}")
    print(f"{out_name}={shlex.quote(str(value))}")
print("CONTINUATION_WAVE_SHA256="+shlex.quote(str(d["continuation_wave_sha256"])))
print("REMAINING_TERMINAL_SHA256="+shlex.quote(str(d["remaining_terminal_sha256"])))
print("FULL_TERMINAL_SHA256="+shlex.quote(str(d["full_terminal_sha256"])))
PY
)"

for f in "$CONTINUATION_WAVE" "$REMAINING_TERMINAL" "$FULL_TERMINAL"; do
  [ -s "$f" ] || fail 2 "R3_R2_ARTIFACT_NOT_FOUND:$f"
done

# Freeze exact expected commands, source snapshots and production cache state
# immediately before the ONE AND ONLY production write.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$CONTINUATION_WAVE" \
  "$REMAINING_TERMINAL" \
  "$ORIGINAL_WORKPLAN" \
  "$BACKED_WORKPLAN" \
  "$BACKED_COMMIT" \
  "$R3_POST" \
  "$OUT/before_state.json" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
WAVE=pathlib.Path(sys.argv[2]).resolve()
TERMINAL=pathlib.Path(sys.argv[3]).resolve()
ORIGINAL_WORKPLAN=pathlib.Path(sys.argv[4]).resolve()
BACKED_WORKPLAN=pathlib.Path(sys.argv[5]).resolve()
BACKED_COMMIT=pathlib.Path(sys.argv[6]).resolve()
R3_POST=pathlib.Path(sys.argv[7]).resolve()
OUT=pathlib.Path(sys.argv[8]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.mcts.interleaved_native_backup_commit import (
    commands_from_terminal_evaluations,
)

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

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

def cmd_dict(c:Any)->dict:
    if hasattr(c,"to_dict") and callable(c.to_dict):
        d=c.to_dict()
        if isinstance(d,dict):
            return d
    if isinstance(c,dict):
        return dict(c)
    if hasattr(c,"__dict__"):
        return dict(c.__dict__)
    raise RuntimeError(f"unsupported command type: {type(c)}")

wave=obj(WAVE)
terminal=obj(TERMINAL)
r3=obj(R3_POST)

decisions=terminal.get("decisions")
if not isinstance(decisions,list) or len(decisions)!=4:
    raise RuntimeError("remaining terminal decision count differs")

commands=commands_from_terminal_evaluations(
    terminal,
    terminal_evaluation_sha256=TERMINAL.stem,
)
if isinstance(commands,(list,tuple)):
    command_list=list(commands)
else:
    command_list=[commands]
if len(command_list)!=4:
    raise RuntimeError(f"remaining command count={len(command_list)}")

command_docs=[cmd_dict(c) for c in command_list]
events=[]
for d in command_docs:
    ev=d.get("event")
    if not isinstance(ev,dict):
        raise RuntimeError(f"command event missing: {d}")
    path_ids=d.get("search_path_node_ids")
    if not isinstance(path_ids,list) or not path_ids:
        raise RuntimeError("command search path absent")
    events.append({
        "event_id":str(ev["event_id"]),
        "candidate_id":str(ev["candidate_id"]),
        "root_id":str(ev["root_id"]),
        "reward":float(ev["reward"]),
        "terminal_status":str(ev["terminal_status"]),
        "terminal_evaluation_sha256":str(ev["terminal_evaluation_sha256"]),
        "search_path_node_ids":[str(x) for x in path_ids],
        "command_fingerprint":str(d["command_fingerprint"]),
    })

event_ids=[e["event_id"] for e in events]
if len(set(event_ids))!=4:
    raise RuntimeError("remaining event IDs are not unique")
if any(e["terminal_evaluation_sha256"]!=TERMINAL.stem for e in events):
    raise RuntimeError("command terminal evaluation SHA differs")

affected_roots=sorted({e["root_id"] for e in events})
if len(affected_roots)!=3:
    raise RuntimeError(f"affected root count={len(affected_roots)}")

status_counts=defaultdict(int)
for e in events:
    status_counts[e["terminal_status"]]+=1
if dict(status_counts)!={"FAIL_MONOMER_GATE":3,"PASS_REWARD_READY":1}:
    raise RuntimeError(f"remaining command status counts differ: {dict(status_counts)}")

# Resolve exact source snapshot row for each affected root from continuation wave.
rows=wave.get("tree_snapshot_artifacts")
if not isinstance(rows,list):
    raise RuntimeError("continuation wave tree_snapshot_artifacts absent")

source_snapshots={}
for root_id in affected_roots:
    matches=[
        row for row in rows
        if isinstance(row,dict) and str(row.get("root_id"))==root_id
    ]
    if len(matches)!=1:
        raise RuntimeError(f"source snapshot row count for {root_id}={len(matches)}")
    row=matches[0]
    artifact_sha=(
        row.get("artifact_sha256")
        or row.get("tree_snapshot_sha256")
        or row.get("snapshot_sha256")
    )
    cache_path=row.get("cache_path")
    if artifact_sha:
        path=P/"cache/interleaved_mcts_tree_snapshots"/f"{artifact_sha}.json"
    elif cache_path:
        path=pathlib.Path(cache_path).resolve()
        artifact_sha=path.stem
    else:
        raise RuntimeError(f"source snapshot identity absent for {root_id}")
    if not path.exists():
        raise RuntimeError(f"source snapshot missing: {path}")
    source_snapshots[root_id]={
        "path":str(path.resolve()),
        "sha256":sha(path),
        "artifact_sha256":str(artifact_sha),
    }

# The R3 first persisted root is not among these remaining affected roots.
r3_root=str(r3["selected_root_id"])
if r3_root in affected_roots:
    raise RuntimeError("first persisted event root unexpectedly in remaining roots")

immutable_paths={
    "continuation_wave":WAVE,
    "remaining_terminal":TERMINAL,
    "original_workplan":ORIGINAL_WORKPLAN,
    "backed_workplan":BACKED_WORKPLAN,
    "backed_commit":BACKED_COMMIT,
    "r3_persisted_snapshot":pathlib.Path(r3["selected_output_snapshot_path"]).resolve(),
    "r3_persisted_receipt":pathlib.Path(r3["receipt_path"]).resolve(),
}
for root_id,row in source_snapshots.items():
    immutable_paths["source_snapshot_"+root_id]=pathlib.Path(row["path"])

immutable={}
for label,path in immutable_paths.items():
    if not path.exists():
        raise RuntimeError(f"immutable input missing: {label}:{path}")
    immutable[label]={
        "path":str(path.resolve()),
        "sha256":sha(path),
    }

state={
    "tree_manifest":manifest(P/"cache/interleaved_mcts_tree_snapshots"),
    "commit_manifest":manifest(P/"cache/interleaved_native_terminal_backup_commits"),
    "events":events,
    "affected_root_ids":affected_roots,
    "source_snapshots":source_snapshots,
    "immutable_inputs":immutable,
    "continuation_wave_sha256":WAVE.stem,
    "remaining_terminal_sha256":TERMINAL.stem,
}
OUT.write_text(json.dumps(state,indent=2,sort_keys=True)+"\n")
PY

# ---------------- ONE AND ONLY PRODUCTION WRITE ----------------
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$CONTINUATION_WAVE" \
  --search-workplan "$ORIGINAL_WORKPLAN" \
  --backed-root-workplan "$BACKED_WORKPLAN" \
  --backed-root-commit "$BACKED_COMMIT" \
  --terminal-evaluations "$REMAINING_TERMINAL" \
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
  --expected-event-count 4 \
  --write \
  >"$RUN_STDOUT" 2>"$RUN_STDERR"
WRITE_RC=$?
set -e
# --------------------------------------------------------------

# Post-write audit. NEVER retry the write in this script.
"$PYTHON" - \
  "$PROJECT" \
  "$OUT/before_state.json" \
  "$RUN_STDOUT" \
  "$RUN_STDERR" \
  "$WRITE_RC" \
  >"$POST" <<'PY'
from __future__ import annotations

import hashlib
import json
import math
import pathlib
import sys
from collections import defaultdict
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
BEFORE=pathlib.Path(sys.argv[2]).resolve()
STDOUT=pathlib.Path(sys.argv[3]).resolve()
STDERR=pathlib.Path(sys.argv[4]).resolve()
write_rc=int(sys.argv[5])

before=json.load(open(BEFORE))
stdout=STDOUT.read_text(encoding="utf-8",errors="ignore")
stderr=STDERR.read_text(encoding="utf-8",errors="ignore")

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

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

def root_ids(doc:Any):
    result=set()
    def rec(x):
        if isinstance(x,dict):
            if x.get("root_id") is not None:
                result.add(str(x["root_id"]))
            for v in x.values():
                rec(v)
        elif isinstance(x,list):
            for v in x:
                rec(v)
    rec(doc)
    return result

def collect_node_stats(doc:Any):
    stats={}
    def rec(x):
        if isinstance(x,dict):
            nid=x.get("node_id")
            if (
                isinstance(nid,str)
                and isinstance(x.get("visits"),int)
                and isinstance(x.get("value_sum"),(int,float))
            ):
                stats[nid]=(int(x["visits"]),float(x["value_sum"]))
            for v in x.values():
                rec(v)
        elif isinstance(x,list):
            for v in x:
                rec(v)
    rec(doc)
    return stats

tree_after=manifest(P/"cache/interleaved_mcts_tree_snapshots")
commit_after=manifest(P/"cache/interleaved_native_terminal_backup_commits")

tb=keyed(before["tree_manifest"])
ta=keyed(tree_after)
cb=keyed(before["commit_manifest"])
ca=keyed(commit_after)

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

# Structured official result.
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

# Immutable source/provenance artifacts must remain byte-identical.
immutable_unchanged={}
for label,row in before["immutable_inputs"].items():
    path=pathlib.Path(row["path"])
    immutable_unchanged[label]=(
        path.exists() and sha(path)==row["sha256"]
    )

# New commit receipt.
new_commit_docs=[]
for p in new_commit_paths:
    path=pathlib.Path(p)
    try:
        d=obj(path)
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

expected_events=before["events"]
expected_event_ids=[e["event_id"] for e in expected_events]
expected_event_set=set(expected_event_ids)
expected_command_fps=[e["command_fingerprint"] for e in expected_events]
expected_root_ids=set(before["affected_root_ids"])

receipt_event_ids=[
    str(x) for x in ((receipt or {}).get("event_ids") or [])
]
receipt_command_fps=[
    str(x) for x in ((receipt or {}).get("command_fingerprints") or [])
]

# New tree snapshots: exactly one for each affected root.
new_tree_docs=[]
for p in new_tree_paths:
    path=pathlib.Path(p)
    try:
        d=obj(path)
    except Exception:
        d=None
    new_tree_docs.append((p,d))

output_by_root={}
ambiguous_new_tree_roots=[]
for p,d in new_tree_docs:
    if not isinstance(d,dict):
        continue
    roots=root_ids(d)
    relevant=sorted(roots & expected_root_ids)
    if len(relevant)!=1:
        ambiguous_new_tree_roots.append({
            "path":p,
            "root_ids":sorted(roots),
            "relevant_root_ids":relevant,
        })
        continue
    root_id=relevant[0]
    if root_id in output_by_root:
        ambiguous_new_tree_roots.append({
            "path":p,
            "root_ids":sorted(roots),
            "relevant_root_ids":relevant,
            "duplicate_for_root":root_id,
        })
        continue
    output_by_root[root_id]=(p,d)

# Expected per-root event/path deltas.
events_by_root=defaultdict(list)
for e in expected_events:
    events_by_root[e["root_id"]].append(e)

root_audits={}
all_root_math_exact=True
all_event_guards_exact=True

for root_id in sorted(expected_root_ids):
    source_row=before["source_snapshots"][root_id]
    source_path=pathlib.Path(source_row["path"])
    source_doc=obj(source_path)
    output_pair=output_by_root.get(root_id)

    if output_pair is None:
        root_audits[root_id]={
            "status":"OUTPUT_SNAPSHOT_MISSING",
            "source_snapshot":str(source_path),
        }
        all_root_math_exact=False
        all_event_guards_exact=False
        continue

    output_path_s,output_doc=output_pair
    output_path=pathlib.Path(output_path_s)

    source_stats=collect_node_stats(source_doc)
    output_stats=collect_node_stats(output_doc)
    common=set(source_stats)&set(output_stats)

    expected_visit_delta=defaultdict(int)
    expected_value_delta=defaultdict(float)
    expected_root_event_ids=[]

    for event in events_by_root[root_id]:
        expected_root_event_ids.append(event["event_id"])
        for nid in event["search_path_node_ids"]:
            expected_visit_delta[nid]+=1
            expected_value_delta[nid]+=float(event["reward"])

    path_nodes=set(expected_visit_delta)
    missing_path_nodes=sorted(path_nodes-common)

    node_checks={}
    path_math_exact=(not missing_path_nodes)
    if not missing_path_nodes:
        for nid in sorted(path_nodes):
            actual_visit=output_stats[nid][0]-source_stats[nid][0]
            actual_value=output_stats[nid][1]-source_stats[nid][1]
            expected_visit=expected_visit_delta[nid]
            expected_value=expected_value_delta[nid]
            visit_ok=(actual_visit==expected_visit)
            value_ok=math.isclose(
                actual_value,expected_value,rel_tol=0.0,abs_tol=1e-9
            )
            node_checks[nid]={
                "actual_visit_delta":actual_visit,
                "expected_visit_delta":expected_visit,
                "actual_value_sum_delta":actual_value,
                "expected_value_sum_delta":expected_value,
                "visit_exact":visit_ok,
                "value_exact":value_ok,
            }
            if not visit_ok or not value_ok:
                path_math_exact=False

    changed_nodes={
        nid for nid in common
        if (
            output_stats[nid][0]!=source_stats[nid][0]
            or not math.isclose(
                output_stats[nid][1],
                source_stats[nid][1],
                rel_tol=0.0,
                abs_tol=1e-12,
            )
        )
    }
    unexpected_non_path_changes=sorted(changed_nodes-path_nodes)
    if unexpected_non_path_changes:
        path_math_exact=False

    source_applied={
        str(x) for x in (source_doc.get("applied_terminal_event_ids") or [])
    }
    output_applied={
        str(x) for x in (output_doc.get("applied_terminal_event_ids") or [])
    }
    expected_added=set(expected_root_event_ids)
    actual_added=output_applied-source_applied
    guard_exact=(
        actual_added==expected_added
        and source_applied <= output_applied
    )

    if not path_math_exact:
        all_root_math_exact=False
    if not guard_exact:
        all_event_guards_exact=False

    root_audits[root_id]={
        "status":"PASS" if path_math_exact and guard_exact else "FAIL",
        "source_snapshot":str(source_path),
        "source_snapshot_sha256":source_path.stem,
        "output_snapshot":str(output_path),
        "output_snapshot_sha256":output_path.stem,
        "event_ids":expected_root_event_ids,
        "event_count":len(expected_root_event_ids),
        "missing_path_node_ids":missing_path_nodes,
        "node_checks":node_checks,
        "unexpected_non_path_change_node_ids":unexpected_non_path_changes,
        "path_math_exact":path_math_exact,
        "source_applied_event_ids":sorted(source_applied),
        "output_applied_event_ids":sorted(output_applied),
        "actual_added_event_ids":sorted(actual_added),
        "expected_added_event_ids":sorted(expected_added),
        "applied_event_guard_exact":guard_exact,
    }

# Receipt checks.
receipt_checks={}
if isinstance(receipt,dict):
    receipt_checks={
        "terminal_event_count_4":receipt.get("terminal_event_count")==4,
        "continuous_reward_event_count_1":
            receipt.get("continuous_reward_event_count")==1,
        "negative_hard_gate_event_count_3":
            receipt.get("negative_hard_gate_event_count")==3,
        "exactly_once_backup_complete":
            receipt.get("exactly_once_backup_status")=="COMPLETE",
        "duplicate_retry_rejected":
            receipt.get("duplicate_retry_rejected") is True,
        "same_run_q_visit_update_complete":
            receipt.get("same_run_q_visit_update_status")=="COMPLETE",
        "next_wave_ready":
            receipt.get("next_wave_status")=="READY",
        "model_checkpoint_unchanged":
            receipt.get("model_and_checkpoint_unchanged") is True,
        "event_ids_exact":
            len(receipt_event_ids)==4
            and set(receipt_event_ids)==expected_event_set,
        "command_fingerprints_exact":
            len(receipt_command_fps)==4
            and set(receipt_command_fps)==set(expected_command_fps),
    }
    if "cross_root_partial_commit_prevented" in receipt:
        receipt_checks["cross_root_partial_commit_prevented"]=(
            receipt.get("cross_root_partial_commit_prevented") is True
        )
    if "source_terminal_evaluation_sha256" in receipt:
        receipt_checks["source_terminal_evaluation_sha_exact"]=(
            receipt.get("source_terminal_evaluation_sha256")
            == before["remaining_terminal_sha256"]
        )
    if "source_wave_manifest_sha256" in receipt:
        receipt_checks["source_wave_manifest_sha_exact"]=(
            receipt.get("source_wave_manifest_sha256")
            == before["continuation_wave_sha256"]
        )

# Official result checks.
official_checks={
    "write_rc_zero":write_rc==0,
    "status_pass":r.get("status")=="PASS",
    "root_count_10":r.get("root_count")==10,
    "updated_root_count_3":r.get("updated_root_count")==3,
    "backed_root_task_count_2":r.get("backed_root_task_count")==2,
    "terminal_event_count_4":r.get("terminal_event_count")==4,
    "continuous_reward_event_count_1":
        r.get("continuous_reward_event_count")==1,
    "negative_hard_gate_event_count_3":
        r.get("negative_hard_gate_event_count")==3,
    "exactly_once_backup_complete":
        r.get("exactly_once_backup_status")=="COMPLETE",
    "duplicate_retry_rejected":
        r.get("duplicate_retry_rejected") is True,
    "same_run_q_visit_update_complete":
        r.get("same_run_q_visit_update_status")=="COMPLETE",
    "next_wave_ready":r.get("next_wave_status")=="READY",
    "model_checkpoint_unchanged":
        r.get("model_and_checkpoint_unchanged") is True,
}
if "cross_root_partial_commit_prevented" in r:
    official_checks["cross_root_partial_commit_prevented"]=(
        r.get("cross_root_partial_commit_prevented") is True
    )

filesystem_checks={
    "three_new_tree_snapshots":len(new_tree_paths)==3,
    "one_new_commit_receipt":len(new_commit_paths)==1,
    "no_tree_files_removed":not removed_tree_paths,
    "no_commit_files_removed":not removed_commit_paths,
    "no_existing_tree_file_overwritten":not changed_existing_tree_paths,
    "no_existing_commit_file_overwritten":not changed_existing_commit_paths,
    "all_immutable_inputs_unchanged":all(immutable_unchanged.values()),
    "one_valid_new_receipt":len(valid_receipts)==1,
    "all_three_affected_roots_have_output":
        set(output_by_root)==expected_root_ids,
    "no_ambiguous_new_tree_roots":not ambiguous_new_tree_roots,
    "all_root_path_math_exact":all_root_math_exact,
    "all_root_event_guards_exact":all_event_guards_exact,
}

all_checks={}
for group in (
    official_checks,filesystem_checks,receipt_checks
):
    all_checks.update(group)

verified=bool(all_checks) and all(all_checks.values())

report={
    "contract":"r46-r13-r3-r2-remaining-four-persistent-write-post-audit-v1",
    "write_rc":write_rc,
    "official_result":official,
    "official_reason":r.get("reason") or r.get("error"),
    "expected_event_ids":expected_event_ids,
    "expected_command_fingerprints":expected_command_fps,
    "expected_affected_root_ids":sorted(expected_root_ids),
    "new_tree_paths":new_tree_paths,
    "new_commit_paths":new_commit_paths,
    "removed_tree_paths":removed_tree_paths,
    "removed_commit_paths":removed_commit_paths,
    "changed_existing_tree_paths":changed_existing_tree_paths,
    "changed_existing_commit_paths":changed_existing_commit_paths,
    "receipt_path":receipt_path,
    "receipt_event_ids":receipt_event_ids,
    "receipt_command_fingerprints":receipt_command_fps,
    "ambiguous_new_tree_roots":ambiguous_new_tree_roots,
    "output_tree_by_root":{
        root_id:path
        for root_id,(path,_) in output_by_root.items()
    },
    "root_audits":root_audits,
    "immutable_inputs_unchanged":immutable_unchanged,
    "official_checks":official_checks,
    "filesystem_checks":filesystem_checks,
    "receipt_checks":receipt_checks,
    "all_checks":all_checks,
    "persistent_write_executed":True,
    "remaining_four_persistent_write_verified":verified,
    "current_wave_terminal_event_persistent_count":5 if verified else None,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
    "stdout_tail":"\n".join(stdout.splitlines()[-180:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-240:]),
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$POST" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("WRITE_RC="+str(d["write_rc"]))
print("OFFICIAL_STATUS="+str((d.get("official_result") or {}).get("status")))
print("OFFICIAL_REASON="+str(d.get("official_reason")))
print("NEW_TREE_SNAPSHOT_COUNT="+str(len(d["new_tree_paths"])))
print("NEW_COMMIT_RECEIPT_COUNT="+str(len(d["new_commit_paths"])))
print("NEW_COMMIT_RECEIPT="+str(d.get("receipt_path")))
print("EXPECTED_EVENT_IDS="+",".join(d["expected_event_ids"]))
print("RECEIPT_EVENT_IDS="+",".join(d["receipt_event_ids"]))
print("AFFECTED_ROOT_IDS="+",".join(d["expected_affected_root_ids"]))
print(
    "REMAINING_FOUR_PERSISTENT_WRITE_VERIFIED="
    +str(bool(d["remaining_four_persistent_write_verified"])).lower()
)
print(
    "CURRENT_WAVE_TERMINAL_EVENT_PERSISTENT_COUNT="
    +str(d.get("current_wave_terminal_event_persistent_count"))
)

for root_id,row in sorted(d["root_audits"].items()):
    print(
        "ROOT_AUDIT "
        f"root_id={root_id} "
        f"status={row['status']} "
        f"event_count={row.get('event_count')} "
        f"source_snapshot_sha={row.get('source_snapshot_sha256')} "
        f"output_snapshot_sha={row.get('output_snapshot_sha256')} "
        f"path_math_exact={str(bool(row.get('path_math_exact'))).lower()} "
        f"applied_event_guard_exact={str(bool(row.get('applied_event_guard_exact'))).lower()} "
        f"unexpected_non_path_change_count={len(row.get('unexpected_non_path_change_node_ids') or [])}"
    )
    for node_id,node in sorted((row.get("node_checks") or {}).items()):
        print(
            "NODE_DELTA "
            f"root_id={root_id} node_id={node_id} "
            f"visits={node['actual_visit_delta']}/{node['expected_visit_delta']} "
            f"value_sum={node['actual_value_sum_delta']}/{node['expected_value_sum_delta']} "
            f"visit_exact={str(bool(node['visit_exact'])).lower()} "
            f"value_exact={str(bool(node['value_exact'])).lower()}"
        )

for key,value in sorted(d["all_checks"].items()):
    print("CHECK %s=%s"%(key,str(bool(value)).lower()))

for label,value in sorted(d["immutable_inputs_unchanged"].items()):
    print("IMMUTABLE %s=%s"%(label,str(bool(value)).lower()))
PY

VERIFIED="$(
  grep '^REMAINING_FOUR_PERSISTENT_WRITE_VERIFIED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$VERIFIED" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_R2_REMAINING_FOUR_EVENTS_PERSISTENT_EXACTLY_ONCE_WRITE_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_R2_PERSISTENT_WRITE_EXECUTED_POST_WRITE_AUDIT_NOT_FULLY_PROVEN"
  fi

  echo "PERSISTENT_WRITE_REQUESTED=true"
  echo "PERSISTENT_WRITE_EXECUTED=true"
  echo "WRITE_INVOCATION_COUNT=1"
  echo "AUTOMATIC_WRITE_RETRY_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "CONTINUATION_WAVE_SHA256=$CONTINUATION_WAVE_SHA256"
  echo "REMAINING_TERMINAL_SHA256=$REMAINING_TERMINAL_SHA256"

  grep -E \
'^(WRITE_RC|OFFICIAL_STATUS|OFFICIAL_REASON|NEW_TREE_SNAPSHOT_COUNT|NEW_COMMIT_RECEIPT_COUNT|NEW_COMMIT_RECEIPT|EXPECTED_EVENT_IDS|RECEIPT_EVENT_IDS|AFFECTED_ROOT_IDS|REMAINING_FOUR_PERSISTENT_WRITE_VERIFIED|CURRENT_WAVE_TERMINAL_EVENT_PERSISTENT_COUNT|ROOT_AUDIT|NODE_DELTA|CHECK |IMMUTABLE )' \
    "$DETAILS" || true

  if [ "$VERIFIED" = "true" ]; then
    echo "R46_R13_CURRENT_WAVE_ALL_FIVE_TERMINAL_EVENTS_PERSISTED=true"
    echo "R46_R13_CURRENT_WAVE_EXACTLY_ONCE_BACKUP_COMPLETE=true"
    echo "NEXT=R46_R13_R3_R3_AUDIT_FULL_FIVE_EVENT_PERSISTED_STATE_AND_BUILD_SAME_TREE_CONTINUATION_INPUT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R2_STATUS=PASS"
  else
    echo "R46_R13_CURRENT_WAVE_ALL_FIVE_TERMINAL_EVENTS_PERSISTED=unknown"
    echo "R46_R13_CURRENT_WAVE_EXACTLY_ONCE_BACKUP_COMPLETE=unknown"
    echo "NEXT=R46_R13_R3_R2_R1_READ_ONLY_AUDIT_POST_WRITE_STATE_DO_NOT_RERUN_R46_R13_R3_R2"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R2_STATUS=FAIL"
  fi

  echo "POST_WRITE_AUDIT=$POST"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$VERIFIED" = "true" ]
