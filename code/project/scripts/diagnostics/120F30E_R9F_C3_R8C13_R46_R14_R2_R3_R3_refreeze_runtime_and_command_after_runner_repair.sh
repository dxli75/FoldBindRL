#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_freeze_gpu_continuation_runtime_${STAMP}"
REPORT="$OUT/r46_r14_r2_r3_r3_runtime_preflight.json"
DETAILS="$OUT/r46_r14_r2_r3_r3_runtime_preflight.txt"
FROZEN_ENV="$OUT/r46_r14_runtime.env"
FROZEN_COMMAND="$OUT/r46_r14_frozen_execution_command.sh"
GPU_SNAPSHOT="$OUT/nvidia_smi_gpu_inventory.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R14R1R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R1_R1_resolve_intermediate_wave_and_inventory_semantics_*' \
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
LATEST_PACKING_FEATURE="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R1_R2_parameter_precise_packing_feature_resolution_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_LEDGER="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R2_R1_R1_trace_candidate_ledger_resolution_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_RUNNER_REPAIR="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R2_R1_patch_continuation_restore_binding_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R14R1R1:-}" ] && [ -d "$LATEST_R14R1R1" ] \
  || fail 2 "R46_R14_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R12:-}" ] && [ -d "$LATEST_R12" ] \
  || fail 2 "R46_R13_R2_R12_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_PACKING_FEATURE:-}" ] && [ -d "$LATEST_PACKING_FEATURE" ] \
  || fail 2 "R46_R14_R2_R1_R2_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_LEDGER:-}" ] && [ -d "$LATEST_LEDGER" ] \
  || fail 2 "R46_R14_R2_R2_R1_R1_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_RUNNER_REPAIR:-}" ] && [ -d "$LATEST_RUNNER_REPAIR" ] \
  || fail 2 "R46_R14_R2_R3_R2_R1_RUN_DIR_NOT_FOUND"

R14_REPORT="$LATEST_R14R1R1/r46_r14_r1_r1_lineage_inventory.json"
R14_MAPPING_ENV="$LATEST_R14R1R1/r46_r14_exact_runner_mapping.env"
R12_ENV="$LATEST_R12/preflight.env"
BASE_ENV="$LATEST_R1/preflight.env"
PACKING_FEATURE_REPORT="$LATEST_PACKING_FEATURE/r46_r14_r2_r1_r2_resolution.json"
PACKING_FEATURE_ENV="$LATEST_PACKING_FEATURE/r46_r14_packing_feature.env"
LEDGER_REPORT="$LATEST_LEDGER/r46_r14_r2_r2_r1_candidate_ledger.json"
LEDGER_ENV="$LATEST_LEDGER/r46_r14_candidate_ledger.env"
RUNNER_REPAIR_REPORT="$LATEST_RUNNER_REPAIR/r46_r14_r2_r3_r2_patch_validation.json"
CONT_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CONT_MODULE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"

for f in "$R14_REPORT" "$R14_MAPPING_ENV" "$R12_ENV" "$BASE_ENV" \
         "$PACKING_FEATURE_REPORT" "$PACKING_FEATURE_ENV" \
         "$LEDGER_REPORT" "$LEDGER_ENV" \
         "$RUNNER_REPAIR_REPORT" \
         "$CONT_RUNNER" "$CONT_MODULE"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$R14_REPORT" "$PACKING_FEATURE_REPORT" "$LEDGER_REPORT" \
  "$RUNNER_REPAIR_REPORT" "$CONT_RUNNER" <<'PY'
import hashlib,json,pathlib,sys
r=json.load(open(sys.argv[1]))
p=json.load(open(sys.argv[2]))
l=json.load(open(sys.argv[3]))
repair=json.load(open(sys.argv[4]))
runner=pathlib.Path(sys.argv[5])

if not r.get("continuation_runner_input_mapping_ready"):
    raise SystemExit("R14_R1_R1 exact runner mapping is not ready")
if not r.get("current_binding_exact"):
    raise SystemExit("R14_R1_R1 current lineage binding is not exact")
if not r.get("only_backed_roots_differ"):
    raise SystemExit("R14_R1_R1 backed-root inventory distinction is not exact")

if not p.get("packing_feature_artifact_resolved"):
    raise SystemExit("R14_R2_R1_R2 packing feature artifact is not resolved")
if p.get("required_contract")!="packing-policy-value-feature-collection-v1":
    raise SystemExit("R14_R2_R1_R2 packing feature contract differs")
if p.get("parameter_specific_loader_count")!=1:
    raise SystemExit("R14_R2_R1_R2 packing feature loader count differs")

if not l.get("candidate_ledger_resolved"):
    raise SystemExit("R14_R2_R2_R1_R1 candidate ledger is not resolved")
if l.get("ledger_contract")!="interleaved-terminal-candidate-ledger-v1":
    raise SystemExit("R14_R2_R2_R1_R1 candidate ledger contract differs")
if l.get("ledger_loader_line")!=259:
    raise SystemExit("R14_R2_R2_R1_R1 candidate ledger loader line differs")

if repair.get("classification") !=    "RUNNER_HISTORICAL_SNAPSHOT_OVERLAY_AND_PER_ROOT_WORKPLAN_BINDING_REPAIRED":
    raise SystemExit("runner repair classification differs")
checks=repair.get("checks") or {}
required_checks=(
    "merged_inventory_matches_final_authority",
    "merged_applied_terminal_event_count_7",
    "all_snapshot_checks_exact",
    "runner_sha_changed",
)
for key in required_checks:
    if checks.get(key) is not True:
        raise SystemExit(f"runner repair check is not true: {key}")
if not repair.get("old_frozen_runtime_invalidated"):
    raise SystemExit("runner repair did not invalidate old frozen runtime")
if not repair.get("old_frozen_command_must_not_execute"):
    raise SystemExit("runner repair did not invalidate old frozen command")

actual=hashlib.sha256(runner.read_bytes()).hexdigest()
expected=repair.get("runner_sha256_after")
if actual!=expected:
    raise SystemExit(
        f"patched runner SHA differs: {actual} != {expected}"
    )
