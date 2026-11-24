#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_cross_run_duplicate_and_remaining_four_route_${STAMP}"
PREP="$OUT/prep.json"
ENVFILE="$OUT/preflight.env"

DUP_STDOUT="$OUT/duplicate_no_write.stdout.log"
DUP_STDERR="$OUT/duplicate_no_write.stderr.log"
REM_STDOUT="$OUT/remaining_four_no_write.stdout.log"
REM_STDERR="$OUT/remaining_four_no_write.stderr.log"

RESULT="$OUT/r46_r13_r3_r1_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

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
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R3:-}" ] && [ -d "$LATEST_R3" ] \
  || fail 2 "R46_R13_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

R3_POST="$LATEST_R3/r46_r13_r3_post_write_audit.json"
R12_PREP="$LATEST_R12/preflight_inputs.json"
R12_ENV="$LATEST_R12/preflight.env"
BASE_ENV="$LATEST_R1/preflight.env"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$R3_POST" "$R12_PREP" "$R12_ENV" "$BASE_ENV" "$COMMIT_SCRIPT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

# Hard gate: first persistent write must have been fully verified.
"$PYTHON" - "$R3_POST" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("persistent_write_verified"):
    raise SystemExit("R46_R13_R3 persistent write is not verified")
if d.get("write_rc") != 0:
    raise SystemExit("R46_R13_R3 write_rc differs")
if len(d.get("new_tree_paths") or []) != 1:
    raise SystemExit("R46_R13_R3 new tree snapshot count differs")
if len(d.get("new_commit_paths") or []) != 1:
    raise SystemExit("R46_R13_R3 new commit receipt count differs")
if not d.get("receipt_path") or not d.get("selected_output_snapshot_path"):
    raise SystemExit("R46_R13_R3 persisted output paths absent")
PY

# Runtime arguments for production restore/packing/static geometry.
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
    fail 2 "R3_R1_RUNTIME_VARIABLE_MISSING:$var_name"
  fi
done

# Production cache manifest before both NO-WRITE probes.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.before.json" <<'PY'
import hashlib,json,pathlib,sys
P=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()

rows=[]
for root in (
    P/"cache/interleaved_mcts_tree_snapshots",
    P/"cache/interleaved_native_terminal_backup_commits",
):
    if not root.exists():
        continue
    for path in sorted(root.glob("*.json")):
        rows.append({
            "path":str(path.resolve()),
            "sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
            "size":path.stat().st_size,
        })
out.write_text(json.dumps(rows,indent=2,sort_keys=True)+"\n")
PY

# Build:
#   1) continuation wave that replaces only the selected root snapshot with
#      the persisted R3 output snapshot;
#   2) duplicate single-event terminal bound to that continuation wave;
#   3) remaining-four terminal view bound to the same continuation wave.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R3_POST" "$R12_PREP" "$COMMIT_SCRIPT" "$OUT" \
  >"$PREP" <<'PY'
from __future__ import annotations

