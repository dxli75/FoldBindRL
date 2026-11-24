#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_intermediate_wave_and_inventory_semantics_${STAMP}"
REPORT="$OUT/r46_r14_r1_r1_lineage_inventory.json"
DETAILS="$OUT/r46_r14_r1_r1_details.txt"
ENVFILE="$OUT/r46_r14_exact_runner_mapping.env"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R14R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R14_R1_module_level_continuation_validation_*/r46_r14_r1_module_validation.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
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
LATEST_R3R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R3_R1_R1_R1_cross_run_duplicate_and_remaining_four_route_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R14R1" ] || fail 2 "R46_R14_R1_REPORT_NOT_FOUND"
[ -s "$LATEST_R14R0" ] || fail 2 "R46_R14_R0_REPORT_NOT_FOUND"
[ -n "${LATEST_R3R3:-}" ] && [ -d "$LATEST_R3R3" ] \
  || fail 2 "R46_R13_R3_R3_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R3R1:-}" ] && [ -d "$LATEST_R3R1" ] \
  || fail 2 "R46_R13_R3_R1_R1_R1_RUN_DIR_NOT_FOUND"

R3R3_REPORT="$LATEST_R3R3/r46_r13_r3_r3_full_persisted_state.json"
R3R1_PREP="$LATEST_R3R1/prep.json"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

for f in "$R3R3_REPORT" "$R3R1_PREP" "$CONT_MODULE" "$CONT_RUNNER"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - "$LATEST_R14R1" "$LATEST_R14R0" "$R3R3_REPORT" <<'PY'
import json,sys
r1=json.load(open(sys.argv[1]))
r0=json.load(open(sys.argv[2]))
r3=json.load(open(sys.argv[3]))

if r1.get("continuation_gpu_run_input_ready"):
    raise SystemExit("R14_R1 unexpectedly already resolved mapping")
if not r0.get("module_validation_ready"):
    raise SystemExit("R14_R0 validation API is not ready")
if not r0.get("runner_no_write_still_executes_search"):
    raise SystemExit("R14_R0 runner safety classification changed")
if not r3.get("same_tree_continuation_input_ready"):
    raise SystemExit("R3_R3 continuation state is not ready")