PY

# Reuse the exact physical/scaffold/runtime artifact authorities already proven
# by R12. These are sourced only to expose paths; this stage performs no search.
# shellcheck disable=SC1090
source "$BASE_ENV"
# shellcheck disable=SC1090
source "$R12_ENV"
# shellcheck disable=SC1090
source "$R14_MAPPING_ENV"
# shellcheck disable=SC1090
source "$PACKING_FEATURE_ENV"
# shellcheck disable=SC1090
source "$LEDGER_ENV"

# Read-only GPU inventory. No process is killed, paused, or modified.
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi \
    --query-gpu=index,uuid,name,memory.total,memory.used,utilization.gpu \
    --format=csv,noheader,nounits \
    >"$GPU_SNAPSHOT" 2>&1 || true
else
  echo "NVIDIA_SMI_NOT_FOUND" >"$GPU_SNAPSHOT"
fi

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$R14_REPORT" \
  "$R14_MAPPING_ENV" \
  "$R12_ENV" \
  "$BASE_ENV" \
  "$PACKING_FEATURE_REPORT" \
  "$PACKING_FEATURE_ENV" \
  "$LEDGER_REPORT" \
  "$LEDGER_ENV" \
  "$RUNNER_REPAIR_REPORT" \
  "$CONT_RUNNER" \
  "$CONT_MODULE" \
  "$GPU_SNAPSHOT" \
  "$OUT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import pathlib
import re
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R14_REPORT=pathlib.Path(sys.argv[2]).resolve()
R14_MAPPING_ENV=pathlib.Path(sys.argv[3]).resolve()
R12_ENV=pathlib.Path(sys.argv[4]).resolve()
BASE_ENV=pathlib.Path(sys.argv[5]).resolve()
PACKING_FEATURE_REPORT=pathlib.Path(sys.argv[6]).resolve()
PACKING_FEATURE_ENV=pathlib.Path(sys.argv[7]).resolve()
LEDGER_REPORT=pathlib.Path(sys.argv[8]).resolve()
LEDGER_ENV=pathlib.Path(sys.argv[9]).resolve()
RUNNER_REPAIR_REPORT=pathlib.Path(sys.argv[10]).resolve()
RUNNER=pathlib.Path(sys.argv[11]).resolve()
CONT_MODULE=pathlib.Path(sys.argv[12]).resolve()
GPU_SNAPSHOT=pathlib.Path(sys.argv[13]).resolve()
OUT=pathlib.Path(sys.argv[14]).resolve()

def obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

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

def as_path(value,name):
    if not value:
        raise RuntimeError(f"{name} is absent")
    path=pathlib.Path(value).resolve()
    if not path.exists():
        raise RuntimeError(f"{name} path does not exist: {path}")
    return path

def recursive_values(doc:Any,key:str):
    values=[]
    if isinstance(doc,dict):
        if key in doc:
            values.append(doc[key])
        for value in doc.values():
            values.extend(recursive_values(value,key))
    elif isinstance(doc,list):
        for value in doc:
            values.extend(recursive_values(value,key))
    return values

def runner_cli(source,tree):
    rows=[]
    for node in ast.walk(tree):
        if not isinstance(node,ast.Call):
            continue
        if not (
            isinstance(node.func,ast.Attribute)
            and node.func.attr=="add_argument"
        ):
            continue
        args=[]
        for arg in node.args:
            try:
                args.append(ast.literal_eval(arg))
            except Exception:
                args.append(ast.get_source_segment(source,arg) or ast.unparse(arg))
        kwargs={}
        for kw in node.keywords:
            try:
                kwargs[kw.arg]=ast.literal_eval(kw.value)
            except Exception:
                kwargs[kw.arg]=ast.get_source_segment(source,kw.value) or ast.unparse(kw.value)
        rows.append({"line":node.lineno,"args":args,"kwargs":kwargs})
    return rows

def option_row(cli,opt):
    matches=[
        row for row in cli
        if opt in row["args"]
    ]
    if len(matches)!=1:
        raise RuntimeError(f"runner CLI option {opt} count={len(matches)}")
    return matches[0]

def default_for(cli,opt):
    row=option_row(cli,opt)
    return row["kwargs"].get("default")

def resolve_scalar(doc:dict,cli,opt,field,kind):
    values=[
        v for v in recursive_values(doc,field)
        if isinstance(v,(int,float)) and not isinstance(v,bool)
    ]
    unique=[]
    for v in values:
        if v not in unique:
            unique.append(v)
    default=default_for(cli,opt)

    if len(unique)==1:
        value=unique[0]
        method=f"SOURCE_WAVE_FIELD:{field}"
    elif len(unique)>1:
        # Same wave can contain per-root or nested records. For run-level
        # scalars, differing values are ambiguous and must not be guessed.
        raise RuntimeError(
            f"source wave {field} has multiple numeric values: {unique}"
        )
    elif default is not None:
        value=default
        method=f"RUNNER_ARGPARSE_DEFAULT:{opt}"
    else:
        raise RuntimeError(
            f"cannot resolve runtime scalar {field}/{opt}"
        )

    if kind=="int":
        value=int(value)
        if value <= 0:
            raise RuntimeError(f"{field} must be positive: {value}")
    elif kind=="float":
        value=float(value)
        if value <= 0.0:
            raise RuntimeError(f"{field} must be positive: {value}")
    return value,method,default

r14=obj(R14_REPORT)
mapping=load_env(R14_MAPPING_ENV)
r12_env=load_env(R12_ENV)
base_env=load_env(BASE_ENV)
packing_feature_report=obj(PACKING_FEATURE_REPORT)
packing_feature_env=load_env(PACKING_FEATURE_ENV)
ledger_report=obj(LEDGER_REPORT)
ledger_env=load_env(LEDGER_ENV)
runner_repair_report=obj(RUNNER_REPAIR_REPORT)
merged_env={**base_env,**r12_env}