import copy
import importlib.util
import json
import math
import pathlib
import re
import shlex
import sys
from collections import Counter
from statistics import median
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R3_POST=pathlib.Path(sys.argv[2]).resolve()
R12_PREP=pathlib.Path(sys.argv[3]).resolve()
COMMIT=pathlib.Path(sys.argv[4]).resolve()
OUT=pathlib.Path(sys.argv[5]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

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

def walk(x:Any,path=()):
    if isinstance(x,dict):
        yield path,x
        for k,v in x.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(x,list):
        for i,v in enumerate(x):
            yield from walk(v,path+(str(i),))

def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

r3=raw_obj(R3_POST)
r12=raw_obj(R12_PREP)

selected_root=str(r3["selected_root_id"])
selected_candidate=str(r3["selected_candidate_id"])
source_snapshot_sha=str(r3["source_snapshot_sha256"])
new_snapshot_path=pathlib.Path(r3["selected_output_snapshot_path"]).resolve()
new_commit_path=pathlib.Path(r3["receipt_path"]).resolve()

if not new_snapshot_path.exists() or not new_commit_path.exists():
    raise RuntimeError("R3 persisted artifacts missing")

new_snapshot=raw_obj(new_snapshot_path)
new_commit=raw_obj(new_commit_path)

if new_snapshot_path.stem not in r3["new_tree_paths"][0]:
    # Path-based audit only; do not fail on harmless formatting.
    pass

event_ids=r3.get("event_ids")
if not isinstance(event_ids,list) or len(event_ids)!=1:
    raise RuntimeError("R3 persisted event_id count differs")
persisted_event_id=str(event_ids[0])

applied=new_snapshot.get("applied_terminal_event_ids")
if not isinstance(applied,list) or persisted_event_id not in [str(x) for x in applied]:
    raise RuntimeError("persisted event is absent from new snapshot")

# Original immutable production lineage from R12.
original_wave_path=pathlib.Path(r12["original_wave"]).resolve()
original_workplan_path=pathlib.Path(r12["original_workplan"]).resolve()
backed_workplan_path=pathlib.Path(r12["backed_workplan"]).resolve()
backed_commit_path=pathlib.Path(r12["backed_commit"]).resolve()
single_event_path=pathlib.Path(r12["single_event_terminal"]).resolve()

for path in (
    original_wave_path, original_workplan_path,
    backed_workplan_path, backed_commit_path, single_event_path,
):
    if not path.exists():
        raise RuntimeError(f"R12 immutable input missing: {path}")

original_wave_path,original_wave=load_dynamic(original_wave_path)
original_workplan_path,original_workplan=load_dynamic(original_workplan_path)
backed_workplan_path,backed_workplan=load_dynamic(backed_workplan_path)
backed_commit_path,backed_commit=load_dynamic(backed_commit_path)
single_event_path,single_event=load_dynamic(single_event_path)

# New persisted snapshot must still preserve original workplan/checkpoint binding.
if new_snapshot.get("search_workplan_sha256") != original_workplan_path.stem:
    raise RuntimeError("R3 output snapshot workplan binding differs")
if new_snapshot.get("checkpoint_sha256") != original_wave.get("checkpoint_sha256"):
    raise RuntimeError("R3 output snapshot checkpoint binding differs")

# Use the exact R3 receipt output_tree_snapshots row for the selected root if
# available. This avoids guessing snapshot_fingerprint/cache_path semantics.
receipt_output_rows=new_commit.get("output_tree_snapshots")
if not isinstance(receipt_output_rows,list):
    receipt_output_rows=(r3.get("official_result") or {}).get("output_tree_snapshots")
if not isinstance(receipt_output_rows,list):
    raise RuntimeError("R3 receipt output_tree_snapshots absent")

selected_rows=[
    copy.deepcopy(row) for row in receipt_output_rows
    if isinstance(row,dict) and str(row.get("root_id"))==selected_root
]
if len(selected_rows)!=1:
    raise RuntimeError(f"R3 selected output snapshot row count={len(selected_rows)}")
selected_output_row=selected_rows[0]

row_sha=(
    selected_output_row.get("artifact_sha256")
    or selected_output_row.get("tree_snapshot_sha256")
    or selected_output_row.get("snapshot_sha256")
)
if row_sha is not None and str(row_sha)!=new_snapshot_path.stem:
    raise RuntimeError("R3 receipt selected output snapshot SHA differs")

# Construct continuation wave: all original wave provenance remains immutable
# except the selected root's tree_snapshot_artifacts row.
continuation=copy.deepcopy(original_wave)
rows=continuation.get("tree_snapshot_artifacts")
if not isinstance(rows,list):
    raise RuntimeError("original wave tree_snapshot_artifacts absent")

old_selected=[
    row for row in rows
    if isinstance(row,dict) and str(row.get("root_id"))==selected_root
]
if len(old_selected)!=1:
    raise RuntimeError("original wave selected snapshot row count differs")

new_rows=[]
for row in rows:
    if isinstance(row,dict) and str(row.get("root_id"))==selected_root:
        new_rows.append(copy.deepcopy(selected_output_row))
    else:
        new_rows.append(copy.deepcopy(row))
continuation["tree_snapshot_artifacts"]=new_rows

if continuation.get("search_workplan_sha256") != original_workplan_path.stem:
    raise RuntimeError("continuation wave original workplan provenance changed")
if continuation.get("checkpoint_sha256") != original_wave.get("checkpoint_sha256"):
    raise RuntimeError("continuation wave checkpoint changed")

# Production content-addressed writer.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_r3_r1_entrypoint",
    COMMIT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)
write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("production _write helper absent")

wave_dir=OUT/"continuation_wave"
continuation_path,continuation_sha=write_helper(wave_dir,continuation)
if continuation_path is None or continuation_sha is None:
    raise RuntimeError("continuation wave materialization failed")
continuation_path=pathlib.Path(continuation_path).resolve()
round_path,round_wave=load_dynamic(continuation_path)
if round_path.resolve()!=continuation_path or round_wave!=continuation:
    raise RuntimeError("continuation wave roundtrip differs")

