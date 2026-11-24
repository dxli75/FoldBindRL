#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_budget_wave_limit_authorities_${STAMP}"
REPORT="$OUT/r46_r14_r4_r1_budget_wave_limits.json"
DETAILS="$OUT/r46_r14_r4_r1_details.txt"

mkdir -p "$OUT"

fail() {
  local rc="$1"
  shift
  echo "ERROR=$*"
  exit "$rc"
}

LATEST_R4="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R4_audit_search_saturation_review_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_PERSIST="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R3_R1_audit_all_root_persistence_contract_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_EXEC="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R3_R2_execute_same_tree_continuation_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R4:-}" ] && [ -d "$LATEST_R4" ] \
  || fail 2 "R46_R14_R4_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PERSIST:-}" ] && [ -d "$LATEST_PERSIST" ] \
  || fail 2 "R46_R14_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_EXEC:-}" ] && [ -d "$LATEST_EXEC" ] \
  || fail 2 "R46_R14_R3_R2_RUN_DIR_NOT_FOUND"

R4_REPORT="$LATEST_R4/r46_r14_r4_search_saturation_review.json"
PERSIST_REPORT="$LATEST_PERSIST/r46_r14_r3_r3_r1_persistence_audit.json"
POST="$LATEST_EXEC/post_execution_audit.json"

for f in "$R4_REPORT" "$PERSIST_REPORT" "$POST"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R4_REPORT" "$PERSIST_REPORT" "$POST" \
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
R4_REPORT=pathlib.Path(sys.argv[2]).resolve()
PERSIST_REPORT=pathlib.Path(sys.argv[3]).resolve()
POST=pathlib.Path(sys.argv[4]).resolve()

def obj(path:pathlib.Path)->dict:
    value=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return value