required_mapping=(
    "R14_SOURCE_WAVE_MANIFEST",
    "R14_SOURCE_WAVE_SHA256",
    "R14_SEARCH_WORKPLAN",
    "R14_SEARCH_WORKPLAN_SHA256",
    "R14_BACKUP_COMMIT",
    "R14_BACKUP_COMMIT_SHA256",
    "R14_HISTORICAL_TASK_WORKPLAN",
    "R14_HISTORICAL_TASK_WORKPLAN_SHA256",
    "R14_HISTORICAL_BACKUP_COMMIT",
    "R14_HISTORICAL_BACKUP_COMMIT_SHA256",
    "R14_CHECKPOINT_SHA256",
)
missing=[k for k in required_mapping if not mapping.get(k)]
if missing:
    raise RuntimeError("R14 mapping env missing: "+",".join(missing))

source_wave=as_path(mapping["R14_SOURCE_WAVE_MANIFEST"],"R14_SOURCE_WAVE_MANIFEST")
workplan=as_path(mapping["R14_SEARCH_WORKPLAN"],"R14_SEARCH_WORKPLAN")
backup_commit=as_path(mapping["R14_BACKUP_COMMIT"],"R14_BACKUP_COMMIT")
historical_workplan=as_path(
    mapping["R14_HISTORICAL_TASK_WORKPLAN"],
    "R14_HISTORICAL_TASK_WORKPLAN",
)
historical_commit=as_path(
    mapping["R14_HISTORICAL_BACKUP_COMMIT"],
    "R14_HISTORICAL_BACKUP_COMMIT",
)

for path,expected,label in (
    (source_wave,mapping["R14_SOURCE_WAVE_SHA256"],"source wave"),
    (workplan,mapping["R14_SEARCH_WORKPLAN_SHA256"],"search workplan"),
    (backup_commit,mapping["R14_BACKUP_COMMIT_SHA256"],"backup commit"),
    (historical_workplan,mapping["R14_HISTORICAL_TASK_WORKPLAN_SHA256"],"historical workplan"),
    (historical_commit,mapping["R14_HISTORICAL_BACKUP_COMMIT_SHA256"],"historical backup commit"),
):
    if path.stem!=expected:
        raise RuntimeError(
            f"{label} path/SHA differs: {path.stem} != {expected}"
        )

wave_doc=obj(source_wave)
workplan_doc=obj(workplan)
backup_doc=obj(backup_commit)
historical_doc=obj(historical_commit)

target_values={
    str(v) for v in (
        wave_doc.get("target_id"),
        workplan_doc.get("target_id"),
        backup_doc.get("target_id"),
    )
    if v is not None
}
if len(target_values)!=1:
    raise RuntimeError(f"target identity differs: {sorted(target_values)}")
target_id=next(iter(target_values))

checkpoint_values={
    str(v) for v in (
        wave_doc.get("checkpoint_sha256"),
        backup_doc.get("checkpoint_sha256"),
        mapping.get("R14_CHECKPOINT_SHA256"),
    )
    if v is not None
}
if len(checkpoint_values)!=1:
    raise RuntimeError(
        f"checkpoint identity differs: {sorted(checkpoint_values)}"
    )
checkpoint_sha=next(iter(checkpoint_values))

runner_source=RUNNER.read_text(encoding="utf-8",errors="ignore")
runner_tree=ast.parse(runner_source)

patched_runner_expected_sha=str(
    runner_repair_report.get("runner_sha256_after") or ""
)
patched_runner_actual_sha=sha(RUNNER)
runner_patch_checks={
    "runner_sha_matches_repair_report":
        bool(patched_runner_expected_sha)
        and patched_runner_actual_sha==patched_runner_expected_sha,
    "overlay_marker_exactly_once":
        runner_source.count("R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1")==1,
    "historical_snapshot_map_present":
        "historical_snapshot_by_root" in runner_source,
    "merged_snapshot_map_present":
        "merged_snapshot_by_root" in runner_source,
    "per_root_restore_workplan_present":
        "expected_restore_workplan_sha256" in runner_source,
    "old_primary_global_restore_binding_removed":
        "expected_search_workplan_sha256=workplan_path.stem"
        not in runner_source,
}
if not all(runner_patch_checks.values()):
    raise RuntimeError(
        "patched continuation runner checks differ: "
        +json.dumps(runner_patch_checks,sort_keys=True)
    )

cli=runner_cli(runner_source,runner_tree)
cli_options=sorted({
    str(arg)
    for row in cli
    for arg in row["args"]
    if isinstance(arg,str) and arg.startswith("--")
})

required_cli=(
    "--project-root","--target-id","--source-wave-manifest",
    "--search-workplan","--backup-commit","--historical-task-workplan",
    "--historical-backup-commit","--packing-feature-artifact",
    "--packing-root-artifact","--context-artifact","--verified-context-artifact",
    "--field-artifact","--rotamer-index-artifact","--geometry-audit",
    "--scaffold-root","--receptor","--on-demand-candidate-limit",
    "--on-demand-cumulative-probability","--physical-gpu-id",
    "--simulations-per-root","--inference-batch-size",
    "--terminal-candidate-budget","--maximum-candidates-per-root","--write",
)
missing_cli=[x for x in required_cli if x not in cli_options]
if missing_cli:
    raise RuntimeError(
        "continuation runner missing expected CLI options: "
        +",".join(missing_cli)
    )

# Resolve already-proven physical/scaffold inputs from R12/Base env.
authority_names={
    "packing_root_artifact":"PACKING_ROOT_ARTIFACT",
    "context_artifact":"CONTEXT_ARTIFACT",
    "verified_context_artifact":"VERIFIED_CONTEXT_ARTIFACT",
    "field_artifact":"FIELD_ARTIFACT",
    "rotamer_index_artifact":"ROTAMER_INDEX_ARTIFACT",
    "geometry_audit":"GEOMETRY_AUDIT",
    "scaffold_root":"SCAFFOLD_ROOT",
    "receptor":"RECEPTOR",
}
runtime_paths={}
for out_name,env_name in authority_names.items():
    value=merged_env.get(env_name)
    runtime_paths[out_name]=as_path(value,env_name)