PY

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$LATEST_R14R1" "$LATEST_R14R0" "$R3R3_REPORT" \
  "$R3R1_PREP" "$CONT_MODULE" "$CONT_RUNNER" "$OUT" \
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
R14R1=pathlib.Path(sys.argv[2]).resolve()
R14R0=pathlib.Path(sys.argv[3]).resolve()
R3R3=pathlib.Path(sys.argv[4]).resolve()
R3R1_PREP=pathlib.Path(sys.argv[5]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[6]).resolve()
CONT_RUNNER=pathlib.Path(sys.argv[7]).resolve()
OUT=pathlib.Path(sys.argv[8]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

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
            raise RuntimeError(f"ambiguous inventory root {root}")
        result[root]=sha
    return result

r1=obj(R14R1)
r0=obj(R14R0)
r3=obj(R3R3)
prep=obj(R3R1_PREP)

cand=r0["candidate_summary"]
paths={
    name:pathlib.Path(row["path"]).resolve()
    for name,row in cand.items()
}
docs={name:obj(path) for name,path in paths.items()}

current_commit=docs["current_events2to5_commit"]
current_commit_path=paths["current_events2to5_commit"]
current_source_sha=str(current_commit.get("source_wave_manifest_sha256") or "")
if not current_source_sha:
    raise RuntimeError("current events2to5 commit source wave SHA absent")

intermediate_value=prep.get("continuation_wave")
if not intermediate_value:
    raise RuntimeError("R3_R1 prep continuation_wave absent")
intermediate_path=pathlib.Path(intermediate_value).resolve()
if not intermediate_path.exists():
    raise RuntimeError(f"intermediate continuation wave missing: {intermediate_path}")
if intermediate_path.stem!=current_source_sha:
    raise RuntimeError(
        "R3_R1 intermediate continuation wave does not match R3_R2 commit lineage: "
        f"{intermediate_path.stem} != {current_source_sha}"
    )
intermediate_doc=obj(intermediate_path)

# Import the pure validator.
spec=importlib.util.spec_from_file_location("r46_r14_r1r1_cont",CONT_MODULE)
mod=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(mod)
validate=getattr(mod,"validate_continuation_sources")
validate_source=inspect.getsource(validate)
validate_signature=str(inspect.signature(validate))

runner_source=CONT_RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

def src(node):
    return ast.get_source_segment(runner_source,node) or ast.unparse(node)

# Resolve exactly how the runner injects source wave artifact SHA.
wave_with_sha_sources=[]
for node in ast.walk(runner_tree):
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        targets=node.targets if isinstance(node,ast.Assign) else [node.target]
        if any(isinstance(t,ast.Name) and t.id=="wave_with_sha" for t in targets):
            wave_with_sha_sources.append(src(node))
    if isinstance(node,ast.Assign):
        for t in node.targets:
            if (
                isinstance(t,ast.Subscript)
                and isinstance(t.value,ast.Name)
                and t.value.id=="wave_with_sha"
            ):
                wave_with_sha_sources.append(src(node))

def wave_with_sha(doc:dict,path:pathlib.Path):
    result=dict(copy.deepcopy(doc))
    joined="\n".join(wave_with_sha_sources)
    keys=set()
    keys.update(re.findall(
        r"wave_with_sha\[['\"]([^'\"]+)['\"]\]\s*=\s*wave_path\.stem",
        joined,
    ))
    keys.update(re.findall(
        r"['\"]([^'\"]+)['\"]\s*:\s*wave_path\.stem",
        joined,
    ))
    keys.update(re.findall(
        r"([A-Za-z_][A-Za-z0-9_]*)\s*=\s*wave_path\.stem",
        joined,
    ))
    if not keys:
        # The current audited runner already resolved this as artifact_sha256.
        r1_key=r1.get("wave_sha_key")
        if isinstance(r1_key,str) and r1_key:
            keys.add(r1_key)
    if len(keys)!=1:
        raise RuntimeError(f"wave SHA field unresolved: {sorted(keys)}")
    key=next(iter(keys))
    result[key]=path.stem
    return result,key

wave_candidates={
    "original_wave":(paths["original_wave"],docs["original_wave"]),
    "intermediate_current_source_wave":(intermediate_path,intermediate_doc),
    "final_diagnostic_continuation_wave":(
        paths["continuation_source_wave"],
        docs["continuation_source_wave"],
    ),
}
wave_variants={}
wave_sha_key=None
for name,(path,doc) in wave_candidates.items():
    transformed,key=wave_with_sha(doc,path)
    if wave_sha_key is None:
        wave_sha_key=key
    elif wave_sha_key!=key:
        raise RuntimeError("wave SHA field changed across candidates")
    wave_variants[name]=transformed

checkpoint_sha=str(docs["original_wave"].get("checkpoint_sha256") or "")
if not checkpoint_sha:
    raise RuntimeError("checkpoint SHA absent")

commit_names=("current_event1_commit","current_events2to5_commit")
workplan_names=("primary_workplan","backed_workplan")
matrix=[]
for commit_name,wave_name,workplan_name in product(
    commit_names,wave_variants,workplan_names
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
            "error":str(exc),
            "committed_root_count":None,
        })
    else:
        rows=list(committed)
        matrix.append({
            "commit":commit_name,
            "wave":wave_name,
            "workplan":workplan_name,
            "status":"PASS",
            "error":None,
            "committed_root_count":len(rows),
        })

pass_rows=[row for row in matrix if row["status"]=="PASS"]
expected_current_pass=[
    row for row in pass_rows
    if row["commit"]=="current_events2to5_commit"
    and row["wave"]=="intermediate_current_source_wave"
    and row["workplan"]=="primary_workplan"
]
current_binding_exact=(len(expected_current_pass)==1)

# Root-by-root inventory comparison.
final_inv=inventory(docs["continuation_source_wave"])
intermediate_inv=inventory(intermediate_doc)
r32_inv=inventory(docs["current_events2to5_commit"])
r3_inv=inventory(docs["current_event1_commit"])
hist_inv=inventory(docs["historical_backed_commit"])

all_roots=sorted(
    set(final_inv)|set(intermediate_inv)|set(r32_inv)|set(hist_inv)|set(r3_inv)
)
root_diff=[]
for root in all_roots:
    values={
        "intermediate":intermediate_inv.get(root),
        "r3_r2_receipt":r32_inv.get(root),
        "final_diagnostic":final_inv.get(root),
        "historical_commit":hist_inv.get(root),
        "r3_event1_commit":r3_inv.get(root),
    }
    root_diff.append({
        "root_id":root,
        **values,
        "r3_r2_equals_final":
            values["r3_r2_receipt"]==values["final_diagnostic"],
        "r3_r2_equals_intermediate":
            values["r3_r2_receipt"]==values["intermediate"],
        "final_equals_historical":
            values["final_diagnostic"]==values["historical_commit"]
            if values["historical_commit"] is not None else None,
    })