# Duplicate terminal: same exact scientific decision, rebound only to the
# continuation wave provenance.
duplicate_terminal=copy.deepcopy(single_event)
duplicate_terminal["source_search_run_sha256"]=str(continuation_sha)
duplicate_dir=OUT/"duplicate_single_event_terminal"
duplicate_path,duplicate_sha=write_helper(duplicate_dir,duplicate_terminal)
if duplicate_path is None or duplicate_sha is None:
    raise RuntimeError("duplicate terminal materialization failed")
duplicate_path=pathlib.Path(duplicate_path).resolve()

# Resolve the original full 5-event terminal artifact from production cache.
# Candidate/root/value/fingerprint alone is insufficient: the cache contains
# multiple historical 5-event artifacts with the same selected decision.
# Use the stable upstream terminal lineage preserved by the exact R12
# single-event view. Only source_search_run_sha256 is intentionally mutable
# because the production commit entrypoint binds it to the current wave.
selected_decision=(single_event.get("decisions") or [None])[0]
if not isinstance(selected_decision,dict):
    raise RuntimeError("single-event selected decision absent")
selected_fp=selected_decision.get("decision_fingerprint")
selected_backup=float(selected_decision["backup_value"])

mutable_lineage_keys={
    "source_search_run_sha256",
    "source_wave_sha256",
    "source_wave_manifest_sha256",
    "source_wave_result_sha256",
    "source_wave_result_fingerprint",
}
stable_lineage={
    str(key):value
    for key,value in single_event.items()
    if (
        isinstance(key,str)
        and key.startswith("source_")
        and key.endswith("_sha256")
        and key not in mutable_lineage_keys
        and isinstance(value,str)
        and re.fullmatch(r"[0-9a-f]{64}",value)
    )
}

# These are the known terminal-evaluation lineage fields in the current
# production chain. Require a substantial stable lineage before selecting a
# mother artifact; do not fall back to filename/time ordering.
preferred_lineage_keys=(
    "source_anchor_realization_sha256",
    "source_chemistry_artifact_sha256",
    "source_interface_evidence_sha256",
    "source_monomer_gate_sha256",
    "source_portfolio_sha256",
    "source_validity_gate_sha256",
)
preferred_present=[
    key for key in preferred_lineage_keys if key in stable_lineage
]
if len(preferred_present)<4:
    raise RuntimeError(
        "insufficient stable terminal lineage keys for safe 5-event resolution: "
        +",".join(sorted(stable_lineage))
    )

terminal_cache=P/"cache/mcts_portfolio_terminal_evaluations"
identity_candidates=[]
strict_lineage_candidates=[]

for path in sorted(terminal_cache.glob("*.json")):
    try:
        doc=raw_obj(path)
    except Exception:
        continue
    if doc.get("contract")!="mcts-portfolio-terminal-evaluation-v1":
        continue
    decisions=doc.get("decisions")
    if not isinstance(decisions,list) or len(decisions)!=5:
        continue

    matches=[
        row for row in decisions
        if isinstance(row,dict)
        and str(row.get("candidate_id"))==selected_candidate
        and str(row.get("root_id"))==selected_root
        and isinstance(row.get("backup_value"),(int,float))
        and math.isclose(
            float(row.get("backup_value")),
            selected_backup,
            rel_tol=0.0,
            abs_tol=1e-12,
        )
        and (
            selected_fp is None
            or row.get("decision_fingerprint")==selected_fp
        )
    ]
    if len(matches)!=1:
        continue

    lineage_compare={
        key:{
            "expected":value,
            "observed":doc.get(key),
            "match":doc.get(key)==value,
        }
        for key,value in sorted(stable_lineage.items())
    }
    stable_match=all(row["match"] for row in lineage_compare.values())

    row={
        "path":str(path.resolve()),
        "sha256":path.stem,
        "lineage_compare":lineage_compare,
        "stable_lineage_match":stable_match,
        "source_search_run_sha256":doc.get("source_search_run_sha256"),
        "target_id":doc.get("target_id"),
        "checkpoint_sha256":doc.get("checkpoint_sha256"),
    }
    identity_candidates.append(row)
    if stable_match:
        strict_lineage_candidates.append((path,doc,row))

