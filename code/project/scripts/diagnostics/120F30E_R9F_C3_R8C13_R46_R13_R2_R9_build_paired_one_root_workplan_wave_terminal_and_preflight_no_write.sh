#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R9"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_paired_workplan_wave_terminal_no_write_preflight_${STAMP}"
PREP="$OUT/paired_triple_prep.json"
ENVFILE="$OUT/paired_triple.env"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
RESULT="$OUT/r46_r13_r2_r9_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R7="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R7_paired_one_root_wave_terminal_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R8="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R8_audit_final_paired_no_write_failure_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R7:-}" ] && [ -d "$LATEST_R7" ] \
  || fail 2 "R46_R13_R2_R7_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_R8" ] || fail 2 "R46_R13_R2_R8_SUMMARY_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R8_STATUS=PASS$' "$LATEST_R8" \
  || fail 2 "R46_R13_R2_R8_NOT_PASS"
grep -q '^FAILURE_CLASS=WORKPLAN_TASK_INVENTORY_DOES_NOT_COVER_WAVE$' "$LATEST_R8" \
  || fail 2 "R46_R13_R2_R8_FAILURE_CLASS_DIFFERS"
grep -q '^ALL_PROVENANCE_CHECKS_PASS=true$' "$LATEST_R8" \
  || fail 2 "R46_R13_R2_R8_PROVENANCE_NOT_CLOSED"
grep -q '^FOREIGN_ROOT_FIELD_COUNT=0$' "$LATEST_R8" \
  || fail 2 "R46_R13_R2_R8_FOREIGN_ROOT_FIELDS_REMAIN"

R7_PREP="$LATEST_R7/paired_view_prep.json"
R7_RESULT="$LATEST_R7/r46_r13_r2_f5_result.json"
[ -s "$R7_RESULT" ] || R7_RESULT="$LATEST_R7/r46_r13_r2_r5_result.json"
BASE_ENV="$LATEST_R1/preflight.env"

for f in "$R7_PREP" "$R7_RESULT" "$BASE_ENV"; do
  [ -s "$f" ] || fail 2 "REQUIRED_PREVIOUS_INPUT_NOT_FOUND:$f"
done

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
[ -s "$COMMIT_SCRIPT" ] || fail 2 "PERSISTENT_ENTRYPOINT_NOT_FOUND"

# shellcheck disable=SC1090
source "$BASE_ENV"

required_runtime_vars=(
  PROJECT_ROOT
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
    fail 2 "BASE_RUNTIME_ENV_VARIABLE_MISSING:$var_name"
  fi
done

# Previous failed no-write preflight must have left production cache unchanged.
"$PYTHON" - "$R7_RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("production_cache_manifest_unchanged"):
    raise SystemExit("R46_R13_R2_R7 production cache manifest changed")
if d.get("persistent_write_requested") or d.get("persistent_write_executed"):
    raise SystemExit("R46_R13_R2_R7 unexpectedly requested/executed persistent write")
PY

# Production persistent-cache manifest before this preflight.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.before.json" <<'PY'
import hashlib,json,pathlib,sys
P=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()
roots=[
    P/"cache/interleaved_mcts_tree_snapshots",
    P/"cache/interleaved_native_terminal_backup_commits",
]
rows=[]
for root in roots:
    if not root.exists():
        continue
    for path in sorted(root.glob("*.json")):
        rows.append({
            "path":str(path.relative_to(P)),
            "sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
            "size":path.stat().st_size,
        })
out.write_text(json.dumps(rows,indent=2,sort_keys=True)+"\n")
PY

# Build a provenance-closed diagnostic triple:
# 1-root search workplan -> 1-root wave -> 1-event terminal.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R7_PREP" "$COMMIT_SCRIPT" "$OUT" \
  >"$PREP" <<'PY'
from __future__ import annotations

import ast
import importlib.util
import json
import pathlib
import shlex
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R7_PREP=pathlib.Path(sys.argv[2]).resolve()
COMMIT_SCRIPT=pathlib.Path(sys.argv[3]).resolve()
OUT=pathlib.Path(sys.argv[4]).resolve()

sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def load_dynamic(path:pathlib.Path):
    raw=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw,dict):
        raise RuntimeError(f"artifact not object: {path}")
    return load_content_addressed(path,raw["contract"])