candidate_limit=int(merged_env.get("ON_DEMAND_CANDIDATE_LIMIT","0"))
cumulative_probability=float(
    merged_env.get("ON_DEMAND_CUMULATIVE_PROBABILITY","0")
)
if candidate_limit!=8:
    raise RuntimeError(
        f"on-demand candidate limit differs from proven R12 value: {candidate_limit}"
    )
if abs(cumulative_probability-0.95)>1e-12:
    raise RuntimeError(
        "on-demand cumulative probability differs from proven R12 value: "
        +str(cumulative_probability)
    )

# Resolve packing-feature artifact. Prefer exact R12/Base env authority. If not
# exported there, derive an exact content-addressed SHA/path from the source
# wave/workplan and require a unique project file.
# Exact packing feature authority from R14_R2_R1_R2.
if not packing_feature_report.get("packing_feature_artifact_resolved"):
    raise RuntimeError("packing feature report is not resolved")
if packing_feature_report.get("required_contract") != \
   "packing-policy-value-feature-collection-v1":
    raise RuntimeError("packing feature contract differs")
if packing_feature_report.get("parameter_specific_loader_count") != 1:
    raise RuntimeError("packing feature parameter loader count differs")

required_packing_env=(
    "R14_PACKING_FEATURE_ARTIFACT",
    "R14_PACKING_FEATURE_ARTIFACT_SHA256",
    "R14_PACKING_FEATURE_CONTRACT",
)
packing_env_missing=[
    key for key in required_packing_env
    if not packing_feature_env.get(key)
]
if packing_env_missing:
    raise RuntimeError(
        "packing feature env missing: "+",".join(packing_env_missing)
    )

packing_feature=as_path(
    packing_feature_env["R14_PACKING_FEATURE_ARTIFACT"],
    "R14_PACKING_FEATURE_ARTIFACT",
)
packing_feature_expected_sha=packing_feature_env[
    "R14_PACKING_FEATURE_ARTIFACT_SHA256"
]
packing_feature_contract=packing_feature_env["R14_PACKING_FEATURE_CONTRACT"]

if packing_feature_contract!="packing-policy-value-feature-collection-v1":
    raise RuntimeError("packing feature env contract differs")
if sha(packing_feature)!=packing_feature_expected_sha:
    raise RuntimeError("packing feature SHA differs from proven authority")
if (
    re.fullmatch(r"[0-9a-f]{64}",packing_feature.stem)
    and packing_feature.stem!=packing_feature_expected_sha
):
    raise RuntimeError("packing feature content-addressed path differs")

packing_feature_doc=obj(packing_feature)
if packing_feature_doc.get("contract")!=packing_feature_contract:
    raise RuntimeError("packing feature document contract differs")

current_root_ids={
    str(value)
    for value in recursive_values(backup_doc,"root_id")
    if value is not None
}
feature_root_ids={
    str(value)
    for value in recursive_values(packing_feature_doc,"root_id")
    if value is not None
}
if len(current_root_ids)!=10:
    raise RuntimeError(
        f"current continuation root count={len(current_root_ids)}"
    )
if len(feature_root_ids)!=41:
    raise RuntimeError(
        f"packing feature collection root count={len(feature_root_ids)}"
    )
if not current_root_ids <= feature_root_ids:
    raise RuntimeError(
        "packing feature artifact misses current roots: "
        +",".join(sorted(current_root_ids-feature_root_ids))
    )

selected_feature=packing_feature_report.get("selected_candidate") or {}
packing_feature_checks={
    "loader_count_one":
        packing_feature_report.get("parameter_specific_loader_count")==1,
    "contract_exact":
        packing_feature_contract=="packing-policy-value-feature-collection-v1",
    "file_sha_exact":
        sha(packing_feature)==packing_feature_expected_sha,
    "report_sha_exact":
        str(selected_feature.get("file_sha256"))==packing_feature_expected_sha,
    "report_path_exact":
        str(pathlib.Path(selected_feature.get("path","")).resolve())
        ==str(packing_feature),
    "feature_root_count_41":
        len(feature_root_ids)==41,
    "current_root_count_10":
        len(current_root_ids)==10,
    "covers_current_10_roots":
        current_root_ids <= feature_root_ids,
    "resolution_method_exact":
        packing_feature_report.get("resolution_method")
        =="UNIQUE_PARAMETER_PRECISE_CONTRACT_AND_LINEAGE_CANDIDATE",
}
if not all(packing_feature_checks.values()):
    raise RuntimeError(
        "packing feature authority checks differ: "
        +json.dumps(packing_feature_checks,sort_keys=True)
    )

packing_feature_resolution="R46_R14_R2_R1_R2_PARAMETER_PRECISE_PROVENANCE"
runtime_paths["packing_feature_artifact"]=packing_feature

# Resolve run-level scalar parameters: preserve source-wave value if uniquely
# present; otherwise freeze the audited argparse default.
scalar_specs=(
    ("physical_gpu_id","--physical-gpu-id","physical_gpu_id","int"),
    ("simulations_per_root","--simulations-per-root","simulations_per_root","int"),
    ("inference_batch_size","--inference-batch-size","inference_batch_size","int"),
    ("terminal_candidate_budget","--terminal-candidate-budget","terminal_candidate_budget","int"),
    ("maximum_candidates_per_root","--maximum-candidates-per-root","maximum_candidates_per_root","int"),
)
scalars={}
scalar_resolution={}
scalar_defaults={}
for out_name,opt,field,kind in scalar_specs:
    value,method,default=resolve_scalar(
        wave_doc,cli,opt,field,kind
    )
    scalars[out_name]=value
    scalar_resolution[out_name]=method
    scalar_defaults[out_name]=default

# Physical GPU3 is a frozen project contract.
if scalars["physical_gpu_id"]!=3:
    raise RuntimeError(
        "physical GPU binding differs from project contract: "
        +str(scalars["physical_gpu_id"])
    )