def sha(path:pathlib.Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def walk(x:Any,path=""):
    if isinstance(x,dict):
        yield path,x
        for key,value in x.items():
            child=f"{path}.{key}" if path else str(key)
            yield from walk(value,child)
    elif isinstance(x,list):
        for idx,value in enumerate(x):
            yield from walk(value,f"{path}[{idx}]")

def scalar_fields(document:Any, pattern:re.Pattern):
    rows=[]
    for path,row in walk(document):
        if not isinstance(row,dict):
            continue
        for key,value in row.items():
            if not pattern.search(str(key)):
                continue
            if isinstance(value,(str,int,float,bool)) or value is None:
                rows.append({
                    "path":f"{path}.{key}" if path else str(key),
                    "key":str(key),
                    "value":value,
                    "value_type":type(value).__name__,
                })
    return rows

def all_strings(document:Any):
    values=[]
    if isinstance(document,str):
        values.append(document)
    elif isinstance(document,dict):
        for value in document.values():
            values.extend(all_strings(value))
    elif isinstance(document,list):
        for value in document:
            values.extend(all_strings(value))
    return values

def resolve_sha_json(hex_sha:str):
    matches=[]
    for root in (
        P/"cache",
        P/"outputs",
        P/"data",
        P/"configs",
    ):
        if not root.exists():
            continue
        for path in root.rglob(f"{hex_sha}.json"):
            if not path.is_file():
                continue
            try:
                if sha(path)!=hex_sha:
                    continue
            except Exception:
                continue
            matches.append(path.resolve())
    return list(dict.fromkeys(matches))

def content_addressed_jsons():
    rows=[]
    for root in (P/"cache",P/"outputs"):
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            if not re.fullmatch(r"[0-9a-f]{64}",path.stem):
                continue
            try:
                if sha(path)!=path.stem:
                    continue
            except Exception:
                continue
            rows.append(path.resolve())
    return rows

r4=obj(R4_REPORT)
persist=obj(PERSIST_REPORT)
post=obj(POST)

if r4.get("automated_saturation_contract_found") is not False:
    raise RuntimeError(
        "R14_R4 unexpectedly found an automated saturation contract"
    )
if r4.get("classification") != \
   "SEARCH_SATURATION_REVIEW_ROUTE_PROVEN_NO_FROZEN_AUTOMATED_STOP_CONTINUE_CONTRACT_FOUND":
    raise RuntimeError(
        "R14_R4 classification differs: "+str(r4.get("classification"))
    )
if persist.get("persistent_state_complete") is not True:
    raise RuntimeError("persistent 10-root state is not complete")

details=post.get("details") or {}
result_path_value=details.get("continuation_result_path")
if not isinstance(result_path_value,str):
    raise RuntimeError("continuation result path absent")
current_path=pathlib.Path(result_path_value).resolve()
if not current_path.exists():
    raise RuntimeError(f"continuation result missing: {current_path}")
current=obj(current_path)
if sha(current_path)!=current_path.stem:
    raise RuntimeError("current continuation result is not content-addressed")

target_id=str(current.get("target_id"))
cycle_id=str(current.get("cycle_id"))
run_id=str(current.get("run_id"))
current_wave_index=int(current.get("wave_index"))
current_total_simulations=int(current.get("total_simulation_count"))
current_sims_per_root=int(current.get("simulations_per_root"))
current_root_count=int(current.get("root_count"))

if current.get("next_stage")!="SEARCH_SATURATION_REVIEW":
    raise RuntimeError("current next_stage is not SEARCH_SATURATION_REVIEW")
if current.get("terminal_yield_status")!="NO_FRESH_TERMINAL_EVENTS":
    raise RuntimeError("current terminal yield status differs")
if int(current.get("fresh_terminal_request_count",-1))!=0:
    raise RuntimeError("current fresh terminal request count differs")
if current_total_simulations!=320 or current_sims_per_root!=32 or current_root_count!=10:
    raise RuntimeError(
        "current search dimensions differ: "
        +json.dumps({
            "total":current_total_simulations,
            "per_root":current_sims_per_root,
            "roots":current_root_count,
        },sort_keys=True)
    )

# ------------------------------------------------------------------
# Trace the persisted wave/result lineage by source-wave SHA.
# ------------------------------------------------------------------
all_ca=content_addressed_jsons()
ca_by_sha={path.stem:path for path in all_ca}

lineage=[]
lineage_errors=[]
seen=set()
cursor_path=current_path
cursor=obj(cursor_path)

for depth in range(64):
    digest=cursor_path.stem
    if digest in seen:
        lineage_errors.append(
            f"cycle detected at {digest}"
        )
        break
    seen.add(digest)

    lineage.append({
        "depth_from_current":depth,
        "path":str(cursor_path),
        "sha256":digest,
        "contract":cursor.get("contract"),
        "wave_index":cursor.get("wave_index"),
        "input_wave_index":cursor.get("input_wave_index"),
        "source_wave_manifest_sha256":
            cursor.get("source_wave_manifest_sha256"),
        "root_count":cursor.get("root_count"),
        "simulations_per_root":cursor.get("simulations_per_root"),
        "total_simulation_count":cursor.get("total_simulation_count"),
        "fresh_terminal_request_count":
            cursor.get("fresh_terminal_request_count"),
        "terminal_yield_status":cursor.get("terminal_yield_status"),
        "next_stage":cursor.get("next_stage"),
    })

    source_sha=cursor.get("source_wave_manifest_sha256")
    if not (
        isinstance(source_sha,str)
        and re.fullmatch(r"[0-9a-f]{64}",source_sha)
    ):
        break

    candidates=resolve_sha_json(source_sha)
    if not candidates:
        lineage_errors.append(
            f"source wave {source_sha} not found"
        )
        break

    # Prefer an interleaved-wave/continuation artifact. Fail closed if several
    # distinct exact-SHA files cannot be resolved by contract semantics.
    scored=[]
    for path in candidates:
        try:
            document=obj(path)
        except Exception:
            continue
        contract=str(document.get("contract") or "")
        score=0
        if "interleaved" in contract.lower():
            score+=10
        if "wave" in contract.lower() or "continuation" in contract.lower():
            score+=5
        if document.get("wave_index") is not None:
            score+=3
        scored.append((score,path,document))
    scored.sort(key=lambda row:(-row[0],str(row[1])))
    if not scored:
        lineage_errors.append(
            f"source wave {source_sha} has no parseable candidate"
        )
        break
    best_score=scored[0][0]
    best=[row for row in scored if row[0]==best_score]
    if len(best)!=1:
        lineage_errors.append(
            f"source wave {source_sha} has ambiguous candidates: "
            +",".join(str(row[1]) for row in best)
        )
        break
    _,cursor_path,cursor=best[0]

# Order oldest -> current.
lineage_ordered=list(reversed(lineage))

# Determine whether cumulative simulation accounting is exact.
simulation_rows=[]
wave_indices=[]
for row in lineage_ordered:
    total=row.get("total_simulation_count")
    wave_index=row.get("wave_index")
    if isinstance(total,int) and isinstance(wave_index,int):
        simulation_rows.append({
            "wave_index":wave_index,
            "total_simulation_count":total,
            "sha256":row["sha256"],
        })
        wave_indices.append(wave_index)

unique_wave_indices=sorted(set(wave_indices))
wave_index_unique=len(unique_wave_indices)==len(wave_indices)
wave_index_contiguous=(
    bool(unique_wave_indices)
    and unique_wave_indices
    ==list(range(unique_wave_indices[0],unique_wave_indices[-1]+1))
)
current_index_present=(
    bool(unique_wave_indices)
    and unique_wave_indices[-1]==current_wave_index
)
cumulative_simulations=sum(
    row["total_simulation_count"] for row in simulation_rows
)
cumulative_simulations_exact=(
    not lineage_errors
    and wave_index_unique
    and wave_index_contiguous
    and current_index_present
    and len(simulation_rows)==len(lineage_ordered)
)

# ------------------------------------------------------------------
# Gather direct config provenance from current + lineage artifacts.
# ------------------------------------------------------------------
artifact_docs=[current]
for row in lineage_ordered:
    path=pathlib.Path(row["path"])
    if path==current_path:
        continue
    try:
        artifact_docs.append(obj(path))
    except Exception:
        pass

direct_config_paths=set()
direct_config_shas=set()
for document in artifact_docs:
    for value in all_strings(document):
        if not isinstance(value,str):
            continue
        if "configs/learning_cycles/" in value and value.endswith(".json"):
            p=pathlib.Path(value)
            if not p.is_absolute():
                p=P/value
            if p.exists():
                direct_config_paths.add(p.resolve())
        if re.fullmatch(r"[0-9a-f]{64}",value):
            direct_config_shas.add(value)

# Include JSON state documents that exactly match target/cycle/run and carry
# config references.
state_matches=[]
for root in (
    P/"runs",
    P/"outputs",
    P/"cache",
):
    if not root.exists():
        continue
    for path in root.rglob("*.json"):
        try:
            if path.stat().st_size>10_000_000:
                continue
            document=obj(path)
        except Exception:
            continue
        ids=(
            str(document.get("target_id")),
            str(document.get("cycle_id")),
            str(document.get("run_id")),
        )
        if ids!=(target_id,cycle_id,run_id):
            continue
        refs=[
            value for value in all_strings(document)
            if isinstance(value,str)
            and "configs/learning_cycles/" in value
            and value.endswith(".json")
        ]
        if refs:
            state_matches.append({
                "path":str(path.resolve()),
                "config_refs":refs,
            })
            for value in refs:
                p=pathlib.Path(value)
                if not p.is_absolute():
                    p=P/value
                if p.exists():
                    direct_config_paths.add(p.resolve())

# ------------------------------------------------------------------
# Enumerate learning-cycle configs and extract budget/wave-limit fields.
# ------------------------------------------------------------------
budget_key_re=re.compile(
    r"(budget|wave|simulation|patience|stagn|satur|fresh|terminal|"
    r"candidate|max_|min_|limit|stop|continue)",
    re.I,
)
hard_stop_key_re=re.compile(
    r"(max_.*wave|wave_.*limit|max_wave|wave_limit|"
    r"simulation_.*budget|total_.*simulation|max_.*simulation|"
    r"search_.*budget|mcts_.*budget|"
    r"patience|consecutive_.*fresh|max_.*no_.*fresh|"
    r"stagnation_.*window|saturation_.*threshold)",
    re.I,
)
runtime_signature={
    "simulations_per_root":32,
    "inference_batch_size":16,
    "terminal_candidate_budget":16,
    "maximum_candidates_per_root":2,
    "on_demand_candidate_limit":8,
    "on_demand_cumulative_probability":0.95,
}

def recursive_key_values(document:Any):
    rows=[]
    for path,row in walk(document):
        if not isinstance(row,dict):
            continue
        for key,value in row.items():
            rows.append({
                "path":f"{path}.{key}" if path else str(key),
                "key":str(key),
                "value":value,
            })
    return rows

config_rows=[]
config_root=P/"configs"/"learning_cycles"
if config_root.exists():
    for path in sorted(config_root.glob("*.json")):
        try:
            document=obj(path)
        except Exception:
            continue
        fields=recursive_key_values(document)

        target_values={
            str(row["value"])
            for row in fields
            if row["key"]=="target_id"
            and isinstance(row["value"],(str,int))
        }
        target_match=(
            not target_values
            or target_id in target_values
        )

        budget_fields=[
            row for row in fields
            if budget_key_re.search(row["key"])
            and isinstance(row["value"],(str,int,float,bool))
        ]
        hard_stop_fields=[
            row for row in budget_fields
            if hard_stop_key_re.search(row["key"])
        ]

        signature_matches={}
        for key,expected in runtime_signature.items():
            values=[
                row["value"] for row in fields
                if row["key"]==key
                and isinstance(row["value"],(int,float))
                and not isinstance(row["value"],bool)
            ]
            if values:
                signature_matches[key]=any(
                    abs(float(value)-float(expected))<=1e-12
                    for value in values
                )

        direct_path=path.resolve() in direct_config_paths
        content_digest=sha(path)
        direct_sha=(
            content_digest in direct_config_shas
            or path.stem in direct_config_shas
        )
        all_signature_exact=(
            bool(signature_matches)
            and all(signature_matches.values())
        )

        score=0
        if direct_path:
            score+=1000
        if direct_sha:
            score+=800
        if target_match:
            score+=100
        if all_signature_exact:
            score+=200
        score+=10*sum(1 for value in signature_matches.values() if value)

        config_rows.append({
            "path":str(path.resolve()),
            "sha256":content_digest,
            "target_values":sorted(target_values),
            "target_match":target_match,
            "direct_path_reference":direct_path,
            "direct_sha_reference":direct_sha,
            "runtime_signature_matches":signature_matches,
            "all_runtime_signature_fields_match":all_signature_exact,
            "budget_fields":budget_fields,
            "hard_stop_fields":hard_stop_fields,
            "score":score,
        })

config_rows.sort(key=lambda row:(-row["score"],row["path"]))

direct_configs=[
    row for row in config_rows
    if row["direct_path_reference"] or row["direct_sha_reference"]
]
signature_configs=[
    row for row in config_rows
    if row["target_match"] and row["all_runtime_signature_fields_match"]
]

if len(direct_configs)==1:
    selected_config=direct_configs[0]
    config_authority="DIRECT_ARTIFACT_OR_STATE_REFERENCE"
elif len(direct_configs)>1:
    selected_config=None
    config_authority="AMBIGUOUS_DIRECT_CONFIG_REFERENCES"
elif len(signature_configs)==1:
    selected_config=signature_configs[0]
    config_authority="UNIQUE_TARGET_AND_RUNTIME_SIGNATURE_MATCH_INFERRED"
else:
    selected_config=None
    config_authority="NO_UNIQUE_CONFIG_AUTHORITY"

# ------------------------------------------------------------------
# Trace hard-stop fields into production source to see if they are consumed.
# ------------------------------------------------------------------
source_paths=[]
for root in (P/"src"/"foldbindrl",P/"scripts"):
    if root.exists():
        source_paths.extend(root.rglob("*.py"))

def source_hits_for_key(key):
    hits=[]
    token_re=re.compile(
        r'(?:"|\')'+re.escape(key)+r'(?:"|\')'
        r'|\.get\(\s*(?:"|\')'+re.escape(key)+r'(?:"|\')'
        r'|\['+r'\s*(?:"|\')'+re.escape(key)+r'(?:"|\')\s*\]'
    )
    for path in source_paths:
        try:
            if path.stat().st_size>5_000_000:
                continue
            text=path.read_text(encoding="utf-8",errors="ignore")
        except Exception:
            continue
        if key not in text:
            continue
        lines=text.splitlines()
        for line_no,line in enumerate(lines,1):
            if not token_re.search(line):
                continue
            lo=max(1,line_no-2)
            hi=min(len(lines),line_no+3)
            hits.append({
                "path":str(path.resolve()),
                "line":line_no,
                "excerpt":"\n".join(
                    f"{n}:{lines[n-1]}"
                    for n in range(lo,hi+1)
                ),
            })
    return hits

selected_hard_stop_fields=[]
if selected_config is not None:
    for row in selected_config["hard_stop_fields"]:
        hits=source_hits_for_key(row["key"])
        selected_hard_stop_fields.append({
            **row,
            "source_hits":hits,
            "source_hit_count":len(hits),
        })

active_hard_stop_fields=[
    row for row in selected_hard_stop_fields
    if row["source_hit_count"]>0
]

# ------------------------------------------------------------------
# Compute decision only when semantics are explicit enough.
# ------------------------------------------------------------------
remaining_budget_decision=None
decision_reason=None
active_limits=[]

for row in active_hard_stop_fields:
    key=row["key"]
    value=row["value"]
    if not isinstance(value,(int,float)) or isinstance(value,bool):
        continue
    low=key.lower()

    if re.search(r"(max_.*wave|wave_.*limit|max_wave|wave_limit)",low):
        limit=int(value)
        active_limits.append({
            "kind":"MAX_WAVE_INDEX_OR_COUNT",
            "key":key,
            "value":limit,
            "field_path":row["path"],
            "source_hit_count":row["source_hit_count"],
        })
    elif re.search(
        r"(simulation_.*budget|total_.*simulation|max_.*simulation|"
        r"search_.*budget|mcts_.*budget)",
        low,
    ):
        limit=int(value)
        active_limits.append({
            "kind":"TOTAL_SIMULATION_BUDGET",
            "key":key,
            "value":limit,
            "field_path":row["path"],
            "source_hit_count":row["source_hit_count"],
        })

# We do not guess max-wave count-vs-index semantics. A total simulation budget
# can be applied only when cumulative accounting is exact.
simulation_limits=[
    row for row in active_limits
    if row["kind"]=="TOTAL_SIMULATION_BUDGET"
]
if len(simulation_limits)==1 and cumulative_simulations_exact:
    limit=simulation_limits[0]["value"]
    next_wave_cost=current_root_count*current_sims_per_root
    used=cumulative_simulations
    remaining=limit-used
    can_run_next=remaining>=next_wave_cost
    remaining_budget_decision={
        "kind":"TOTAL_SIMULATION_BUDGET",
        "limit":limit,
        "used_exact":used,
        "remaining":remaining,
        "next_wave_cost":next_wave_cost,
        "can_run_next_wave":can_run_next,
    }
    decision_reason=(
        "EXACT_ACTIVE_TOTAL_SIMULATION_BUDGET"
    )

# If no exact decision authority exists, report fail-closed.
if remaining_budget_decision is not None:
    if remaining_budget_decision["can_run_next_wave"]:
        classification=(
            "EXISTING_ACTIVE_BUDGET_AUTHORITY_PERMITS_NEXT_SAME_TREE_WAVE"
        )
        next_action=(
            "R46_R14_R4_R2_BUILD_NEXT_WAVE_FROM_LATEST_10_ROOT_PERSISTED_"
            "STATE_UNDER_EXISTING_BUDGET"
        )
    else:
        classification=(
            "EXISTING_ACTIVE_BUDGET_AUTHORITY_BLOCKS_NEXT_WAVE"
        )
        next_action=(
            "R46_R14_R4_R2_STOP_SEARCH_AT_EXISTING_BUDGET_LIMIT_AND_ROUTE_"
            "TO_REPLAY_READINESS_REVIEW"
        )
elif active_limits:
    classification=(
        "EXISTING_LIMIT_FIELDS_FOUND_BUT_STOP_CONTINUE_SEMANTICS_NOT_"
        "SUFFICIENTLY_EXPLICIT_FOR_AUTOMATIC_DECISION"
    )
    next_action=(
        "R46_R14_R4_R2_TRACE_ACTIVE_LIMIT_CONSUMER_SEMANTICS_BEFORE_"
        "CONTINUE_OR_STOP"
    )
elif selected_config is not None:
    classification=(
        "GOVERNING_CONFIG_RESOLVED_NO_ACTIVE_TOTAL_SEARCH_STOP_LIMIT_FOUND"
    )
    next_action=(
        "R46_R14_R4_R2_FREEZE_EXPLICIT_SEARCH_SATURATION_REVIEW_POLICY_"
        "BEFORE_ANY_ADDITIONAL_WAVE"
    )
else:
    classification=(
        "NO_UNIQUE_GOVERNING_CONFIG_OR_ACTIVE_BUDGET_AUTHORITY_RESOLVED"
    )
    next_action=(
        "R46_R14_R4_R2_TRACE_LEARNING_CYCLE_CONFIG_PROVENANCE_OR_FREEZE_"
        "EXPLICIT_SATURATION_POLICY"
    )

report={
    "contract":"r46-r14-r4-r1-budget-wave-limit-authority-audit-v1",
    "audit_mode":"READ_ONLY_CONFIG_LINEAGE_AND_SOURCE_CONSUMER_AUDIT",
    "classification":classification,
    "next_action":next_action,
    "target_id":target_id,
    "cycle_id":cycle_id,
    "run_id":run_id,
    "current_continuation_result_path":str(current_path),
    "current_continuation_result_sha256":current_path.stem,
    "current_wave_index":current_wave_index,
    "current_root_count":current_root_count,
    "current_simulations_per_root":current_sims_per_root,
    "current_wave_simulations":current_total_simulations,
    "lineage_records":lineage_ordered,
    "lineage_errors":lineage_errors,
    "lineage_record_count":len(lineage_ordered),
    "simulation_rows":simulation_rows,
    "wave_indices":unique_wave_indices,
    "wave_index_unique":wave_index_unique,
    "wave_index_contiguous":wave_index_contiguous,
    "cumulative_simulations":cumulative_simulations,
    "cumulative_simulations_exact":cumulative_simulations_exact,
    "direct_config_paths":sorted(str(x) for x in direct_config_paths),
    "direct_config_sha_reference_count":len(direct_config_shas),
    "state_config_reference_matches":state_matches,
    "config_candidates":config_rows,
    "direct_config_candidate_count":len(direct_configs),
    "runtime_signature_config_candidate_count":len(signature_configs),
    "selected_config":selected_config,
    "config_authority":config_authority,
    "selected_hard_stop_fields":selected_hard_stop_fields,
    "active_hard_stop_fields":active_hard_stop_fields,
    "active_limits":active_limits,
    "remaining_budget_decision":remaining_budget_decision,
    "decision_reason":decision_reason,
    "real_search_state":{
        "fresh_terminal_request_count":
            int(current.get("fresh_terminal_request_count",-1)),
        "terminal_yield_status":current.get("terminal_yield_status"),
        "next_stage":current.get("next_stage"),
        "persistent_state_complete":
            persist.get("persistent_state_complete") is True,
    },
    "source_modified":False,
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

print("BUDGET_CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
print("TARGET_ID="+d["target_id"])
print("CYCLE_ID="+d["cycle_id"])
print("RUN_ID="+d["run_id"])
print("CURRENT_WAVE_INDEX="+str(d["current_wave_index"]))
print("CURRENT_WAVE_SIMULATIONS="+str(d["current_wave_simulations"]))
print("LINEAGE_RECORD_COUNT="+str(d["lineage_record_count"]))
print("WAVE_INDICES="+",".join(str(x) for x in d["wave_indices"]))
print(
    "CUMULATIVE_SIMULATIONS_EXACT="
    +str(bool(d["cumulative_simulations_exact"])).lower()
)
print("CUMULATIVE_SIMULATIONS="+str(d["cumulative_simulations"]))
print("CONFIG_AUTHORITY="+d["config_authority"])
print(
    "DIRECT_CONFIG_CANDIDATE_COUNT="
    +str(d["direct_config_candidate_count"])
)
print(
    "RUNTIME_SIGNATURE_CONFIG_CANDIDATE_COUNT="
    +str(d["runtime_signature_config_candidate_count"])
)
selected=d.get("selected_config")
if isinstance(selected,dict):
    print("SELECTED_CONFIG="+selected["path"])
    print("SELECTED_CONFIG_SHA256="+selected["sha256"])
    print(
        "SELECTED_CONFIG_HARD_STOP_FIELD_COUNT="
        +str(len(selected["hard_stop_fields"]))
    )
print(
    "ACTIVE_HARD_STOP_FIELD_COUNT="
    +str(len(d["active_hard_stop_fields"]))
)
print("ACTIVE_LIMIT_COUNT="+str(len(d["active_limits"])))

for row in d["lineage_records"]:
    print(
        "LINEAGE "
        f"wave_index={row['wave_index']} "
        f"sha={row['sha256']} "
        f"simulations={row['total_simulation_count']} "
        f"fresh={row['fresh_terminal_request_count']} "
        f"next_stage={row['next_stage']}"
    )

for row in d["active_hard_stop_fields"][:20]:
    print(
        "ACTIVE_STOP_FIELD "
        f"path={row['path']} key={row['key']} value={row['value']} "
        f"source_hits={row['source_hit_count']}"
    )

for row in d["active_limits"]:
    print(
        "ACTIVE_LIMIT "
        f"kind={row['kind']} key={row['key']} value={row['value']} "
        f"path={row['field_path']} source_hits={row['source_hit_count']}"
    )

decision=d.get("remaining_budget_decision")
if isinstance(decision,dict):
    print("BUDGET_DECISION_KIND="+decision["kind"])
    print("BUDGET_LIMIT="+str(decision["limit"]))
    print("BUDGET_USED_EXACT="+str(decision["used_exact"]))
    print("BUDGET_REMAINING="+str(decision["remaining"]))
    print("NEXT_WAVE_COST="+str(decision["next_wave_cost"]))
    print(
        "CAN_RUN_NEXT_WAVE="
        +str(bool(decision["can_run_next_wave"])).lower()
    )

for row in d["config_candidates"][:8]:
    print(
        "CONFIG_CANDIDATE "
        f"score={row['score']} "
        f"path={row['path']} "
        f"target_match={str(bool(row['target_match'])).lower()} "
        f"direct_path={str(bool(row['direct_path_reference'])).lower()} "
        f"direct_sha={str(bool(row['direct_sha_reference'])).lower()} "
        f"signature_exact={str(bool(row['all_runtime_signature_fields_match'])).lower()} "
        f"hard_stop_fields={len(row['hard_stop_fields'])}"
    )
PY

CLASSIFICATION="$(
  grep '^BUDGET_CLASSIFICATION=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R14_R4_R1_$CLASSIFICATION"
  echo "AUDIT_MODE=READ_ONLY_CONFIG_LINEAGE_AND_SOURCE_CONSUMER_AUDIT"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "R46_R14_PERSISTENT_SAME_TREE_STATE_READY=true"
  echo "R46_R14_AUTOMATED_SATURATION_CONTRACT_READY=false"

  grep -E \
'^(BUDGET_CLASSIFICATION|NEXT_ACTION|TARGET_ID|CYCLE_ID|RUN_ID|CURRENT_WAVE_INDEX|CURRENT_WAVE_SIMULATIONS|LINEAGE_RECORD_COUNT|WAVE_INDICES|CUMULATIVE_SIMULATIONS_EXACT|CUMULATIVE_SIMULATIONS|CONFIG_AUTHORITY|DIRECT_CONFIG_CANDIDATE_COUNT|RUNTIME_SIGNATURE_CONFIG_CANDIDATE_COUNT|SELECTED_CONFIG|SELECTED_CONFIG_SHA256|SELECTED_CONFIG_HARD_STOP_FIELD_COUNT|ACTIVE_HARD_STOP_FIELD_COUNT|ACTIVE_LIMIT_COUNT|LINEAGE |ACTIVE_STOP_FIELD |ACTIVE_LIMIT |BUDGET_DECISION_KIND|BUDGET_LIMIT|BUDGET_USED_EXACT|BUDGET_REMAINING|NEXT_WAVE_COST|CAN_RUN_NEXT_WAVE|CONFIG_CANDIDATE )' \
    "$DETAILS" || true

  case "$CLASSIFICATION" in
    EXISTING_ACTIVE_BUDGET_AUTHORITY_PERMITS_NEXT_SAME_TREE_WAVE)
      echo "R46_R14_EXISTING_SEARCH_BUDGET_AUTHORITY_READY=true"
      echo "R46_R14_NEXT_WAVE_ALLOWED=true"
      echo "NEXT=R46_R14_R4_R2_BUILD_NEXT_WAVE_FROM_LATEST_10_ROOT_PERSISTED_STATE_UNDER_EXISTING_BUDGET"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R1_STATUS=PASS_CONTINUE"
      ;;
    EXISTING_ACTIVE_BUDGET_AUTHORITY_BLOCKS_NEXT_WAVE)
      echo "R46_R14_EXISTING_SEARCH_BUDGET_AUTHORITY_READY=true"
      echo "R46_R14_NEXT_WAVE_ALLOWED=false"
      echo "NEXT=R46_R14_R4_R2_STOP_SEARCH_AT_EXISTING_BUDGET_LIMIT_AND_ROUTE_TO_REPLAY_READINESS_REVIEW"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R1_STATUS=PASS_STOP"
      ;;
    EXISTING_LIMIT_FIELDS_FOUND_BUT_STOP_CONTINUE_SEMANTICS_NOT_SUFFICIENTLY_EXPLICIT_FOR_AUTOMATIC_DECISION)
      echo "R46_R14_EXISTING_SEARCH_BUDGET_AUTHORITY_READY=PARTIAL"
      echo "R46_R14_NEXT_WAVE_ALLOWED=UNRESOLVED"
      echo "NEXT=R46_R14_R4_R2_TRACE_ACTIVE_LIMIT_CONSUMER_SEMANTICS_BEFORE_CONTINUE_OR_STOP"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R1_STATUS=PASS_LIMIT_FOUND"
      ;;
    GOVERNING_CONFIG_RESOLVED_NO_ACTIVE_TOTAL_SEARCH_STOP_LIMIT_FOUND)
      echo "R46_R14_EXISTING_SEARCH_BUDGET_AUTHORITY_READY=false"
      echo "R46_R14_NEXT_WAVE_ALLOWED=UNRESOLVED"
      echo "NEXT=R46_R14_R4_R2_FREEZE_EXPLICIT_SEARCH_SATURATION_REVIEW_POLICY_BEFORE_ANY_ADDITIONAL_WAVE"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R1_STATUS=PASS_NO_LIMIT"
      ;;
    *)
      echo "R46_R14_EXISTING_SEARCH_BUDGET_AUTHORITY_READY=false"
      echo "R46_R14_NEXT_WAVE_ALLOWED=UNRESOLVED"
      echo "NEXT=R46_R14_R4_R2_TRACE_LEARNING_CYCLE_CONFIG_PROVENANCE_OR_FREEZE_EXPLICIT_SATURATION_POLICY"
      echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R4_R1_STATUS=FAIL_NO_SEARCH_REEXECUTION"
      ;;
  esac

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$CLASSIFICATION" != "NO_UNIQUE_GOVERNING_CONFIG_OR_ACTIVE_BUDGET_AUTHORITY_RESOLVED" ]