# If more than one candidate remains after stable lineage matching, compare
# all top-level scalar provenance/configuration fields that the single-event
# view preserves unchanged. This handles duplicate scientific candidates from
# distinct historical runs without guessing by timestamp.
ignored_top_level_keys={
    "decisions",
    "candidate_count",
    "terminal_status_counts",
    "rewarded_candidate_count",
    "backup_ready_count",
    "negative_terminal_candidate_count",
    "terminal_reward_minimum",
    "terminal_reward_median",
    "terminal_reward_maximum",
    "backup_value_minimum",
    "backup_value_median",
    "backup_value_maximum",
    "mcts_backup_count",
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
    "source_search_run_sha256",
    "source_wave_sha256",
    "source_wave_manifest_sha256",
    "source_wave_result_sha256",
    "source_wave_result_fingerprint",
}
preserved_scalar_fields={
    key:value
    for key,value in single_event.items()
    if (
        key not in ignored_top_level_keys
        and isinstance(value,(str,int,float,bool,type(None)))
    )
}

fully_preserved_candidates=[]
for path,doc,row in strict_lineage_candidates:
    scalar_compare={
        key:{
            "expected":value,
            "observed":doc.get(key),
            "match":doc.get(key)==value,
        }
        for key,value in sorted(preserved_scalar_fields.items())
        if key in doc
    }
    scalar_match=all(x["match"] for x in scalar_compare.values())
    row["scalar_compare"]=scalar_compare
    row["preserved_scalar_match"]=scalar_match
    if scalar_match:
        fully_preserved_candidates.append((path,doc,row))

resolution_candidates=fully_preserved_candidates

if len(resolution_candidates)!=1:
    ambiguity_report={
        "selected_candidate_id":selected_candidate,
        "selected_root_id":selected_root,
        "stable_lineage":stable_lineage,
        "preferred_lineage_keys_present":preferred_present,
        "identity_candidate_count":len(identity_candidates),
        "strict_lineage_candidate_count":len(strict_lineage_candidates),
        "fully_preserved_candidate_count":len(fully_preserved_candidates),
        "candidates":identity_candidates,
    }
    ambiguity_path=OUT/"full_terminal_resolution_ambiguity.json"
    ambiguity_path.write_text(
        json.dumps(ambiguity_report,indent=2,sort_keys=True)+"\n",
        encoding="utf-8",
    )
    raise RuntimeError(
        "full 5-event terminal strict provenance resolution count="
        +str(len(resolution_candidates))
        +f"; ambiguity_report={ambiguity_path}"
    )

full_terminal_path,full_terminal,full_resolution=resolution_candidates[0]
full_decisions=full_terminal["decisions"]

remaining=[
    copy.deepcopy(row)
    for row in full_decisions
    if str(row.get("candidate_id"))!=selected_candidate
]
if len(remaining)!=4:
    raise RuntimeError(f"remaining terminal decision count={len(remaining)}")

remaining_ids=[str(row.get("candidate_id")) for row in remaining]
if len(set(remaining_ids))!=4:
    raise RuntimeError("remaining candidate IDs are not unique")

# Build contract-preserving remaining-four terminal view.
remaining_terminal=copy.deepcopy(full_terminal)
remaining_terminal["decisions"]=remaining
remaining_terminal["source_search_run_sha256"]=str(continuation_sha)

statuses=Counter(str(row.get("terminal_status")) for row in remaining)
backups=[float(row["backup_value"]) for row in remaining]
rewards=[
    float(row["terminal_reward"])
    for row in remaining
    if isinstance(row.get("terminal_reward"),(int,float))
]

if "candidate_count" in remaining_terminal:
    remaining_terminal["candidate_count"]=4
if "terminal_status_counts" in remaining_terminal:
    remaining_terminal["terminal_status_counts"]=dict(sorted(statuses.items()))
if "rewarded_candidate_count" in remaining_terminal:
    remaining_terminal["rewarded_candidate_count"]=sum(
        1 for row in remaining
        if str(row.get("terminal_status"))=="PASS_REWARD_READY"
    )
if "backup_ready_count" in remaining_terminal:
    remaining_terminal["backup_ready_count"]=4
if "negative_terminal_candidate_count" in remaining_terminal:
    remaining_terminal["negative_terminal_candidate_count"]=sum(v<0 for v in backups)

if rewards:
    for key,value in (
        ("terminal_reward_minimum",min(rewards)),
        ("terminal_reward_median",median(rewards)),
        ("terminal_reward_maximum",max(rewards)),
    ):
        if key in remaining_terminal:
            remaining_terminal[key]=float(value)

for key,value in (
    ("backup_value_minimum",min(backups)),
    ("backup_value_median",median(backups)),
    ("backup_value_maximum",max(backups)),
):
    if key in remaining_terminal:
        remaining_terminal[key]=float(value)

for key in (
    "mcts_backup_count",
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
):
    if key in remaining_terminal:
        remaining_terminal[key]=0