# Read-only GPU inventory.
gpu_lines=[
    line.strip()
    for line in GPU_SNAPSHOT.read_text(
        encoding="utf-8",errors="ignore"
    ).splitlines()
    if line.strip()
]
gpu3_rows=[]
for line in gpu_lines:
    parts=[x.strip() for x in line.split(",")]
    if parts and parts[0]=="3":
        gpu3_rows.append(parts)
gpu3_present=(len(gpu3_rows)==1)
if not gpu3_present:
    raise RuntimeError(
        "physical GPU3 not uniquely visible in nvidia-smi inventory"
    )

# Static GPU-binding contract. The runner uses device=cuda:0, so execution must
# expose only physical GPU3 unless the audited GPU binding helper proves another
# mapping. We freeze CUDA_VISIBLE_DEVICES=3 and require that the runner source
# indeed requests physical GPU ID and cuda:0.
gpu_source_checks={
    "runner_calls_audit_physical_gpu_binding":
        "audit_physical_gpu_binding(args.physical_gpu_id)" in runner_source,
    "runner_loads_active_on_cuda0":
        'device="cuda:0"' in runner_source
        or "device='cuda:0'" in runner_source,
    "runner_passes_physical_gpu_id_to_output":
        "physical_gpu_id" in runner_source,
}
if not all(gpu_source_checks.values()):
    raise RuntimeError(
        "runner GPU binding source contract differs: "
        +json.dumps(gpu_source_checks,sort_keys=True)
    )

cuda_visible_devices="3"

# Candidate ledger must be reused, not reset. Audit source + source wave lineage
# fields without executing the runner.
ledger_source_checks={
    "runner_mentions_candidate_ledger":
        "candidate_ledger" in runner_source.lower()
        or "ledger" in runner_source.lower(),
    "runner_marks_candidate_ledger_reset_false":
        '"candidate_ledger_reset": False' in runner_source
        or "'candidate_ledger_reset': False" in runner_source,
    "runner_calls_execute_resumable_search_wave":
        "execute_resumable_search_wave(" in runner_source,
}
if not all(ledger_source_checks.values()):
    raise RuntimeError(
        "candidate ledger reuse source contract differs: "
        +json.dumps(ledger_source_checks,sort_keys=True)
    )

# Exact candidate ledger authority from R14_R2_R2_R1_R1.
if not ledger_report.get("candidate_ledger_resolved"):
    raise RuntimeError("candidate ledger report is not resolved")
if ledger_report.get("ledger_contract") != \
   "interleaved-terminal-candidate-ledger-v1":
    raise RuntimeError("candidate ledger contract differs")
if ledger_report.get("ledger_loader_line") != 259:
    raise RuntimeError("candidate ledger loader line differs")

required_ledger_env=(
    "R14_CANDIDATE_LEDGER",
    "R14_CANDIDATE_LEDGER_SHA256",
    "R14_CANDIDATE_LEDGER_CONTRACT",
)
ledger_env_missing=[
    key for key in required_ledger_env
    if not ledger_env.get(key)
]
if ledger_env_missing:
    raise RuntimeError(
        "candidate ledger env missing: "+",".join(ledger_env_missing)
    )

candidate_ledger_path=as_path(
    ledger_env["R14_CANDIDATE_LEDGER"],
    "R14_CANDIDATE_LEDGER",
)
candidate_ledger_sha=ledger_env["R14_CANDIDATE_LEDGER_SHA256"]
candidate_ledger_contract=ledger_env["R14_CANDIDATE_LEDGER_CONTRACT"]

if candidate_ledger_contract!="interleaved-terminal-candidate-ledger-v1":
    raise RuntimeError("candidate ledger env contract differs")
if sha(candidate_ledger_path)!=candidate_ledger_sha:
    raise RuntimeError("candidate ledger SHA differs from proven authority")
if (
    re.fullmatch(r"[0-9a-f]{64}",candidate_ledger_path.stem)
    and candidate_ledger_path.stem!=candidate_ledger_sha
):
    raise RuntimeError("candidate ledger content-addressed path differs")

candidate_ledger_doc=obj(candidate_ledger_path)
if candidate_ledger_doc.get("contract")!=candidate_ledger_contract:
    raise RuntimeError("candidate ledger document contract differs")

# Production runner resolves ledger from source-wave explicit path + SHA.
wave_ledger_path=str(wave_doc.get("terminal_candidate_ledger_cache_path") or "")
wave_ledger_sha=str(
    wave_doc.get("terminal_candidate_ledger_artifact_sha256") or ""
)
if not wave_ledger_path or not wave_ledger_sha:
    raise RuntimeError(
        "source wave lacks explicit candidate ledger path/SHA authority"
    )
if pathlib.Path(wave_ledger_path).resolve()!=candidate_ledger_path:
    raise RuntimeError("source-wave candidate ledger path differs")
if wave_ledger_sha!=candidate_ledger_sha:
    raise RuntimeError("source-wave candidate ledger SHA differs")

selected_ledger=ledger_report.get("selected_candidate") or {}
candidate_ledger_checks={
    "contract_exact":
        candidate_ledger_contract=="interleaved-terminal-candidate-ledger-v1",
    "loader_line_259":
        ledger_report.get("ledger_loader_line")==259,
    "file_sha_exact":
        sha(candidate_ledger_path)==candidate_ledger_sha,
    "report_sha_exact":
        str(selected_ledger.get("file_sha256"))==candidate_ledger_sha,
    "report_path_exact":
        str(pathlib.Path(selected_ledger.get("path","")).resolve())
        ==str(candidate_ledger_path),
    "wave_path_exact":
        pathlib.Path(wave_ledger_path).resolve()==candidate_ledger_path,
    "wave_sha_exact":
        wave_ledger_sha==candidate_ledger_sha,
    "issued_count_7":
        selected_ledger.get("issued_count")==7,
    "resolution_method_exact":
        ledger_report.get("resolution_method")
        =="UNIQUE_RUNNER_OR_WAVE_DIRECT_LEDGER_PATH",
}
if not all(candidate_ledger_checks.values()):
    raise RuntimeError(
        "candidate ledger authority checks differ: "
        +json.dumps(candidate_ledger_checks,sort_keys=True)
    )