diff_roots=[
    row for row in root_diff
    if not row["r3_r2_equals_final"]
]
diff_root_ids={row["root_id"] for row in diff_roots}

primary_roots=collect_root_ids(docs["primary_workplan"])
backed_roots=collect_root_ids(docs["backed_workplan"])

diff_classification={}
for row in diff_roots:
    root=row["root_id"]
    if root in backed_roots:
        category="HISTORICAL_BACKED_ROOT"
    elif root in primary_roots:
        category="PRIMARY_ROOT"
    else:
        category="OUTSIDE_EXPECTED_PARTITION"
    diff_classification[root]=category

only_backed_roots_differ=(
    bool(diff_roots)
    and diff_root_ids==backed_roots
)

# Extract exact historical/current merge source from runner. This is static
# source audit only, no runner execution.
historical_source_fragments=[]
committed_source_fragments=[]
for node in ast.walk(runner_tree):
    if not isinstance(node,(ast.Assign,ast.AnnAssign,ast.If,ast.For)):
        continue
    s=src(node)
    low=s.lower()
    if any(tok in low for tok in (
        "historical_root_ids",
        "historical_commit",
        "historical_workplan",
        "committed",
        "snapshot_by_root",
        "committed_by_root",
    )):
        historical_source_fragments.append({
            "line":node.lineno,
            "source":s[:20000],
        })

# Calls / lines around validation, historical authority and restore.
important_lines=[]
lines=runner_source.splitlines()
for idx,line in enumerate(lines,1):
    if any(tok in line for tok in (
        "validate_continuation_sources",
        "historical_root_ids",
        "historical_commit",
        "historical_workplan",
        "committed",
        "restore_tree(",
    )):
        lo=max(1,idx-4)
        hi=min(len(lines),idx+8)
        important_lines.append({
            "center_line":idx,
            "excerpt":"\n".join(
                f"{n}:{lines[n-1]}" for n in range(lo,hi+1)
            ),
        })

# Historical pair is independently authoritative for exactly the two backed
# roots and is passed separately by the production runner.
historical_checks={
    "backed_root_count_2":len(backed_roots)==2,
    "primary_root_count_8":len(primary_roots)==8,
    "partition_exact":primary_roots.isdisjoint(backed_roots)
        and primary_roots|backed_roots==set(final_inv),
    "historical_commit_covers_exact_backed_roots":
        set(hist_inv)==backed_roots,
    "historical_commit_workplan_exact":
        docs["historical_backed_commit"].get("source_search_workplan_sha256")
        == paths["backed_workplan"].stem,
    "historical_commit_complete":
        docs["historical_backed_commit"].get("exactly_once_backup_status")
        =="COMPLETE",
    "historical_commit_next_ready":
        docs["historical_backed_commit"].get("next_wave_status")=="READY",
}

# The final diagnostic wave remains a valid independent merged-state authority,
# but it is NOT the source-wave lineage argument for the R3_R2 backup commit.
final_state_checks={
    "final_diagnostic_root_count_10":len(final_inv)==10,
    "intermediate_source_root_count_10":len(intermediate_inv)==10,
    "r3_r2_receipt_root_count_10":len(r32_inv)==10,
    "current_commit_source_wave_exact":
        current_source_sha==intermediate_path.stem,
    "final_diagnostic_is_not_current_commit_source_wave":
        paths["continuation_source_wave"].stem!=current_source_sha,
    "r3_r2_diff_from_final_is_only_historical_backed_roots":
        only_backed_roots_differ,
    "final_backed_roots_equal_historical_commit":
        all(final_inv.get(root)==hist_inv.get(root) for root in backed_roots),
    "r3_r2_primary_roots_equal_final":
        all(r32_inv.get(root)==final_inv.get(root) for root in primary_roots),
}

# Exact production runner mapping.
mapping_ready=(
    current_binding_exact
    and all(historical_checks.values())
    and all(final_state_checks.values())
)