def walk(obj:Any,path=()):
    if isinstance(obj,dict):
        yield path,obj
        for k,v in obj.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(obj,list):
        for i,v in enumerate(obj):
            yield from walk(v,path+(str(i),))

def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

prev=json.load(open(R7_PREP))
selected_root=str(prev["selected_root_id"])
selected_snapshot=str(prev["selected_snapshot_sha256"])

source_wave_path=pathlib.Path(prev["paired_one_root_wave"]).resolve()
source_terminal_path=pathlib.Path(prev["paired_single_terminal"]).resolve()
source_workplan_path=pathlib.Path(prev["search_workplan"]).resolve()

source_wave_path,wave=load_dynamic(source_wave_path)
source_terminal_path,terminal=load_dynamic(source_terminal_path)
source_workplan_path,workplan=load_dynamic(source_workplan_path)

if ids(wave,"root_id") != [selected_root]:
    raise RuntimeError("source paired wave is not one-root")
if ids(terminal,"root_id") != [selected_root]:
    raise RuntimeError("source paired terminal is not one-root")
if len(terminal.get("decisions",[])) != 1:
    raise RuntimeError("source paired terminal decision count differs")

selected_task=str(terminal["decisions"][0].get("task_id"))
selected_context=str(terminal["decisions"][0].get("context_id"))
if not selected_task or not selected_context:
    raise RuntimeError("selected terminal task/context identity missing")

# Import the exact production entrypoint and reuse its content-addressed writer.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_triple_entrypoint",
    COMMIT_SCRIPT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("official _write helper absent")

# Locate the exact function containing the official primary-vs-wave-root check
# and record which workplan list keys it references. This is audit provenance;
# filtering below is root-identity based and does not guess from key names.
commit_text=COMMIT_SCRIPT.read_text(encoding="utf-8")
commit_tree=ast.parse(commit_text)
inventory_function=None
inventory_function_source=None
inventory_string_literals=[]
for fn in [n for n in ast.walk(commit_tree) if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef))]:
    src=ast.get_source_segment(commit_text,fn) or ast.unparse(fn)
    if "workplan task inventory does not cover wave" in src:
        inventory_function=fn.name
        inventory_function_source=src
        inventory_string_literals=sorted({
            n.value
            for n in ast.walk(fn)
            if isinstance(n,ast.Constant) and isinstance(n.value,str)
        })
        break
if inventory_function is None:
    raise RuntimeError("official workplan inventory function unresolved")

# Build the one-root workplan. Any list whose records explicitly carry
# root_id is a root-scoped inventory and is filtered to the selected root.
one_workplan=json.loads(json.dumps(workplan))
workplan_changed=[]
selected_root_record_lists={}

def filter_root_record_lists(container:Any,path=()):
    if isinstance(container,dict):
        for key,value in list(container.items()):
            child_path=path+(str(key),)
            if isinstance(value,list) and value:
                if all(isinstance(row,dict) and "root_id" in row for row in value):
                    before_roots=sorted({str(row.get("root_id")) for row in value})
                    filtered=[
                        json.loads(json.dumps(row))
                        for row in value
                        if str(row.get("root_id"))==selected_root
                    ]
                    # Only root-scoped inventories that contain the selected root
                    # are part of this one-root projection.
                    if selected_root in before_roots:
                        container[key]=filtered
                        selected_root_record_lists[".".join(child_path)]={
                            "before_roots":before_roots,
                            "after_count":len(filtered),
                        }
                        if len(filtered)!=len(value):
                            workplan_changed.append(".".join(child_path))
                        continue
            filter_root_record_lists(value,child_path)
    elif isinstance(container,list):
        for i,value in enumerate(container):
            filter_root_record_lists(value,path+(str(i),))

filter_root_record_lists(one_workplan)

# Known scalar/list inventory fields are synchronized only when present.
for key in ("root_ids","search_root_ids"):
    if isinstance(one_workplan.get(key),list):
        one_workplan[key]=[selected_root]
        workplan_changed.append(key)
for key in ("task_ids","search_task_ids"):
    if isinstance(one_workplan.get(key),list):
        one_workplan[key]=[selected_task]
        workplan_changed.append(key)