# Freeze source tree / runtime artifact hashes.
artifact_inventory={}
for label,path in {
    "source_wave":source_wave,
    "search_workplan":workplan,
    "backup_commit":backup_commit,
    "historical_task_workplan":historical_workplan,
    "historical_backup_commit":historical_commit,
    "candidate_ledger":candidate_ledger_path,
    "packing_feature_artifact":runtime_paths["packing_feature_artifact"],
    "packing_root_artifact":runtime_paths["packing_root_artifact"],
    "context_artifact":runtime_paths["context_artifact"],
    "verified_context_artifact":runtime_paths["verified_context_artifact"],
    "field_artifact":runtime_paths["field_artifact"],
    "rotamer_index_artifact":runtime_paths["rotamer_index_artifact"],
    "geometry_audit":runtime_paths["geometry_audit"],
    "receptor":runtime_paths["receptor"],
    "runner":RUNNER,
    "continuation_module":CONT_MODULE,
}.items():
    if not path.exists():
        raise RuntimeError(f"freeze input missing: {label}:{path}")
    artifact_inventory[label]={
        "path":str(path),
        "sha256":sha(path),
        "size":path.stat().st_size,
    }

# scaffold_root is a directory, not a single immutable file.
scaffold_root=runtime_paths["scaffold_root"]
if not scaffold_root.is_dir():
    raise RuntimeError(f"scaffold root is not a directory: {scaffold_root}")

# Freeze an explicit command. It is NOT executed in this stage.
command_args=[
    str(sys.executable),
    str(RUNNER),
    "--project-root",str(P),
    "--target-id",target_id,
    "--source-wave-manifest",str(source_wave),
    "--search-workplan",str(workplan),
    "--backup-commit",str(backup_commit),
    "--historical-task-workplan",str(historical_workplan),
    "--historical-backup-commit",str(historical_commit),
    "--packing-feature-artifact",str(runtime_paths["packing_feature_artifact"]),
    "--packing-root-artifact",str(runtime_paths["packing_root_artifact"]),
    "--context-artifact",str(runtime_paths["context_artifact"]),
    "--verified-context-artifact",str(runtime_paths["verified_context_artifact"]),
    "--field-artifact",str(runtime_paths["field_artifact"]),
    "--rotamer-index-artifact",str(runtime_paths["rotamer_index_artifact"]),
    "--geometry-audit",str(runtime_paths["geometry_audit"]),
    "--scaffold-root",str(scaffold_root),
    "--receptor",str(runtime_paths["receptor"]),
    "--on-demand-candidate-limit",str(candidate_limit),
    "--on-demand-cumulative-probability",str(cumulative_probability),
    "--physical-gpu-id",str(scalars["physical_gpu_id"]),
    "--simulations-per-root",str(scalars["simulations_per_root"]),
    "--inference-batch-size",str(scalars["inference_batch_size"]),
    "--terminal-candidate-budget",str(scalars["terminal_candidate_budget"]),
    "--maximum-candidates-per-root",str(scalars["maximum_candidates_per_root"]),
    "--write",
]

command_line=" ".join(shlex.quote(x) for x in command_args)
command_script=OUT/"r46_r14_frozen_execution_command.sh"
command_script.write_text(
    "#!/usr/bin/env bash\n"
    "set -euo pipefail\n"
    "cd "+shlex.quote(str(P))+"\n"
    "export CUDA_VISIBLE_DEVICES="+shlex.quote(cuda_visible_devices)+"\n"
    "exec "+command_line+"\n",
    encoding="utf-8",
)
command_script.chmod(0o750)

frozen_env=OUT/"r46_r14_runtime.env"
env_lines={
    "R14_PROJECT_ROOT":str(P),
    "R14_TARGET_ID":target_id,
    "R14_CHECKPOINT_SHA256":checkpoint_sha,
    "R14_SOURCE_WAVE_MANIFEST":str(source_wave),
    "R14_SOURCE_WAVE_SHA256":source_wave.stem,
    "R14_SEARCH_WORKPLAN":str(workplan),
    "R14_SEARCH_WORKPLAN_SHA256":workplan.stem,
    "R14_BACKUP_COMMIT":str(backup_commit),
    "R14_BACKUP_COMMIT_SHA256":backup_commit.stem,
    "R14_HISTORICAL_TASK_WORKPLAN":str(historical_workplan),
    "R14_HISTORICAL_TASK_WORKPLAN_SHA256":historical_workplan.stem,
    "R14_HISTORICAL_BACKUP_COMMIT":str(historical_commit),
    "R14_HISTORICAL_BACKUP_COMMIT_SHA256":historical_commit.stem,
    "R14_PACKING_FEATURE_ARTIFACT":str(runtime_paths["packing_feature_artifact"]),
    "R14_PACKING_ROOT_ARTIFACT":str(runtime_paths["packing_root_artifact"]),
    "R14_CONTEXT_ARTIFACT":str(runtime_paths["context_artifact"]),
    "R14_VERIFIED_CONTEXT_ARTIFACT":str(runtime_paths["verified_context_artifact"]),
    "R14_FIELD_ARTIFACT":str(runtime_paths["field_artifact"]),
    "R14_ROTAMER_INDEX_ARTIFACT":str(runtime_paths["rotamer_index_artifact"]),
    "R14_GEOMETRY_AUDIT":str(runtime_paths["geometry_audit"]),
    "R14_SCAFFOLD_ROOT":str(scaffold_root),
    "R14_RECEPTOR":str(runtime_paths["receptor"]),
    "R14_ON_DEMAND_CANDIDATE_LIMIT":str(candidate_limit),
    "R14_ON_DEMAND_CUMULATIVE_PROBABILITY":str(cumulative_probability),
    "R14_PHYSICAL_GPU_ID":str(scalars["physical_gpu_id"]),
    "R14_CUDA_VISIBLE_DEVICES":cuda_visible_devices,
    "R14_SIMULATIONS_PER_ROOT":str(scalars["simulations_per_root"]),
    "R14_INFERENCE_BATCH_SIZE":str(scalars["inference_batch_size"]),
    "R14_TERMINAL_CANDIDATE_BUDGET":str(scalars["terminal_candidate_budget"]),
    "R14_MAXIMUM_CANDIDATES_PER_ROOT":str(scalars["maximum_candidates_per_root"]),
    "R14_CANDIDATE_LEDGER":str(candidate_ledger_path),
    "R14_CANDIDATE_LEDGER_SHA256":candidate_ledger_sha,
    "R14_FROZEN_COMMAND":str(command_script),
}
frozen_env.write_text(
    "".join(
        key+"="+shlex.quote(value)+"\n"
        for key,value in env_lines.items()
    ),
    encoding="utf-8",
)