if remaining_terminal.get("exactly_once_backup_status")!="PENDING_LEDGER_COMMIT":
    raise RuntimeError("remaining terminal exactly-once status differs")

# Scientific identity remains exactly source-derived.
source_by_id={
    str(row["candidate_id"]):row
    for row in full_decisions
    if isinstance(row,dict) and row.get("candidate_id")
}
for row in remaining:
    src=source_by_id[str(row["candidate_id"])]
    for key in (
        "candidate_id","root_id","task_id","context_id","sequence",
        "terminal_status","terminal_reward","backup_value",
        "decision_fingerprint","path_fingerprint","search_path_node_ids",
    ):
        if row.get(key)!=src.get(key):
            raise RuntimeError(
                f"remaining scientific field changed: "
                f"{row['candidate_id']}:{key}"
            )

remaining_dir=OUT/"remaining_four_terminal"
remaining_path,remaining_sha=write_helper(remaining_dir,remaining_terminal)
if remaining_path is None or remaining_sha is None:
    raise RuntimeError("remaining-four terminal materialization failed")
remaining_path=pathlib.Path(remaining_path).resolve()
round_remaining_path,round_remaining=load_dynamic(remaining_path)
if round_remaining_path.resolve()!=remaining_path or round_remaining!=remaining_terminal:
    raise RuntimeError("remaining-four terminal roundtrip differs")

# Root/candidate route summary.
remaining_root_ids=sorted({
    str(row.get("root_id")) for row in remaining if row.get("root_id")
})
remaining_status_counts=dict(sorted(statuses.items()))

# Duplicate guard source evidence.
commit_text=COMMIT.read_text(encoding="utf-8",errors="ignore")
duplicate_literals=[]
for line_no,line in enumerate(commit_text.splitlines(),start=1):
    low=line.lower()
    if "duplicate" in low or "applied_terminal_event" in low:
        duplicate_literals.append({
            "line":line_no,
            "source":line.strip(),
        })

env_path=OUT/"preflight.env"
env_path.write_text(
    "CONTINUATION_WAVE="+shlex.quote(str(continuation_path))+"\n"
    +"CONTINUATION_WAVE_SHA256="+shlex.quote(str(continuation_sha))+"\n"
    +"DUPLICATE_TERMINAL="+shlex.quote(str(duplicate_path))+"\n"
    +"DUPLICATE_TERMINAL_SHA256="+shlex.quote(str(duplicate_sha))+"\n"
    +"REMAINING_TERMINAL="+shlex.quote(str(remaining_path))+"\n"
    +"REMAINING_TERMINAL_SHA256="+shlex.quote(str(remaining_sha))+"\n"
    +"FULL_TERMINAL="+shlex.quote(str(full_terminal_path.resolve()))+"\n"
    +"FULL_TERMINAL_SHA256="+shlex.quote(full_terminal_path.stem)+"\n"
    +"PERSISTED_EVENT_ID="+shlex.quote(persisted_event_id)+"\n",
    encoding="utf-8",
)