exact_mapping={
    "source_wave_manifest":str(intermediate_path),
    "source_wave_sha256":intermediate_path.stem,
    "search_workplan":str(paths["primary_workplan"]),
    "search_workplan_sha256":paths["primary_workplan"].stem,
    "backup_commit":str(paths["current_events2to5_commit"]),
    "backup_commit_sha256":paths["current_events2to5_commit"].stem,
    "historical_task_workplan":str(paths["backed_workplan"]),
    "historical_task_workplan_sha256":paths["backed_workplan"].stem,
    "historical_backup_commit":str(paths["historical_backed_commit"]),
    "historical_backup_commit_sha256":paths["historical_backed_commit"].stem,
    "final_diagnostic_continuation_wave":str(paths["continuation_source_wave"]),
    "final_diagnostic_continuation_wave_sha256":
        paths["continuation_source_wave"].stem,
    "checkpoint_sha256":checkpoint_sha,
}

env_path=OUT/"r46_r14_exact_runner_mapping.env"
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
    +"R14_FINAL_DIAGNOSTIC_CONTINUATION_WAVE="+shlex.quote(exact_mapping["final_diagnostic_continuation_wave"])+"\n"
    +"R14_FINAL_DIAGNOSTIC_CONTINUATION_WAVE_SHA256="+shlex.quote(exact_mapping["final_diagnostic_continuation_wave_sha256"])+"\n"
    +"R14_CHECKPOINT_SHA256="+shlex.quote(checkpoint_sha)+"\n",
    encoding="utf-8",
)