runtime_ready=(
    r14.get("continuation_runner_input_mapping_ready") is True
    and all(runner_patch_checks.values())
    and all(packing_feature_checks.values())
    and all(candidate_ledger_checks.values())
    and candidate_ledger_path.exists()
    and target_id!=""
    and checkpoint_sha==mapping["R14_CHECKPOINT_SHA256"]
    and gpu3_present
    and all(gpu_source_checks.values())
    and all(ledger_source_checks.values())
    and candidate_limit==8
    and abs(cumulative_probability-0.95)<=1e-12
    and len(artifact_inventory)>=10
    and command_script.exists()
)

report={
    "contract":"r46-r14-r2-frozen-gpu-continuation-runtime-preflight-v1",
    "audit_mode":"READ_ONLY_RUNTIME_INPUT_AUDIT_AND_COMMAND_FREEZE_NO_GPU_ALLOCATION_NO_SEARCH_NO_WRITE",
    "target_id":target_id,
    "checkpoint_sha256":checkpoint_sha,
    "runner_repair_report":str(RUNNER_REPAIR_REPORT),
    "runner_repair_sha256_after":patched_runner_expected_sha,
    "runner_patch_checks":runner_patch_checks,
    "old_pre_repair_frozen_command_invalidated":True,
    "exact_lineage_mapping":{
        "source_wave_sha256":source_wave.stem,
        "search_workplan_sha256":workplan.stem,
        "backup_commit_sha256":backup_commit.stem,
        "historical_task_workplan_sha256":historical_workplan.stem,
        "historical_backup_commit_sha256":historical_commit.stem,
    },
    "runtime_paths":{
        key:str(value) for key,value in runtime_paths.items()
    },
    "packing_feature_resolution":packing_feature_resolution,
    "packing_feature_checks":packing_feature_checks,
    "packing_feature_root_count":len(feature_root_ids),
    "packing_feature_current_root_count":len(current_root_ids),
    "on_demand_candidate_limit":candidate_limit,
    "on_demand_cumulative_probability":cumulative_probability,
    "runtime_scalars":scalars,
    "runtime_scalar_resolution":scalar_resolution,
    "runtime_scalar_defaults":scalar_defaults,
    "gpu_inventory_lines":gpu_lines,
    "gpu3_row":gpu3_rows[0] if gpu3_rows else None,
    "gpu3_present":gpu3_present,
    "cuda_visible_devices":cuda_visible_devices,
    "gpu_source_checks":gpu_source_checks,
    "candidate_ledger_path":str(candidate_ledger_path),
    "candidate_ledger_sha256":candidate_ledger_sha,
    "candidate_ledger_checks":candidate_ledger_checks,
    "ledger_source_checks":ledger_source_checks,
    "artifact_inventory":artifact_inventory,
    "scaffold_root":str(scaffold_root),
    "runner_cli_options":cli_options,
    "frozen_command":str(command_script),
    "frozen_command_sha256":sha(command_script),
    "frozen_runtime_env":str(frozen_env),
    "frozen_runtime_env_sha256":sha(frozen_env),
    "continuation_execution_input_ready":runtime_ready,
    "source_modified":False,
    "production_cache_modified":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "gpu_model_loaded":False,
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
    "CONTINUATION_EXECUTION_INPUT_READY="
    +str(bool(d["continuation_execution_input_ready"])).lower()
)
print("TARGET_ID="+d["target_id"])
print("CHECKPOINT_SHA256="+d["checkpoint_sha256"])
print(
    "RUNNER_REPAIR_SHA256_AFTER="
    +d["runner_repair_sha256_after"]
)
print(
    "OLD_PRE_REPAIR_FROZEN_COMMAND_INVALIDATED="
    +str(bool(d["old_pre_repair_frozen_command_invalidated"])).lower()
)
for key,value in sorted(d["runner_patch_checks"].items()):
    print(
        "RUNNER_PATCH_CHECK %s=%s"
        %(key,str(bool(value)).lower())
    )