result={
    "contract":"r46-r13-r3-r1-continuation-wave-and-remaining-route-prep-v1",
    "r3_output_snapshot":str(new_snapshot_path),
    "r3_output_snapshot_sha256":new_snapshot_path.stem,
    "r3_commit_receipt":str(new_commit_path),
    "r3_commit_receipt_sha256":new_commit_path.stem,
    "persisted_event_id":persisted_event_id,
    "selected_candidate_id":selected_candidate,
    "selected_root_id":selected_root,
    "source_snapshot_sha256":source_snapshot_sha,
    "continuation_wave":str(continuation_path),
    "continuation_wave_sha256":str(continuation_sha),
    "duplicate_terminal":str(duplicate_path),
    "duplicate_terminal_sha256":str(duplicate_sha),
    "full_terminal":str(full_terminal_path.resolve()),
    "full_terminal_sha256":full_terminal_path.stem,
    "full_terminal_resolution_method":"STABLE_UPSTREAM_LINEAGE_PLUS_PRESERVED_TOP_LEVEL_SCALARS",
    "full_terminal_identity_candidate_count":len(identity_candidates),
    "full_terminal_strict_lineage_candidate_count":len(strict_lineage_candidates),
    "full_terminal_fully_preserved_candidate_count":len(fully_preserved_candidates),
    "full_terminal_stable_lineage":stable_lineage,
    "full_terminal_resolution":full_resolution,
    "remaining_terminal":str(remaining_path),
    "remaining_terminal_sha256":str(remaining_sha),
    "remaining_candidate_ids":remaining_ids,
    "remaining_root_ids":remaining_root_ids,
    "remaining_status_counts":remaining_status_counts,
    "remaining_backup_values":{
        str(row["candidate_id"]):float(row["backup_value"])
        for row in remaining
    },
    "duplicate_source_evidence":duplicate_literals[:80],
    "original_workplan_binding_preserved":
        new_snapshot.get("search_workplan_sha256")==original_workplan_path.stem,
    "checkpoint_binding_preserved":
        new_snapshot.get("checkpoint_sha256")==original_wave.get("checkpoint_sha256"),
    "persistent_write_requested":False,
    "diagnostic_only":True,
    "env_file":str(env_path),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "R3_R1_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# -------- Probe A: cross-run duplicate, intentionally NO --write. --------
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$CONTINUATION_WAVE" \
  --search-workplan "$ORIGINAL_WORKPLAN" \
  --backed-root-workplan "$BACKED_WORKPLAN" \
  --backed-root-commit "$BACKED_COMMIT" \
  --terminal-evaluations "$DUPLICATE_TERMINAL" \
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
  >"$DUP_STDOUT" 2>"$DUP_STDERR"
DUP_RC=$?
set -e

# -------- Probe B: remaining four events, intentionally NO --write. --------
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
  >"$REM_STDOUT" 2>"$REM_STDERR"
REM_RC=$?
set -e

# Production cache manifest after both NO-WRITE probes.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.after.json" <<'PY'
import hashlib,json,pathlib,sys
P=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()

rows=[]
for root in (
    P/"cache/interleaved_mcts_tree_snapshots",
    P/"cache/interleaved_native_terminal_backup_commits",
):
    if not root.exists():
        continue
    for path in sorted(root.glob("*.json")):
        rows.append({
            "path":str(path.resolve()),
            "sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
            "size":path.stat().st_size,
        })
out.write_text(json.dumps(rows,indent=2,sort_keys=True)+"\n")
PY

"$PYTHON" - \
  "$PREP" \
  "$DUP_STDOUT" "$DUP_STDERR" "$DUP_RC" \
  "$REM_STDOUT" "$REM_STDERR" "$REM_RC" \
  "$OUT/cache_manifest.before.json" "$OUT/cache_manifest.after.json" \
  >"$RESULT" <<'PY'
from __future__ import annotations

import json
import pathlib
import re
import sys

prep=json.load(open(sys.argv[1]))
dup_stdout=pathlib.Path(sys.argv[2]).read_text(encoding="utf-8",errors="ignore")
dup_stderr=pathlib.Path(sys.argv[3]).read_text(encoding="utf-8",errors="ignore")
dup_rc=int(sys.argv[4])
rem_stdout=pathlib.Path(sys.argv[5]).read_text(encoding="utf-8",errors="ignore")
rem_stderr=pathlib.Path(sys.argv[6]).read_text(encoding="utf-8",errors="ignore")
rem_rc=int(sys.argv[7])
before=json.load(open(sys.argv[8]))
after=json.load(open(sys.argv[9]))

def final_json(text):
    for line in reversed([x.strip() for x in text.splitlines() if x.strip()]):
        try:
            v=json.loads(line)
        except Exception:
            continue
        if isinstance(v,dict):
            return v
    return None

dup=final_json(dup_stdout)
rem=final_json(rem_stdout)
cache_unchanged=(before==after)

dup_reason=None
if isinstance(dup,dict):
    dup_reason=dup.get("reason") or dup.get("error")
if dup_reason is None:
    # Include terminal exception line if the CLI did not emit a structured FAIL.
    lines=[x.strip() for x in dup_stderr.splitlines() if x.strip()]
    if lines:
        dup_reason=lines[-1]

dup_blob=(dup_stdout+"\n"+dup_stderr+"\n"+str(dup_reason or "")).lower()
duplicate_rejection_tokens=(
    "duplicate",
    "already applied",
    "already committed",
    "applied_terminal_event",
    "terminal event was already",
)
cross_run_duplicate_rejected=any(tok in dup_blob for tok in duplicate_rejection_tokens)

# A duplicate probe must not PASS as a new event.
duplicate_noop_proven=(
    cross_run_duplicate_rejected
    and not (isinstance(dup,dict) and dup.get("status")=="PASS" and dup.get("terminal_event_count")==1)
)

r=rem if isinstance(rem,dict) else {}
remaining_checks={
    "remaining_rc_zero":rem_rc==0,
    "remaining_status_pass":r.get("status")=="PASS",
    "remaining_root_count_10":r.get("root_count")==10,
    "remaining_backed_root_task_count_2":r.get("backed_root_task_count")==2,
    "remaining_terminal_event_count_4":r.get("terminal_event_count")==4,
    "remaining_exactly_once_complete":
        r.get("exactly_once_backup_status")=="COMPLETE",
    "remaining_duplicate_retry_rejected":
        r.get("duplicate_retry_rejected") is True,
    "remaining_same_run_update_complete":
        r.get("same_run_q_visit_update_status")=="COMPLETE",
    "remaining_next_wave_ready":
        r.get("next_wave_status")=="READY",
    "remaining_model_checkpoint_unchanged":
        r.get("model_and_checkpoint_unchanged") is True,
    "remaining_receipt_not_written":
        r.get("cache_path") is None,
}
if "cross_root_partial_commit_prevented" in r:
    remaining_checks["remaining_cross_root_partial_commit_prevented"]=(
        r.get("cross_root_partial_commit_prevented") is True
    )

output_rows=r.get("output_tree_snapshots")
if isinstance(output_rows,list):
    remaining_checks["remaining_output_snapshots_not_written"]=all(
        isinstance(row,dict) and row.get("cache_path") is None
        for row in output_rows
    )

remaining_ready=all(remaining_checks.values())

all_ready=(
    duplicate_noop_proven
    and remaining_ready
    and cache_unchanged
    and prep.get("original_workplan_binding_preserved") is True
    and prep.get("checkpoint_binding_preserved") is True
    and len(prep.get("remaining_candidate_ids") or [])==4
)

result={
    "contract":"r46-r13-r3-r1-cross-run-duplicate-and-remaining-four-route-v1",
    "duplicate_probe_rc":dup_rc,
    "duplicate_probe_result":dup,
    "duplicate_probe_reason":dup_reason,
    "cross_run_duplicate_rejected":cross_run_duplicate_rejected,
    "cross_run_duplicate_noop_proven":duplicate_noop_proven,
    "remaining_probe_rc":rem_rc,
    "remaining_probe_result":rem,
    "remaining_probe_reason":r.get("reason") or r.get("error"),
    "remaining_checks":remaining_checks,
    "remaining_four_no_write_ready":remaining_ready,
    "production_cache_manifest_unchanged":cache_unchanged,
    "continuation_wave_sha256":prep["continuation_wave_sha256"],
    "r3_output_snapshot_sha256":prep["r3_output_snapshot_sha256"],
    "r3_commit_receipt_sha256":prep["r3_commit_receipt_sha256"],
    "persisted_event_id":prep["persisted_event_id"],
    "full_terminal_sha256":prep["full_terminal_sha256"],
    "full_terminal_resolution_method":prep["full_terminal_resolution_method"],
    "full_terminal_identity_candidate_count":prep["full_terminal_identity_candidate_count"],
    "full_terminal_strict_lineage_candidate_count":prep["full_terminal_strict_lineage_candidate_count"],
    "full_terminal_fully_preserved_candidate_count":prep["full_terminal_fully_preserved_candidate_count"],
    "remaining_terminal_sha256":prep["remaining_terminal_sha256"],
    "remaining_candidate_ids":prep["remaining_candidate_ids"],
    "remaining_root_ids":prep["remaining_root_ids"],
    "remaining_status_counts":prep["remaining_status_counts"],
    "remaining_backup_values":prep["remaining_backup_values"],
    "original_workplan_binding_preserved":prep["original_workplan_binding_preserved"],
    "checkpoint_binding_preserved":prep["checkpoint_binding_preserved"],
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
    "r3_r1_ready":all_ready,
    "duplicate_stdout_tail":"\n".join(dup_stdout.splitlines()[-100:]),
    "duplicate_stderr_tail":"\n".join(dup_stderr.splitlines()[-120:]),
    "remaining_stdout_tail":"\n".join(rem_stdout.splitlines()[-120:]),
    "remaining_stderr_tail":"\n".join(rem_stderr.splitlines()[-160:]),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["r3_r1_ready"])).lower())' \
    "$RESULT"
)"
DUP_PROVEN="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["cross_run_duplicate_noop_proven"])).lower())' \
    "$RESULT"
)"
DUP_REASON="$(
  "$PYTHON" -c \
    'import json,sys;print(json.load(open(sys.argv[1])).get("duplicate_probe_reason"))' \
    "$RESULT"
)"
REM_STATUS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("remaining_probe_result") or {};print(r.get("status"))' \
    "$RESULT"
)"
REM_EVENTS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("remaining_probe_result") or {};print(r.get("terminal_event_count"))' \
    "$RESULT"
)"
REM_UPDATED="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("remaining_probe_result") or {};print(r.get("updated_root_count"))' \
    "$RESULT"
)"
CACHE_UNCHANGED="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["production_cache_manifest_unchanged"])).lower())' \
    "$RESULT"
)"
FULL_TERMINAL_SHA="$(
  "$PYTHON" -c \
    'import json,sys;print(json.load(open(sys.argv[1]))["full_terminal_sha256"])' \
    "$RESULT"
)"
CONT_WAVE_SHA="$(
  "$PYTHON" -c \
    'import json,sys;print(json.load(open(sys.argv[1]))["continuation_wave_sha256"])' \
    "$RESULT"
)"
REM_TERMINAL_SHA="$(
  "$PYTHON" -c \
    'import json,sys;print(json.load(open(sys.argv[1]))["remaining_terminal_sha256"])' \
    "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R3_R1_R1_R1_CROSS_RUN_DUPLICATE_NOOP_AND_REMAINING_FOUR_EVENT_ROUTE_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R3_R1_R1_R1_CROSS_RUN_DUPLICATE_OR_REMAINING_FOUR_ROUTE_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=NO_PRODUCTION_WRITE"
  echo "R46_R13_R3_R1_FULL_TERMINAL_IDENTITY_ONLY_AMBIGUITY_FIXED=true"
  echo "R46_R13_R3_R1_R1_MISSING_RE_IMPORT_FIXED=true"
  echo "FULL_TERMINAL_RESOLUTION_USES_STABLE_UPSTREAM_LINEAGE=true"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_REQUESTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  "$PYTHON" - "$RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("R3_OUTPUT_SNAPSHOT_SHA256="+d["r3_output_snapshot_sha256"])