report={
    "contract":"r46-r14-r1-r1-intermediate-wave-lineage-and-inventory-audit-v1",
    "audit_mode":"PURE_VALIDATOR_PLUS_STATIC_RUNNER_AUDIT_NO_SEARCH_NO_GPU_NO_WRITE",
    "validate_signature":validate_signature,
    "validate_source":validate_source,
    "wave_sha_key":wave_sha_key,
    "intermediate_current_source_wave":str(intermediate_path),
    "intermediate_current_source_wave_sha256":intermediate_path.stem,
    "current_commit_declared_source_wave_sha256":current_source_sha,
    "final_diagnostic_continuation_wave":str(paths["continuation_source_wave"]),
    "final_diagnostic_continuation_wave_sha256":
        paths["continuation_source_wave"].stem,
    "validation_matrix":matrix,
    "pass_rows":pass_rows,
    "current_binding_exact":current_binding_exact,
    "inventory_diff_by_root":root_diff,
    "r3_r2_vs_final_different_root_ids":sorted(diff_root_ids),
    "diff_classification":diff_classification,
    "only_backed_roots_differ":only_backed_roots_differ,
    "historical_checks":historical_checks,
    "final_state_checks":final_state_checks,
    "runner_historical_merge_source_fragments":historical_source_fragments,
    "runner_important_line_excerpts":important_lines,
    "exact_mapping":exact_mapping,
    "exact_mapping_env":str(env_path),
    "continuation_runner_input_mapping_ready":mapping_ready,
    "final_diagnostic_wave_role":
        "INDEPENDENT_LATEST_10_ROOT_STATE_AUTHORITY_NOT_RUNNER_SOURCE_WAVE_LINEAGE_ARGUMENT",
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

print("WAVE_SHA_KEY="+d["wave_sha_key"])
print(
    "INTERMEDIATE_CURRENT_SOURCE_WAVE_SHA256="
    +d["intermediate_current_source_wave_sha256"]
)
print(
    "CURRENT_COMMIT_DECLARED_SOURCE_WAVE_SHA256="
    +d["current_commit_declared_source_wave_sha256"]
)
print(
    "FINAL_DIAGNOSTIC_CONTINUATION_WAVE_SHA256="
    +d["final_diagnostic_continuation_wave_sha256"]
)
print(
    "CURRENT_BINDING_EXACT="
    +str(bool(d["current_binding_exact"])).lower()
)
print(
    "ONLY_BACKED_ROOTS_DIFFER="
    +str(bool(d["only_backed_roots_differ"])).lower()
)
print(
    "R3_R2_VS_FINAL_DIFFERENT_ROOT_IDS="
    +",".join(d["r3_r2_vs_final_different_root_ids"])
)
print(
    "CONTINUATION_RUNNER_INPUT_MAPPING_READY="
    +str(bool(d["continuation_runner_input_mapping_ready"])).lower()
)
print("FINAL_DIAGNOSTIC_WAVE_ROLE="+d["final_diagnostic_wave_role"])

m=d["exact_mapping"]
print("R14_SOURCE_WAVE_SHA256="+m["source_wave_sha256"])
print("R14_SEARCH_WORKPLAN_SHA256="+m["search_workplan_sha256"])
print("R14_BACKUP_COMMIT_SHA256="+m["backup_commit_sha256"])
print(
    "R14_HISTORICAL_TASK_WORKPLAN_SHA256="
    +m["historical_task_workplan_sha256"]
)
print(
    "R14_HISTORICAL_BACKUP_COMMIT_SHA256="
    +m["historical_backup_commit_sha256"]
)
print("R14_CHECKPOINT_SHA256="+m["checkpoint_sha256"])

for row in d["validation_matrix"]:
    print(
        "VALIDATION_MATRIX "
        f"commit={row['commit']} wave={row['wave']} workplan={row['workplan']} "
        f"status={row['status']} committed_root_count={row.get('committed_root_count')} "
        f"error={json.dumps(row.get('error'))}"
    )

for row in d["inventory_diff_by_root"]:
    print(
        "ROOT_INVENTORY "
        f"root_id={row['root_id']} "
        f"intermediate={row.get('intermediate')} "
        f"r3_r2={row.get('r3_r2_receipt')} "
        f"final={row.get('final_diagnostic')} "
        f"historical={row.get('historical_commit')} "
        f"r3_r2_equals_final={str(bool(row['r3_r2_equals_final'])).lower()} "
        f"final_equals_historical={row.get('final_equals_historical')}"
    )

for key,value in sorted(d["historical_checks"].items()):
    print("HISTORICAL_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["final_state_checks"].items()):
    print("FINAL_STATE_CHECK %s=%s"%(key,str(bool(value)).lower()))

for row in d["runner_important_line_excerpts"][:30]:
    compact=row["excerpt"].replace("\n"," || ")
    print(
        "RUNNER_EXCERPT "
        f"center_line={row['center_line']} excerpt={compact}"
    )
PY

READY="$(
  grep '^CONTINUATION_RUNNER_INPUT_MAPPING_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R1_R1_INTERMEDIATE_SOURCE_WAVE_AND_EXACT_RUNNER_MAPPING_PROVEN"
  else
    echo "CLASSIFICATION=R46_R14_R1_R1_RUNNER_MAPPING_OR_INVENTORY_SEMANTICS_NOT_FULLY_PROVEN"
  fi

  echo "AUDIT_MODE=PURE_VALIDATOR_PLUS_STATIC_RUNNER_AUDIT_NO_SEARCH_NO_GPU_NO_WRITE"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_USED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(WAVE_SHA_KEY|INTERMEDIATE_CURRENT_SOURCE_WAVE_SHA256|CURRENT_COMMIT_DECLARED_SOURCE_WAVE_SHA256|FINAL_DIAGNOSTIC_CONTINUATION_WAVE_SHA256|CURRENT_BINDING_EXACT|ONLY_BACKED_ROOTS_DIFFER|R3_R2_VS_FINAL_DIFFERENT_ROOT_IDS|CONTINUATION_RUNNER_INPUT_MAPPING_READY|FINAL_DIAGNOSTIC_WAVE_ROLE|R14_SOURCE_WAVE_SHA256|R14_SEARCH_WORKPLAN_SHA256|R14_BACKUP_COMMIT_SHA256|R14_HISTORICAL_TASK_WORKPLAN_SHA256|R14_HISTORICAL_BACKUP_COMMIT_SHA256|R14_CHECKPOINT_SHA256|VALIDATION_MATRIX|ROOT_INVENTORY|HISTORICAL_CHECK|FINAL_STATE_CHECK|RUNNER_EXCERPT)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "R46_R14_EXACT_RUNNER_ARTIFACT_MAPPING_READY=true"
    echo "NEXT=R46_R14_R2_AUDIT_FULL_GPU_CONTINUATION_RUNTIME_INPUTS_AND_FREEZE_EXECUTION_COMMAND"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R1_R1_STATUS=PASS"
  else
    echo "R46_R14_EXACT_RUNNER_ARTIFACT_MAPPING_READY=false"
    echo "NEXT=R46_R14_R1_R2_READ_ONLY_AUDIT_RUNNER_HISTORICAL_MERGE_OR_INVENTORY_DIFF"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R1_R1_STATUS=FAIL"
  fi

  echo "EXACT_MAPPING_ENV=$ENVFILE"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