for key in ("context_ids","search_context_ids"):
    if isinstance(one_workplan.get(key),list):
        one_workplan[key]=[selected_context]
        workplan_changed.append(key)

# Counts are updated only for explicit root/task/context inventory count names.
for key in ("root_count","task_count","search_task_count","context_count"):
    if key in one_workplan and isinstance(one_workplan[key],int):
        one_workplan[key]=1
        workplan_changed.append(key)

# The selected root/task/context must remain present, and root-scoped records
# must not retain foreign roots.
wp_roots=ids(one_workplan,"root_id")
wp_tasks=ids(one_workplan,"task_id")
wp_contexts=ids(one_workplan,"context_id")
if selected_root not in wp_roots:
    raise RuntimeError("one-root workplan lost selected root")
if selected_task not in wp_tasks:
    raise RuntimeError("one-root workplan lost selected task")
if selected_context not in wp_contexts:
    raise RuntimeError("one-root workplan lost selected context")

foreign_root_lists={}
for path,objrow in walk(one_workplan):
    if not isinstance(objrow,dict):
        continue
# Check every root-record list after projection.
def inspect_root_lists(container:Any,path=()):
    if isinstance(container,dict):
        for key,value in container.items():
            child=path+(str(key),)
            if isinstance(value,list) and value and all(
                isinstance(row,dict) and "root_id" in row for row in value
            ):
                roots=sorted({str(row.get("root_id")) for row in value})
                if roots != [selected_root]:
                    foreign_root_lists[".".join(child)]=roots
            inspect_root_lists(value,child)
    elif isinstance(container,list):
        for i,value in enumerate(container):
            inspect_root_lists(value,path+(str(i),))
inspect_root_lists(one_workplan)
if foreign_root_lists:
    raise RuntimeError(
        "one-root workplan retains foreign root list: "
        +json.dumps(foreign_root_lists,sort_keys=True)
    )

workplan_dir=OUT/"paired_one_root_search_workplan"
workplan_path,workplan_sha=write_helper(workplan_dir,one_workplan)
if workplan_path is None or workplan_sha is None:
    raise RuntimeError("one-root workplan materialization failed")
workplan_path=pathlib.Path(workplan_path).resolve()
loaded_wp_path,round_wp=load_dynamic(workplan_path)
if loaded_wp_path.resolve()!=workplan_path or round_wp!=one_workplan:
    raise RuntimeError("one-root workplan roundtrip differs")

# Build a one-root wave bound to the NEW one-root workplan artifact.
paired_wave=json.loads(json.dumps(wave))
paired_wave["search_workplan_sha256"]=str(workplan_sha)

# Reconfirm all root-scoped wave inventories contain only selected root.
for key,value in paired_wave.items():
    if isinstance(value,list) and value and all(
        isinstance(row,dict) and "root_id" in row for row in value
    ):
        roots=sorted({str(row.get("root_id")) for row in value})
        if roots != [selected_root]:
            raise RuntimeError(f"paired wave foreign root inventory: {key}={roots}")

wave_dir=OUT/"paired_one_root_wave"
wave_path,wave_sha=write_helper(wave_dir,paired_wave)
if wave_path is None or wave_sha is None:
    raise RuntimeError("paired one-root wave materialization failed")
wave_path=pathlib.Path(wave_path).resolve()
loaded_wave_path,round_wave=load_dynamic(wave_path)
if loaded_wave_path.resolve()!=wave_path or round_wave!=paired_wave:
    raise RuntimeError("paired one-root wave roundtrip differs")

# Build the one-event terminal bound to the NEW wave artifact.
paired_terminal=json.loads(json.dumps(terminal))
old_source_search_run_sha=paired_terminal.get("source_search_run_sha256")
paired_terminal["source_search_run_sha256"]=str(wave_sha)

# Scientific/evaluation identity remains frozen.
orig_decision=terminal["decisions"][0]
new_decision=paired_terminal["decisions"][0]
for key in (
    "candidate_id","root_id","task_id","context_id","sequence",
    "terminal_status","terminal_reward","backup_value",
    "decision_fingerprint","path_fingerprint","search_path_node_ids",
):
    if new_decision.get(key)!=orig_decision.get(key):
        raise RuntimeError(f"terminal scientific field changed: {key}")