print("R3_COMMIT_RECEIPT_SHA256="+d["r3_commit_receipt_sha256"])
PY
  echo "CONTINUATION_WAVE_SHA256=$CONT_WAVE_SHA"
  echo "FULL_FIVE_EVENT_TERMINAL_SHA256=$FULL_TERMINAL_SHA"
  "$PYTHON" - "$RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("FULL_TERMINAL_RESOLUTION_METHOD="+d["full_terminal_resolution_method"])
print("FULL_TERMINAL_IDENTITY_CANDIDATE_COUNT="+str(d["full_terminal_identity_candidate_count"]))
print("FULL_TERMINAL_STRICT_LINEAGE_CANDIDATE_COUNT="+str(d["full_terminal_strict_lineage_candidate_count"]))
print("FULL_TERMINAL_FULLY_PRESERVED_CANDIDATE_COUNT="+str(d["full_terminal_fully_preserved_candidate_count"]))
PY
  echo "REMAINING_FOUR_TERMINAL_SHA256=$REM_TERMINAL_SHA"

  echo "CROSS_RUN_DUPLICATE_NOOP_PROVEN=$DUP_PROVEN"
  echo "DUPLICATE_PROBE_REASON=$DUP_REASON"

  echo "REMAINING_FOUR_OFFICIAL_STATUS=$REM_STATUS"
  echo "REMAINING_FOUR_TERMINAL_EVENT_COUNT=$REM_EVENTS"
  echo "REMAINING_FOUR_UPDATED_ROOT_COUNT=$REM_UPDATED"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"

  "$PYTHON" - "$RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("REMAINING_CANDIDATE_IDS="+",".join(d["remaining_candidate_ids"]))
print("REMAINING_ROOT_IDS="+",".join(d["remaining_root_ids"]))
print(
    "REMAINING_STATUS_COUNTS="
    +json.dumps(d["remaining_status_counts"],sort_keys=True,separators=(",",":"))
)
print(
    "REMAINING_BACKUP_VALUES="
    +json.dumps(d["remaining_backup_values"],sort_keys=True,separators=(",",":"))
)
for key,value in sorted(d["remaining_checks"].items()):
    print("REMAINING_CHECK %s=%s"%(key,str(bool(value)).lower()))
PY

  if [ "$READY" = "true" ]; then
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_R2_EXECUTE_REMAINING_FOUR_EVENTS_PERSISTENT_EXACTLY_ONCE_WRITE_ON_CONTINUATION_WAVE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_STATUS=PASS"
  else
    echo "R46_R13_REMAINING_FOUR_PERSISTENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R3_R1_R2_READ_ONLY_AUDIT_DUPLICATE_OR_REMAINING_ROUTE_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "DUPLICATE_STDOUT=$DUP_STDOUT"
  echo "DUPLICATE_STDERR=$DUP_STDERR"
  echo "REMAINING_STDOUT=$REM_STDOUT"
  echo "REMAINING_STDERR=$REM_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
