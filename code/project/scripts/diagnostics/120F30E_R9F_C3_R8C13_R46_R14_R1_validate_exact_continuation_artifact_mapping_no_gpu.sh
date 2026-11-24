#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_module_level_continuation_validation_${STAMP}"
REPORT="$OUT/r46_r14_r1_module_validation.json"
DETAILS="$OUT/r46_r14_r1_details.txt"
ENVFILE="$OUT/r46_r14_exact_continuation_mapping.env"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R14R0="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R14_R0_continuation_runner_contract_audit_*/r46_r14_r0_continuation_contract.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R3R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R3_R1_full_five_persisted_state_and_continuation_input_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R14R0" ] || fail 2 "R46_R14_R0_REPORT_NOT_FOUND"
[ -n "${LATEST_R3R3:-}" ] && [ -d "$LATEST_R3R3" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"

R3R3_REPORT="$LATEST_R3R3/r46_r13_r3_r3_full_persisted_state.json"
R3R3_ENV="$LATEST_R3R3/continuation.env"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R3R3_REPORT" "$R3R3_ENV" "$CONT_MODULE" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$LATEST_R14R0" "$R3R3_REPORT" <<'PY'
import json,sys
r0=json.load(open(sys.argv[1]))
r3=json.load(open(sys.argv[2]))

if not r0.get("module_level_preflight_input_ready"):
    raise SystemExit("R14_R0 module-level preflight input is not ready")
if not r0.get("module_validation_ready"):
    raise SystemExit("R14_R0 module validation API is not ready")
if r0.get("runner_validation_only_supported"):
    raise SystemExit("R14_R0 runner validation-only classification changed")
if not r0.get("runner_no_write_still_executes_search"):
    raise SystemExit("R14_R0 no-write execution classification changed")
if not r3.get("same_tree_continuation_input_ready"):
    raise SystemExit("R3_R3 same-tree continuation input is not ready")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$LATEST_R14R0" "$R3R3_REPORT" "$R3R3_ENV" \
  "$CONT_MODULE" "$CONT_RUNNER" "$OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import copy
import importlib.util
import inspect
import json
import pathlib
import re
import shlex
import sys
from itertools import product
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R14R0=pathlib.Path(sys.argv[2]).resolve()
R3R3_REPORT=pathlib.Path(sys.argv[3]).resolve()
R3R3_ENV=pathlib.Path(sys.argv[4]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[5]).resolve()
CONT_RUNNER=pathlib.Path(sys.argv[6]).resolve()
OUT=pathlib.Path(sys.argv[7]).resolve()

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

def collect_root_ids(x:Any)->set[str]:
    out=set()
    if isinstance(x,dict):
        if x.get("root_id"):
            out.add(str(x["root_id"]))
        for v in x.values():
            out.update(collect_root_ids(v))
    elif isinstance(x,list):
        for v in x:
            out.update(collect_root_ids(v))
    return out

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
            raise RuntimeError(f"ambiguous snapshot inventory for root {root}")
        result[root]=sha
    return result

r0=obj(R14R0)
r3=obj(R3R3_REPORT)
env=load_env(R3R3_ENV)

candidate_summary=r0["candidate_summary"]
paths={
    name:pathlib.Path(row["path"]).resolve()
    for name,row in candidate_summary.items()
}
docs={name:obj(path) for name,path in paths.items()}

required_names=(
    "continuation_source_wave","original_wave","primary_workplan","backed_workplan",
    "historical_backed_commit","current_event1_commit","current_events2to5_commit",
)
missing=[name for name in required_names if name not in paths]
if missing:
    raise RuntimeError("R14_R0 candidate set missing: "+",".join(missing))

for name in required_names:
    if not paths[name].exists():
        raise RuntimeError(f"candidate artifact missing: {name}:{paths[name]}")

spec=importlib.util.spec_from_file_location("r46_r14_cont_validation",CONT_MODULE)
mod=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(mod)
validate=getattr(mod,"validate_continuation_sources")
audit_reuse=getattr(mod,"audit_wave_reuse")

validate_signature=str(inspect.signature(validate))
audit_signature=str(inspect.signature(audit_reuse))

runner_source=CONT_RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

def src(node):
    return ast.get_source_segment(runner_source,node) or ast.unparse(node)

wave_with_sha_sources=[]
for node in ast.walk(runner_tree):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        if any(isinstance(t,ast.Name) and t.id=="wave_with_sha" for t in targets):
            wave_with_sha_sources.append({
                "line":node.lineno,
                "source":src(node),
            })
    if isinstance(node,ast.Assign):
        for t in node.targets:
            if (
                isinstance(t,ast.Subscript)
                and isinstance(t.value,ast.Name)
                and t.value.id=="wave_with_sha"
            ):
                wave_with_sha_sources.append({
                    "line":node.lineno,
                    "source":src(node),
                })

def reconstruct_wave_with_sha(wave:dict,path:pathlib.Path):
    local=copy.deepcopy(wave)
    sources=[row["source"] for row in wave_with_sha_sources]
    joined="\n".join(sources)

    if "wave_with_sha = dict(wave)" in joined:
        result=dict(local)
    elif "wave_with_sha = {**wave" in joined or "wave_with_sha = {** wave" in joined:
        result=dict(local)
    elif "wave_with_sha = wave |" in joined:
        result=dict(local)
    else:
        assign=[
            row["source"] for row in wave_with_sha_sources
            if row["source"].lstrip().startswith("wave_with_sha")
        ]
        if len(assign)==1 and "dict(" in assign[0] and "wave" in assign[0]:
            result=dict(local)
        else:
            raise RuntimeError(
                "unsupported wave_with_sha construction: "
                +json.dumps(wave_with_sha_sources,sort_keys=True)
            )

    detected_keys=set()
    for row in wave_with_sha_sources:
        s=row["source"]
        detected_keys.update(
            re.findall(
                r"wave_with_sha\[['\"]([^'\"]+)['\"]\]\s*=\s*wave_path\.stem",
                s,
            )
        )
        detected_keys.update(
            re.findall(
                r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*wave_path\.stem",
                s,
            )
        )
        detected_keys.update(
            re.findall(
                r"['\"]([^'\"]+)['\"]\s*:\s*wave_path\.stem",
                s,
            )
        )

    if not detected_keys:
        vsrc=inspect.getsource(validate)
        keys=set()
        keys.update(
            re.findall(
                r"wave\[['\"]([^'\"]*sha256[^'\"]*)['\"]\]",
                vsrc,
            )
        )
        keys.update(
            re.findall(
                r"wave\.get\(['\"]([^'\"]*sha256[^'\"]*)['\"]",
                vsrc,
            )
        )
        absent=[k for k in keys if k not in result]
        if len(absent)==1:
            detected_keys.add(absent[0])

    if len(detected_keys)!=1:
        raise RuntimeError(
            "wave_with_sha SHA key resolution is not unique: "
            f"keys={sorted(detected_keys)} sources={wave_with_sha_sources}"
        )
    key=next(iter(detected_keys))
    result[key]=path.stem
    return result,key

wave_variants={}
wave_sha_key=None
for name in ("original_wave","continuation_source_wave"):
    transformed,key=reconstruct_wave_with_sha(docs[name],paths[name])
    if wave_sha_key is None:
        wave_sha_key=key
    elif wave_sha_key!=key:
        raise RuntimeError("wave_with_sha key differs across wave candidates")
    wave_variants[name]=transformed

checkpoint_values={
    str(docs[name].get("checkpoint_sha256"))
    for name in ("original_wave","continuation_source_wave")
}
if len(checkpoint_values)!=1:
    raise RuntimeError(f"wave checkpoint values differ: {checkpoint_values}")
checkpoint_sha=next(iter(checkpoint_values))
if not checkpoint_sha or checkpoint_sha=="None":
    raise RuntimeError("checkpoint SHA absent")

commit_names=(
    "historical_backed_commit",
    "current_event1_commit",
    "current_events2to5_commit",
)
wave_names=("original_wave","continuation_source_wave")
workplan_names=("primary_workplan","backed_workplan")

matrix=[]
for commit_name,wave_name,workplan_name in product(
    commit_names,wave_names,workplan_names
):
    try:
        committed=validate(
            commit=docs[commit_name],
            wave=wave_variants[wave_name],
            workplan_sha256=paths[workplan_name].stem,
            checkpoint_sha256=checkpoint_sha,
        )
    except Exception as exc:
        matrix.append({
            "commit":commit_name,
            "wave":wave_name,
            "workplan":workplan_name,
            "status":"REJECTED",
            "exception_type":type(exc).__name__,
            "exception_message":str(exc),
            "committed_root_count":None,
            "committed_root_ids":[],
        })
    else:
        committed_list=list(committed)
        root_ids=sorted({
            str(row.get("root_id"))
            for row in committed_list
            if isinstance(row,dict) and row.get("root_id")
        })
        matrix.append({
            "commit":commit_name,
            "wave":wave_name,
            "workplan":workplan_name,
            "status":"PASS",
            "exception_type":None,
            "exception_message":None,
            "committed_root_count":len(committed_list),
            "committed_root_ids":root_ids,
        })

pass_rows=[row for row in matrix if row["status"]=="PASS"]
current_pass_rows=[
    row for row in pass_rows
    if row["workplan"]=="primary_workplan"
    and row["wave"]=="continuation_source_wave"
]
unique_current_binding=(
    len(current_pass_rows)==1
    and current_pass_rows[0]["commit"]=="current_events2to5_commit"
)

final_wave_inventory=inventory(docs["continuation_source_wave"])
r3r2_inventory=inventory(docs["current_events2to5_commit"])
r3_inventory=inventory(docs["current_event1_commit"])
historical_inventory=inventory(docs["historical_backed_commit"])

event1_roots=[
    row["root_id"] for row in r3["final_snapshot_inventory"]
    if row["source_kind"]=="CURRENT_WAVE_EVENT_1_COMMIT"
]
if len(event1_roots)!=1:
    raise RuntimeError(f"event1 source-kind root count={len(event1_roots)}")
event1_root=event1_roots[0]

inventory_checks={
    "continuation_wave_root_count_10":len(final_wave_inventory)==10,
    "r3_r2_receipt_root_count_10":len(r3r2_inventory)==10,
    "r3_r2_receipt_exactly_matches_continuation_wave":
        r3r2_inventory==final_wave_inventory,
    "event1_root_snapshot_inherited_exactly":
        final_wave_inventory.get(event1_root)==r3_inventory.get(event1_root)
        and r3r2_inventory.get(event1_root)==final_wave_inventory.get(event1_root),
}

primary_roots=collect_root_ids(docs["primary_workplan"])
backed_roots=collect_root_ids(docs["backed_workplan"])

historical_commit=docs["historical_backed_commit"]
historical_checks={
    "historical_commit_workplan_exact":
        historical_commit.get("source_search_workplan_sha256")
        == paths["backed_workplan"].stem,
    "historical_commit_complete":
        historical_commit.get("exactly_once_backup_status")=="COMPLETE",
    "historical_commit_next_ready":
        historical_commit.get("next_wave_status")=="READY",
    "historical_root_count_2":len(backed_roots)==2,
    "primary_root_count_8":len(primary_roots)==8,
    "primary_historical_disjoint":primary_roots.isdisjoint(backed_roots),
    "union_is_final_10_roots":
        primary_roots|backed_roots==set(final_wave_inventory),
    "historical_receipt_covers_backed_roots":
        set(historical_inventory)==backed_roots,
}

supersession_checks={
    "current_events2to5_commit_complete":
        docs["current_events2to5_commit"].get("exactly_once_backup_status")=="COMPLETE",
    "current_events2to5_commit_next_ready":
        docs["current_events2to5_commit"].get("next_wave_status")=="READY",
    "current_events2to5_commit_uses_primary_workplan":
        docs["current_events2to5_commit"].get("source_search_workplan_sha256")
        == paths["primary_workplan"].stem,
    "final_commit_inventory_exact":
        r3r2_inventory==final_wave_inventory,
}

audit_reuse_deferred=(
    "per_root_results" in audit_signature
    and "output_snapshots" in audit_signature
)

mapping_ready=(
    unique_current_binding
    and all(inventory_checks.values())
    and all(historical_checks.values())
    and all(supersession_checks.values())
    and audit_reuse_deferred
)

exact_mapping={
    "source_wave_manifest":str(paths["continuation_source_wave"]),
    "search_workplan":str(paths["primary_workplan"]),
    "backup_commit":str(paths["current_events2to5_commit"]),
    "historical_task_workplan":str(paths["backed_workplan"]),
    "historical_backup_commit":str(paths["historical_backed_commit"]),
    "checkpoint_sha256":checkpoint_sha,
    "source_wave_sha256":paths["continuation_source_wave"].stem,
    "search_workplan_sha256":paths["primary_workplan"].stem,
    "backup_commit_sha256":paths["current_events2to5_commit"].stem,
    "historical_task_workplan_sha256":paths["backed_workplan"].stem,
    "historical_backup_commit_sha256":paths["historical_backed_commit"].stem,
}

env_path=OUT/"r46_r14_exact_continuation_mapping.env"
env_path.write_text(
    "R14_SOURCE_WAVE_MANIFEST="+shlex.quote(exact_mapping["source_wave_manifest"])+"\n"
    +"R14_SOURCE_WAVE_SHA256="+shlex.quote(exact_mapping["source_wave_sha256"])+"\n"
    +"R14_SEARCH_WORKPLAN="+shlex.quote(exact_mapping["search_workplan"])+"\n"
    +"R14_SEARCH_WORKPLAN_SHA256="+shlex.quote(exact_mapping["search_workplan_sha256"])+"\n"
    +"R14_BACKUP_COMMIT="+shlex.quote(exact_mapping["backup_commit"])+"\n"
    +"R14_BACKUP_COMMIT_SHA256="+shlex.quote(exact_mapping["backup_commit_sha256"])+"\n"
    +"R14_HISTORICAL_TASK_WORKPLAN="+shlex.quote(exact_mapping["historical_task_workplan"])+"\n"
    +"R14_HISTORICAL_TASK_WORKPLAN_SHA256="+shlex.quote(exact_mapping["historical_task_workplan_sha256"])+"\n"
    +"R14_HISTORICAL_BACKUP_COMMIT="+shlex.quote(exact_mapping["historical_backup_commit"])+"\n"
    +"R14_HISTORICAL_BACKUP_COMMIT_SHA256="+shlex.quote(exact_mapping["historical_backup_commit_sha256"])+"\n"
    +"R14_CHECKPOINT_SHA256="+shlex.quote(checkpoint_sha)+"\n",
    encoding="utf-8",
)

report={
    "contract":"r46-r14-r1-module-level-continuation-validation-v1",
    "audit_mode":"PURE_MODULE_VALIDATION_NO_SEARCH_NO_GPU_NO_WRITE",
    "validate_signature":validate_signature,
    "audit_wave_reuse_signature":audit_signature,
    "wave_with_sha_sources":wave_with_sha_sources,
    "wave_sha_key":wave_sha_key,
    "validation_matrix":matrix,
    "pass_rows":pass_rows,
    "current_binding_pass_rows":current_pass_rows,
    "unique_current_binding":unique_current_binding,
    "inventory_checks":inventory_checks,
    "historical_checks":historical_checks,
    "supersession_checks":supersession_checks,
    "audit_wave_reuse_deferred_until_real_search_results":audit_reuse_deferred,
    "exact_mapping":exact_mapping,
    "exact_mapping_env":str(env_path),
    "continuation_gpu_run_input_ready":mapping_ready,
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "gpu_used":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("VALIDATE_SIGNATURE="+d["validate_signature"])
print("AUDIT_WAVE_REUSE_SIGNATURE="+d["audit_wave_reuse_signature"])
print("WAVE_SHA_KEY="+str(d["wave_sha_key"]))
print("VALIDATION_PASS_ROW_COUNT="+str(len(d["pass_rows"])))
print("UNIQUE_CURRENT_BINDING="+str(bool(d["unique_current_binding"])).lower())
print(
    "AUDIT_WAVE_REUSE_DEFERRED_UNTIL_REAL_SEARCH_RESULTS="
    +str(bool(d["audit_wave_reuse_deferred_until_real_search_results"])).lower()
)
print(
    "CONTINUATION_GPU_RUN_INPUT_READY="
    +str(bool(d["continuation_gpu_run_input_ready"])).lower()
)

m=d["exact_mapping"]
print("R14_SOURCE_WAVE_SHA256="+m["source_wave_sha256"])
print("R14_SEARCH_WORKPLAN_SHA256="+m["search_workplan_sha256"])
print("R14_BACKUP_COMMIT_SHA256="+m["backup_commit_sha256"])
print("R14_HISTORICAL_TASK_WORKPLAN_SHA256="+m["historical_task_workplan_sha256"])
print("R14_HISTORICAL_BACKUP_COMMIT_SHA256="+m["historical_backup_commit_sha256"])
print("R14_CHECKPOINT_SHA256="+m["checkpoint_sha256"])

for row in d["validation_matrix"]:
    print(
        "VALIDATION_MATRIX "
        f"commit={row['commit']} wave={row['wave']} workplan={row['workplan']} "
        f"status={row['status']} committed_root_count={row.get('committed_root_count')} "
        f"error={json.dumps(row.get('exception_message'))}"
    )
for key,value in sorted(d["inventory_checks"].items()):
    print("INVENTORY_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["historical_checks"].items()):
    print("HISTORICAL_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["supersession_checks"].items()):
    print("SUPERSESSION_CHECK %s=%s"%(key,str(bool(value)).lower()))
PY

READY="$(
  grep '^CONTINUATION_GPU_RUN_INPUT_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R1_EXACT_SAME_TREE_CONTINUATION_ARTIFACT_MAPPING_PROVEN"
  else
    echo "CLASSIFICATION=R46_R14_R1_CONTINUATION_ARTIFACT_MAPPING_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=PURE_MODULE_VALIDATION_NO_SEARCH_NO_GPU_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(VALIDATE_SIGNATURE|AUDIT_WAVE_REUSE_SIGNATURE|WAVE_SHA_KEY|VALIDATION_PASS_ROW_COUNT|UNIQUE_CURRENT_BINDING|AUDIT_WAVE_REUSE_DEFERRED_UNTIL_REAL_SEARCH_RESULTS|CONTINUATION_GPU_RUN_INPUT_READY|R14_SOURCE_WAVE_SHA256|R14_SEARCH_WORKPLAN_SHA256|R14_BACKUP_COMMIT_SHA256|R14_HISTORICAL_TASK_WORKPLAN_SHA256|R14_HISTORICAL_BACKUP_COMMIT_SHA256|R14_CHECKPOINT_SHA256|VALIDATION_MATRIX|INVENTORY_CHECK|HISTORICAL_CHECK|SUPERSESSION_CHECK)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "R46_R14_EXACT_RUNNER_ARTIFACT_MAPPING_READY=true"
    echo "NEXT=R46_R14_R2_PREFLIGHT_FULL_GPU_CONTINUATION_COMMAND_AND_RESOURCE_INPUTS_THEN_EXECUTE_SAME_TREE_SIMULATIONS"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R1_STATUS=PASS"
  else
    echo "R46_R14_EXACT_RUNNER_ARTIFACT_MAPPING_READY=false"
    echo "NEXT=R46_R14_R1_R1_READ_ONLY_AUDIT_VALIDATION_MATRIX_OR_INVENTORY_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R1_STATUS=FAIL"
  fi

  echo "EXACT_MAPPING_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