m=d["exact_lineage_mapping"]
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
print("PACKING_FEATURE_RESOLUTION="+d["packing_feature_resolution"])
print("PACKING_FEATURE_ROOT_COUNT="+str(d["packing_feature_root_count"]))
print(
    "PACKING_FEATURE_CURRENT_ROOT_COUNT="
    +str(d["packing_feature_current_root_count"])
)
print("PHYSICAL_GPU_ID="+str(d["runtime_scalars"]["physical_gpu_id"]))
print("CUDA_VISIBLE_DEVICES="+d["cuda_visible_devices"])
print("GPU3_PRESENT="+str(bool(d["gpu3_present"])).lower())
print("GPU3_ROW="+",".join(d["gpu3_row"] or []))
print(
    "SIMULATIONS_PER_ROOT="
    +str(d["runtime_scalars"]["simulations_per_root"])
)
print(
    "INFERENCE_BATCH_SIZE="
    +str(d["runtime_scalars"]["inference_batch_size"])
)
print(
    "TERMINAL_CANDIDATE_BUDGET="
    +str(d["runtime_scalars"]["terminal_candidate_budget"])
)
print(
    "MAXIMUM_CANDIDATES_PER_ROOT="
    +str(d["runtime_scalars"]["maximum_candidates_per_root"])
)
print(
    "ON_DEMAND_CANDIDATE_LIMIT="
    +str(d["on_demand_candidate_limit"])
)
print(
    "ON_DEMAND_CUMULATIVE_PROBABILITY="
    +str(d["on_demand_cumulative_probability"])
)
print("CANDIDATE_LEDGER_PATH="+d["candidate_ledger_path"])
print(
    "CANDIDATE_LEDGER_SHA256="
    +str(d["candidate_ledger_sha256"])
)
for key,value in sorted(d["packing_feature_checks"].items()):
    print("PACKING_FEATURE_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["candidate_ledger_checks"].items()):
    print("CANDIDATE_LEDGER_CHECK %s=%s"%(key,str(bool(value)).lower()))
print("FROZEN_COMMAND="+d["frozen_command"])
print("FROZEN_COMMAND_SHA256="+d["frozen_command_sha256"])
print("FROZEN_RUNTIME_ENV="+d["frozen_runtime_env"])
print("FROZEN_RUNTIME_ENV_SHA256="+d["frozen_runtime_env_sha256"])

for key,value in sorted(d["runtime_scalar_resolution"].items()):
    print("SCALAR_RESOLUTION %s=%s"%(key,value))
for key,value in sorted(d["gpu_source_checks"].items()):
    print("GPU_CHECK %s=%s"%(key,str(bool(value)).lower()))
for key,value in sorted(d["ledger_source_checks"].items()):
    print("LEDGER_CHECK %s=%s"%(key,str(bool(value)).lower()))
for label,row in sorted(d["artifact_inventory"].items()):
    print(
        "ARTIFACT "
        f"label={label} sha={row['sha256']} size={row['size']} "
        f"path={row['path']}"
    )
PY

READY="$(
  grep '^CONTINUATION_EXECUTION_INPUT_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R14_R2_R3_R3_POST_REPAIR_GPU_CONTINUATION_RUNTIME_AND_COMMAND_REFROZEN"
  else
    echo "CLASSIFICATION=R46_R14_R2_R3_R3_POST_REPAIR_RUNTIME_OR_COMMAND_NOT_FULLY_REFROZEN"
  fi

  echo "AUDIT_MODE=READ_ONLY_RUNTIME_INPUT_AUDIT_AND_COMMAND_FREEZE_NO_GPU_ALLOCATION_NO_SEARCH_NO_WRITE"
  echo "RUNNER_REPAIR_AUTHORITY=R46_R14_R2_R3_R2_R1"
  echo "POST_REPAIR_REFREEZE=true"
  echo "PRE_REPAIR_FROZEN_COMMAND_INVALIDATED=true"
  echo "PACKING_FEATURE_AUTHORITY=R46_R14_R2_R1_R2_PARAMETER_PRECISE_PROVENANCE"
  echo "CANDIDATE_LEDGER_AUTHORITY=R46_R14_R2_R2_R1_R1_DIRECT_WAVE_PATH_PROVENANCE"
  echo "PACKING_FEATURE_AUTODISCOVERY_DISABLED=true"
  echo "CANDIDATE_LEDGER_AUTODISCOVERY_DISABLED=true"
  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "GPU_MODEL_LOADED=false"
  echo "SEARCH_EXECUTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(CONTINUATION_EXECUTION_INPUT_READY|TARGET_ID|CHECKPOINT_SHA256|RUNNER_REPAIR_SHA256_AFTER|OLD_PRE_REPAIR_FROZEN_COMMAND_INVALIDATED|RUNNER_PATCH_CHECK|R14_SOURCE_WAVE_SHA256|R14_SEARCH_WORKPLAN_SHA256|R14_BACKUP_COMMIT_SHA256|R14_HISTORICAL_TASK_WORKPLAN_SHA256|R14_HISTORICAL_BACKUP_COMMIT_SHA256|PACKING_FEATURE_RESOLUTION|PACKING_FEATURE_ROOT_COUNT|PACKING_FEATURE_CURRENT_ROOT_COUNT|PACKING_FEATURE_CHECK|PHYSICAL_GPU_ID|CUDA_VISIBLE_DEVICES|GPU3_PRESENT|GPU3_ROW|SIMULATIONS_PER_ROOT|INFERENCE_BATCH_SIZE|TERMINAL_CANDIDATE_BUDGET|MAXIMUM_CANDIDATES_PER_ROOT|ON_DEMAND_CANDIDATE_LIMIT|ON_DEMAND_CUMULATIVE_PROBABILITY|CANDIDATE_LEDGER_PATH|CANDIDATE_LEDGER_SHA256|CANDIDATE_LEDGER_CHECK|FROZEN_COMMAND|FROZEN_COMMAND_SHA256|FROZEN_RUNTIME_ENV|FROZEN_RUNTIME_ENV_SHA256|SCALAR_RESOLUTION|GPU_CHECK|LEDGER_CHECK|ARTIFACT)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "R46_R14_FROZEN_CONTINUATION_COMMAND_READY=true"
    echo "NEXT=R46_R14_R3_EXECUTE_FROZEN_SAME_TREE_CONTINUATION_ON_GPU3_ONCE_AND_AUDIT_REAL_WAVE_REUSE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_STATUS=PASS"
  else
    echo "R46_R14_FROZEN_CONTINUATION_COMMAND_READY=false"
    echo "NEXT=R46_R14_R2_R3_R3_R1_READ_ONLY_AUDIT_POST_REPAIR_RUNTIME_OR_GPU_BINDING"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R14_R2_R3_R3_STATUS=FAIL"
  fi

  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "FROZEN_COMMAND=$FROZEN_COMMAND"
  echo "FROZEN_ENV=$FROZEN_ENV"
  echo "GPU_SNAPSHOT=$GPU_SNAPSHOT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