terminal_dir=OUT/"paired_single_event_terminal"
terminal_path,terminal_sha=write_helper(terminal_dir,paired_terminal)
if terminal_path is None or terminal_sha is None:
    raise RuntimeError("paired terminal materialization failed")
terminal_path=pathlib.Path(terminal_path).resolve()
loaded_terminal_path,round_terminal=load_dynamic(terminal_path)
if loaded_terminal_path.resolve()!=terminal_path or round_terminal!=paired_terminal:
    raise RuntimeError("paired terminal roundtrip differs")

# Exact production pre-backup equalities.
provenance_checks={
    "wave_target_equals_terminal_target":
        paired_wave.get("target_id")==paired_terminal.get("target_id"),
    "wave_target_equals_workplan_target":
        paired_wave.get("target_id")==one_workplan.get("target_id"),
    "wave_search_workplan_sha_equals_workplan_artifact":
        paired_wave.get("search_workplan_sha256")==workplan_path.stem,
    "terminal_source_search_run_sha_equals_wave_artifact":
        paired_terminal.get("source_search_run_sha256")==wave_path.stem,
}
if not all(provenance_checks.values()):
    raise RuntimeError(
        "paired triple provenance preflight failed: "
        +json.dumps(provenance_checks,sort_keys=True)
    )

# The exact inventory relation that failed at R2_R8 must now be set-equal.
wave_root_ids=set(ids(paired_wave,"root_id"))
workplan_root_ids=set(ids(one_workplan,"root_id"))
# Workplan may contain provenance copies of root IDs in non-primary fields, so
# additionally require the selected root only in explicit root-record lists.
root_record_roots=set()
def gather_root_record_roots(container:Any):
    if isinstance(container,dict):
        for value in container.values():
            if isinstance(value,list) and value and all(
                isinstance(row,dict) and "root_id" in row for row in value
            ):
                root_record_roots.update(str(row.get("root_id")) for row in value)
            gather_root_record_roots(value)
    elif isinstance(container,list):
        for value in container:
            gather_root_record_roots(value)
gather_root_record_roots(one_workplan)

if wave_root_ids != {selected_root}:
    raise RuntimeError(f"paired wave root set differs: {sorted(wave_root_ids)}")
if root_record_roots != {selected_root}:
    raise RuntimeError(
        f"workplan root-record inventory differs: {sorted(root_record_roots)}"
    )

env_path=OUT/"paired_triple.env"
env_path.write_text(
    "PAIRED_WORKPLAN="+shlex.quote(str(workplan_path))+"\n"
    +"PAIRED_WORKPLAN_SHA256="+shlex.quote(str(workplan_sha))+"\n"
    +"PAIRED_WAVE="+shlex.quote(str(wave_path))+"\n"
    +"PAIRED_WAVE_SHA256="+shlex.quote(str(wave_sha))+"\n"
    +"PAIRED_TERMINAL="+shlex.quote(str(terminal_path))+"\n"
    +"PAIRED_TERMINAL_SHA256="+shlex.quote(str(terminal_sha))+"\n"
    +"PAIRED_SELECTED_ROOT="+shlex.quote(selected_root)+"\n"
    +"PAIRED_SELECTED_TASK="+shlex.quote(selected_task)+"\n"
    +"PAIRED_SELECTED_CONTEXT="+shlex.quote(selected_context)+"\n",
    encoding="utf-8",
)

result={
    "contract":"r46-r13-r2-r9-paired-workplan-wave-terminal-prep-v1",
    "official_inventory_function":inventory_function,
    "official_inventory_function_string_literals":inventory_string_literals,
    "source_search_workplan":str(source_workplan_path),
    "source_search_workplan_root_ids":ids(workplan,"root_id"),
    "paired_workplan":str(workplan_path),
    "paired_workplan_sha256":str(workplan_sha),
    "paired_workplan_root_ids":ids(one_workplan,"root_id"),
    "paired_workplan_task_ids":ids(one_workplan,"task_id"),
    "paired_workplan_context_ids":ids(one_workplan,"context_id"),
    "workplan_changed_fields":sorted(set(workplan_changed)),
    "root_record_list_projection":selected_root_record_lists,
    "paired_wave":str(wave_path),
    "paired_wave_sha256":str(wave_sha),
    "paired_terminal":str(terminal_path),
    "paired_terminal_sha256":str(terminal_sha),
    "terminal_source_search_run_sha256_before":old_source_search_run_sha,
    "terminal_source_search_run_sha256_after":paired_terminal["source_search_run_sha256"],
    "selected_root_id":selected_root,
    "selected_task_id":selected_task,
    "selected_context_id":selected_context,
    "selected_snapshot_sha256":selected_snapshot,
    "provenance_checks":provenance_checks,
    "all_provenance_checks_pass":all(provenance_checks.values()),
    "workplan_root_record_roots":sorted(root_record_roots),
    "wave_root_ids":sorted(wave_root_ids),
    "persistent_write_requested":False,
    "diagnostic_only":True,
    "env_file":str(env_path),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "PAIRED_TRIPLE_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# Official persistent entrypoint, still WITHOUT --write.
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$PAIRED_WAVE" \
  --search-workplan "$PAIRED_WORKPLAN" \
  --terminal-evaluations "$PAIRED_TERMINAL" \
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
  >"$RUN_STDOUT" 2>"$RUN_STDERR"
ENTRY_RC=$?
set -e

# Production cache manifest after no-write official preflight.
"$PYTHON" - "$PROJECT" "$OUT/cache_manifest.after.json" <<'PY'
import hashlib,json,pathlib,sys
P=pathlib.Path(sys.argv[1]).resolve()
out=pathlib.Path(sys.argv[2]).resolve()
roots=[
    P/"cache/interleaved_mcts_tree_snapshots",
    P/"cache/interleaved_native_terminal_backup_commits",
]
rows=[]
for root in roots:
    if not root.exists():
        continue
    for path in sorted(root.glob("*.json")):
        rows.append({
            "path":str(path.relative_to(P)),
            "sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
            "size":path.stat().st_size,
        })
out.write_text(json.dumps(rows,indent=2,sort_keys=True)+"\n")
PY

"$PYTHON" - \
  "$PREP" "$RUN_STDOUT" "$RUN_STDERR" \
  "$OUT/cache_manifest.before.json" "$OUT/cache_manifest.after.json" \
  "$ENTRY_RC" \
  >"$RESULT" <<'PY'
from __future__ import annotations
import json,pathlib,sys

prep=json.load(open(sys.argv[1]))
stdout=pathlib.Path(sys.argv[2]).read_text(encoding="utf-8",errors="ignore")
stderr=pathlib.Path(sys.argv[3]).read_text(encoding="utf-8",errors="ignore")
before=json.load(open(sys.argv[4]))
after=json.load(open(sys.argv[5]))
rc=int(sys.argv[6])

parsed=None
for line in reversed([x.strip() for x in stdout.splitlines() if x.strip()]):
    try:
        value=json.loads(line)
    except Exception:
        continue
    if isinstance(value,dict):
        parsed=value
        break

cache_unchanged=(before==after)
output_snapshots=parsed.get("output_tree_snapshots",[]) if isinstance(parsed,dict) else []
output_paths_null=all(
    isinstance(row,dict) and row.get("cache_path") is None
    for row in output_snapshots
)

ready=(
    rc==0
    and isinstance(parsed,dict)
    and parsed.get("status")=="PASS"
    and int(parsed.get("root_count",-1))==1
    and int(parsed.get("terminal_event_count",-1))==1
    and int(parsed.get("continuous_reward_event_count",-1))==1
    and int(parsed.get("negative_hard_gate_event_count",-1))==0
    and parsed.get("exactly_once_backup_status")=="COMPLETE"
    and parsed.get("duplicate_retry_rejected") is True
    and parsed.get("same_run_q_visit_update_status")=="COMPLETE"
    and parsed.get("next_wave_status")=="READY"
    and parsed.get("cache_path") is None
    and output_paths_null
    and cache_unchanged
    and prep.get("all_provenance_checks_pass") is True
    and prep.get("workplan_root_record_roots")==[prep.get("selected_root_id")]
    and prep.get("wave_root_ids")==[prep.get("selected_root_id")]
)

result={
    "contract":"r46-r13-r2-r9-paired-triple-official-no-write-preflight-v1",
    "entrypoint_rc":rc,
    "entrypoint_result":parsed,
    "stdout_tail":"\n".join(stdout.splitlines()[-160:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-220:]),
    "paired_workplan":prep["paired_workplan"],
    "paired_workplan_sha256":prep["paired_workplan_sha256"],
    "paired_wave":prep["paired_wave"],
    "paired_wave_sha256":prep["paired_wave_sha256"],
    "paired_terminal":prep["paired_terminal"],
    "paired_terminal_sha256":prep["paired_terminal_sha256"],
    "selected_root_id":prep["selected_root_id"],
    "selected_task_id":prep["selected_task_id"],
    "selected_context_id":prep["selected_context_id"],
    "workplan_root_record_roots":prep["workplan_root_record_roots"],
    "wave_root_ids":prep["wave_root_ids"],
    "all_provenance_checks_pass":prep["all_provenance_checks_pass"],
    "production_cache_manifest_unchanged":cache_unchanged,
    "all_output_snapshot_cache_paths_null":output_paths_null,
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "paired_triple_preflight_ready":ready,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["paired_triple_preflight_ready"])).lower())' \
    "$RESULT"
)"
STATUS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("status"))' \
    "$RESULT"
)"
REASON="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("reason") or r.get("error"))' \
    "$RESULT"
)"
ROOT_COUNT="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("root_count"))' \
    "$RESULT"
)"
EVENT_COUNT="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("terminal_event_count"))' \
    "$RESULT"
)"
DUPLICATE="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(str(r.get("duplicate_retry_rejected")).lower())' \
    "$RESULT"
)"
CACHE_UNCHANGED="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["production_cache_manifest_unchanged"])).lower())' \
    "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R2_R9_PAIRED_ONE_ROOT_WORKPLAN_WAVE_TERMINAL_OFFICIAL_NO_WRITE_PREFLIGHT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R2_R9_PAIRED_ONE_ROOT_WORKPLAN_WAVE_TERMINAL_OFFICIAL_NO_WRITE_PREFLIGHT_FAILED"
  fi

  echo "SOURCE_MODIFIED=false"
  echo "PRODUCTION_CACHE_MODIFIED=false"
  echo "PRODUCTION_TREE_SNAPSHOT_MODIFIED=false"
  echo "PRODUCTION_COMMIT_RECEIPT_MODIFIED=false"
  echo "PERSISTENT_WRITE_REQUESTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"
  echo "GPU_USED=false"

  echo "PAIRED_ONE_ROOT_WORKPLAN_MATERIALIZED=true"
  echo "PAIRED_ONE_ROOT_WAVE_MATERIALIZED=true"
  echo "PAIRED_SINGLE_EVENT_TERMINAL_MATERIALIZED=true"
  echo "PAIRED_TRIPLE_SCOPE=DIAGNOSTIC_OUTPUT_ONLY"

  echo "PAIRED_WORKPLAN_SHA256=$PAIRED_WORKPLAN_SHA256"
  echo "PAIRED_WAVE_SHA256=$PAIRED_WAVE_SHA256"
  echo "PAIRED_TERMINAL_SHA256=$PAIRED_TERMINAL_SHA256"
  echo "SELECTED_ROOT_ID=$PAIRED_SELECTED_ROOT"
  echo "SELECTED_TASK_ID=$PAIRED_SELECTED_TASK"
  echo "SELECTED_CONTEXT_ID=$PAIRED_SELECTED_CONTEXT"
  echo "WORKPLAN_WAVE_TERMINAL_PROVENANCE_CHAIN_REBUILT=true"

  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_CALLED=true"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_WRITE_FLAG=false"
  echo "OFFICIAL_ENTRYPOINT_STATUS=$STATUS"
  echo "OFFICIAL_ENTRYPOINT_REASON=$REASON"
  echo "OFFICIAL_ENTRYPOINT_ROOT_COUNT=$ROOT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_TERMINAL_EVENT_COUNT=$EVENT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_DUPLICATE_RETRY_REJECTED=$DUPLICATE"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"

  if [ "$READY" = "true" ]; then
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_R3_EXECUTE_ONE_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_COMMIT_WITH_PAIRED_WORKPLAN_WAVE_TERMINAL_AND_POST_WRITE_AUDIT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R9_STATUS=PASS"
  else
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R10_AUDIT_PAIRED_TRIPLE_OFFICIAL_NO_WRITE_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R9_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
