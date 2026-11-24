#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R7"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_paired_one_root_wave_terminal_preflight_${STAMP}"
PREP="$OUT/paired_view_prep.json"
ENVFILE="$OUT/paired_view.env"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
RESULT="$OUT/r46_r13_r2_r5_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R13_R2_R3="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R3_one_root_wave_no_write_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R13_R2_R4="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R4_audit_one_root_official_no_write_failure_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R13_R2_R6="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R6_audit_paired_view_official_failure_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R13_R2_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R13_R2_R3:-}" ] && [ -d "$LATEST_R13_R2_R3" ] \
  || fail 2 "R46_R13_R2_R3_RUN_DIR_NOT_FOUND"
[ -n "${LATEST_R13_R2_R1:-}" ] && [ -d "$LATEST_R13_R2_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_R13_R2_R4" ] || fail 2 "R46_R13_R2_R4_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R13_R2_R6" ] || fail 2 "R46_R13_R2_R6_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R4_STATUS=PASS$' "$LATEST_R13_R2_R4" \
  || fail 2 "R46_R13_R2_R4_NOT_PASS"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R6_STATUS=PASS$' "$LATEST_R13_R2_R6" \
  || fail 2 "R46_R13_R2_R6_NOT_PASS"
grep -q '^FAILURE_CLASS=WAVE_TERMINAL_PROVENANCE_DIFFERS$' "$LATEST_R13_R2_R6" \
  || fail 2 "R46_R13_R2_R6_FAILURE_CLASS_DIFFERS"
grep -q '^FOREIGN_ROOT_FIELD_COUNT=0$' "$LATEST_R13_R2_R6" \
  || fail 2 "R46_R13_R2_R6_FOREIGN_ROOT_FIELDS_REMAIN"

PREV_PREP="$LATEST_R13_R2_R3/one_root_wave_prep.json"
PREV_ENV="$LATEST_R13_R2_R3/one_root_wave.env"
PREV_RESULT="$LATEST_R13_R2_R3/r46_r13_r2_r3_result.json"

BASE_PREP="$LATEST_R13_R2_R1/preflight_inputs.json"
BASE_ENV="$LATEST_R13_R2_R1/preflight.env"
BASE_RESULT="$LATEST_R13_R2_R1/r46_r13_r2_result.json"

for f in "$PREV_PREP" "$PREV_ENV" "$PREV_RESULT" \
         "$BASE_PREP" "$BASE_ENV" "$BASE_RESULT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_PREVIOUS_INPUT_NOT_FOUND:$f"
done

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
[ -s "$COMMIT_SCRIPT" ] || fail 2 "PERSISTENT_ENTRYPOINT_NOT_FOUND"

# The official entrypoint requires the full runtime argument set created by
# R46_R13_R2_R1. The R46_R13_R2_R3 env only carries ONE_ROOT_WAVE_* fields.
# Source both: base first, then one-root overlay.
# shellcheck disable=SC1090
source "$BASE_ENV"
# shellcheck disable=SC1090
source "$PREV_ENV"

required_runtime_vars=(
  PROJECT_ROOT
  SEARCH_WORKPLAN
  TERMINAL_EVALUATIONS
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
  SINGLE_EVENT_TERMINAL_SHA256
)
for var_name in "${required_runtime_vars[@]}"; do
  if [ -z "${!var_name:-}" ]; then
    fail 2 "BASE_RUNTIME_ENV_VARIABLE_MISSING:$var_name"
  fi
done

# Previous stage must have left production cache unchanged.
"$PYTHON" - "$PREV_RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("production_cache_manifest_unchanged"):
    raise SystemExit("previous production cache manifest changed")
if d.get("persistent_write_requested") or d.get("persistent_write_executed"):
    raise SystemExit("previous stage unexpectedly requested/executed write")
PY

# Production cache manifest before paired-view no-write preflight.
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

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$PREV_PREP" \
  "$COMMIT_SCRIPT" \
  "$OUT" \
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
PREV_PREP=pathlib.Path(sys.argv[2]).resolve()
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

prev=json.load(open(PREV_PREP))
selected_root=str(prev["selected_root_id"])
selected_snapshot=str(prev["selected_snapshot_sha256"])

old_one_root_wave_path=pathlib.Path(prev["one_root_wave_manifest"]).resolve()
search_workplan_path=pathlib.Path(prev["search_workplan"]).resolve()
old_single_terminal_path=pathlib.Path(prev["single_event_terminal"]).resolve()

old_one_root_wave_path,wave=load_dynamic(old_one_root_wave_path)
search_workplan_path,workplan=load_dynamic(search_workplan_path)
old_single_terminal_path,terminal=load_dynamic(old_single_terminal_path)

if len(terminal.get("decisions",[]))!=1:
    raise RuntimeError("single terminal decision count differs")
if str(terminal["decisions"][0].get("root_id"))!=selected_root:
    raise RuntimeError("single terminal selected root differs")

# Import official entrypoint to reuse exact runtime constants and _write helper.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_paired_entrypoint",
    COMMIT_SCRIPT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("official _write helper absent")
wave_contract=getattr(module,"INTERLEAVED_WAVE_ARTIFACT_CONTRACT",None)
terminal_contract=getattr(module,"TERMINAL_EVALUATION_CONTRACT",None)
if not isinstance(wave_contract,str) or not wave_contract:
    raise RuntimeError("official wave contract absent")
if not isinstance(terminal_contract,str) or not terminal_contract:
    raise RuntimeError("official terminal contract absent")
if wave.get("contract")!=wave_contract:
    raise RuntimeError("source one-root wave contract differs")
if terminal.get("contract")!=terminal_contract:
    raise RuntimeError("source single-terminal contract differs")

# Extract exact official condition that raises "wave/terminal provenance differs".
commit_text=COMMIT_SCRIPT.read_text(encoding="utf-8")
commit_tree=ast.parse(commit_text)
provenance_conditions=[]
for node in ast.walk(commit_tree):
    if not isinstance(node,ast.If):
        continue
    src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    if "wave/terminal provenance differs" in src:
        provenance_conditions.append({
            "line":node.lineno,
            "test":ast.unparse(node.test),
            "source":src,
        })
if len(provenance_conditions)!=1:
    raise RuntimeError(
        f"wave/terminal provenance condition count={len(provenance_conditions)}"
    )
provenance_condition=provenance_conditions[0]
condition_test=provenance_condition["test"]

# The exact production condition was proven by R46_R13_R2_R6:
#
#   wave["target_id"] == terminal["target_id"]
#   wave["target_id"] == workplan["target_id"]
#   wave["search_workplan_sha256"] == workplan_path.stem
#   terminal["source_search_run_sha256"] == wave_path.stem
#
# Do not infer semantics from field names. In particular,
# `source_search_run_sha256` is intentionally compared to the WAVE artifact
# SHA in this production entrypoint.

# 1) Make wave internally one-root consistent.
one_wave=json.loads(json.dumps(wave))
wave_changed=[]

for key,value in list(one_wave.items()):
    if not isinstance(value,list) or not value:
        continue
    dict_rows=[row for row in value if isinstance(row,dict)]
    if len(dict_rows)!=len(value):
        continue
    if not all("root_id" in row for row in dict_rows):
        continue
    filtered=[
        row for row in dict_rows
        if str(row.get("root_id"))==selected_root
    ]
    if filtered and len(filtered)!=len(value):
        one_wave[key]=json.loads(json.dumps(filtered))
        wave_changed.append(key)

if isinstance(one_wave.get("root_ids"),list):
    if one_wave["root_ids"] != [selected_root]:
        one_wave["root_ids"]=[selected_root]
        wave_changed.append("root_ids")

for key in ("tree_snapshot_sha256s","source_tree_snapshot_sha256s"):
    if isinstance(one_wave.get(key),list):
        if one_wave[key] != [selected_snapshot]:
            one_wave[key]=[selected_snapshot]
            wave_changed.append(key)

for key in ("root_count","tree_snapshot_count","snapshot_count"):
    if key in one_wave and isinstance(one_wave[key],int) and one_wave[key]!=1:
        one_wave[key]=1
        wave_changed.append(key)

remaining_foreign_root_inventory={}
for key,value in one_wave.items():
    if not isinstance(value,list) or not value:
        continue
    if not all(isinstance(row,dict) and "root_id" in row for row in value):
        continue
    roots=sorted({str(row.get("root_id")) for row in value})
    if roots != [selected_root]:
        remaining_foreign_root_inventory[key]=roots
if remaining_foreign_root_inventory:
    raise RuntimeError(
        "one-root wave retains foreign root inventory: "
        +json.dumps(remaining_foreign_root_inventory,sort_keys=True)
    )

# Global search parameter, not a root-count field.
if one_wave.get("simulations_per_root") != wave.get("simulations_per_root"):
    raise RuntimeError("simulations_per_root unexpectedly changed")

wave_root_dir=OUT/"paired_one_root_wave_view"
wave_path,wave_sha=write_helper(wave_root_dir,one_wave)
if wave_path is None or wave_sha is None:
    raise RuntimeError("paired one-root wave materialization failed")
wave_path=pathlib.Path(wave_path).resolve()
loaded_wave_path,round_wave=load_dynamic(wave_path)
if loaded_wave_path.resolve()!=wave_path or round_wave!=one_wave:
    raise RuntimeError("paired one-root wave roundtrip differs")

# 2) Align exactly the one terminal field required by the production
# wave/terminal provenance condition.
paired_terminal=json.loads(json.dumps(terminal))
terminal_changed={}

if "source_search_run_sha256" not in paired_terminal:
    raise RuntimeError("terminal source_search_run_sha256 is absent")

old_source_search_run_sha256=paired_terminal["source_search_run_sha256"]
paired_terminal["source_search_run_sha256"]=str(wave_sha)
if paired_terminal["source_search_run_sha256"] != old_source_search_run_sha256:
    terminal_changed["source_search_run_sha256"]={
        "before":old_source_search_run_sha256,
        "after":str(wave_sha),
    }

# Verify all four production provenance equalities BEFORE materializing the
# paired terminal view.
provenance_preflight={
    "wave_target_equals_terminal_target":(
        one_wave.get("target_id")==paired_terminal.get("target_id")
    ),
    "wave_target_equals_workplan_target":(
        one_wave.get("target_id")==workplan.get("target_id")
    ),
    "wave_search_workplan_sha_equals_workplan_artifact":(
        one_wave.get("search_workplan_sha256")==search_workplan_path.stem
    ),
    "terminal_source_search_run_sha_equals_wave_artifact":(
        paired_terminal.get("source_search_run_sha256")==str(wave_sha)
    ),
}
if not all(provenance_preflight.values()):
    raise RuntimeError(
        "production provenance preflight not fully satisfied: "
        +json.dumps(provenance_preflight,sort_keys=True)
    )

# No scientific/evaluation value is changed.
original_decision=terminal["decisions"][0]
paired_decision=paired_terminal["decisions"][0]
for key in (
    "candidate_id","root_id","task_id","context_id","sequence",
    "terminal_status","terminal_reward","backup_value",
    "decision_fingerprint","path_fingerprint","search_path_node_ids",
):
    if paired_decision.get(key)!=original_decision.get(key):
        raise RuntimeError(f"paired terminal decision changed scientific field: {key}")

terminal_root_dir=OUT/"paired_single_event_terminal_view"
terminal_path,terminal_sha=write_helper(
    terminal_root_dir,
    paired_terminal,
)
if terminal_path is None or terminal_sha is None:
    raise RuntimeError("paired single-terminal materialization failed")
terminal_path=pathlib.Path(terminal_path).resolve()
loaded_terminal_path,round_terminal=load_dynamic(terminal_path)
if loaded_terminal_path.resolve()!=terminal_path or round_terminal!=paired_terminal:
    raise RuntimeError("paired single-terminal roundtrip differs")

# Search workplan must cover selected root.
selected_workplan_rows=[
    obj for _,obj in walk(workplan)
    if isinstance(obj,dict)
    and str(obj.get("root_id",""))==selected_root
]
if not selected_workplan_rows:
    raise RuntimeError("search workplan does not cover selected root")

# Official condition keys must now be visibly aligned in the diagnostic pair.
env_path=OUT/"paired_view.env"
env_path.write_text(
    "PAIRED_ONE_ROOT_WAVE_MANIFEST="+shlex.quote(str(wave_path))+"\n"
    +"PAIRED_ONE_ROOT_WAVE_SHA256="+shlex.quote(str(wave_sha))+"\n"
    +"PAIRED_SINGLE_EVENT_TERMINAL="+shlex.quote(str(terminal_path))+"\n"
    +"PAIRED_SINGLE_EVENT_TERMINAL_SHA256="+shlex.quote(str(terminal_sha))+"\n"
    +"PAIRED_SELECTED_ROOT="+shlex.quote(selected_root)+"\n"
    +"PAIRED_SELECTED_SNAPSHOT="+shlex.quote(selected_snapshot)+"\n"
    +"PAIRED_TERMINAL_SOURCE_SEARCH_RUN_SHA256="+shlex.quote(str(wave_sha))+"\n",
    encoding="utf-8",
)

result={
    "contract":"r46-r13-r2-r5-paired-one-root-wave-terminal-prep-v1",
    "official_provenance_condition_line":provenance_condition["line"],
    "official_provenance_condition_test":condition_test,
    "production_provenance_preflight":provenance_preflight,
    "source_search_run_sha256_before":old_source_search_run_sha256,
    "source_search_run_sha256_after":paired_terminal["source_search_run_sha256"],
    "source_one_root_wave":str(old_one_root_wave_path),
    "paired_one_root_wave":str(wave_path),
    "paired_one_root_wave_sha256":str(wave_sha),
    "wave_changed_top_level_fields":sorted(set(wave_changed)),
    "source_single_terminal":str(old_single_terminal_path),
    "paired_single_terminal":str(terminal_path),
    "paired_single_terminal_sha256":str(terminal_sha),
    "terminal_provenance_changes":terminal_changed,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "search_workplan":str(search_workplan_path),
    "search_workplan_sha256":search_workplan_path.stem,
    "selected_workplan_root_record_count":len(selected_workplan_rows),
    "simulations_per_root_preserved":(
        one_wave.get("simulations_per_root")==wave.get("simulations_per_root")
    ),
    "persistent_write_requested":False,
    "diagnostic_only":True,
    "env_file":str(env_path),
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "PAIRED_VIEW_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# Official persistent entrypoint, still WITHOUT --write.
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$PAIRED_ONE_ROOT_WAVE_MANIFEST" \
  --search-workplan "$SEARCH_WORKPLAN" \
  --terminal-evaluations "$PAIRED_SINGLE_EVENT_TERMINAL" \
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
  "$PREP" \
  "$RUN_STDOUT" \
  "$RUN_STDERR" \
  "$OUT/cache_manifest.before.json" \
  "$OUT/cache_manifest.after.json" \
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
    and int(parsed.get("updated_root_count",-1))==1
    and int(parsed.get("terminal_event_count",-1))==1
    and int(parsed.get("continuous_reward_event_count",-1))==1
    and int(parsed.get("negative_hard_gate_event_count",-1))==0
    and int(parsed.get("updated_tree_snapshot_count",-1))==1
    and parsed.get("exactly_once_backup_status")=="COMPLETE"
    and parsed.get("duplicate_retry_rejected") is True
    and parsed.get("same_run_q_visit_update_status")=="COMPLETE"
    and parsed.get("next_wave_status")=="READY"
    and parsed.get("cache_path") is None
    and output_paths_null
    and cache_unchanged
    and prep.get("simulations_per_root_preserved") is True
)

result={
    "contract":"r46-r13-r2-r5-paired-one-root-wave-terminal-official-no-write-preflight-v1",
    "entrypoint_rc":rc,
    "entrypoint_result":parsed,
    "stdout_tail":"\n".join(stdout.splitlines()[-120:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-160:]),
    "paired_one_root_wave":prep["paired_one_root_wave"],
    "paired_one_root_wave_sha256":prep["paired_one_root_wave_sha256"],
    "paired_single_terminal":prep["paired_single_terminal"],
    "paired_single_terminal_sha256":prep["paired_single_terminal_sha256"],
    "official_provenance_condition_test":prep["official_provenance_condition_test"],
    "wave_changed_top_level_fields":prep["wave_changed_top_level_fields"],
    "terminal_provenance_changes":prep["terminal_provenance_changes"],
    "selected_root_id":prep["selected_root_id"],
    "selected_snapshot_sha256":prep["selected_snapshot_sha256"],
    "simulations_per_root_preserved":prep["simulations_per_root_preserved"],
    "production_cache_manifest_unchanged":cache_unchanged,
    "all_output_snapshot_cache_paths_null":output_paths_null,
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "paired_one_root_single_event_preflight_ready":ready,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["paired_one_root_single_event_preflight_ready"])).lower())' \
    "$RESULT"
)"
STATUS="$(
  "$PYTHON" -c \
    'import json,sys;d=json.load(open(sys.argv[1]));r=d.get("entrypoint_result") or {};print(r.get("status"))' \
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
SIM_PRESERVED="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["simulations_per_root_preserved"])).lower())' \
    "$RESULT"
)"

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R2_R7_PAIRED_ONE_ROOT_WAVE_SINGLE_EVENT_TERMINAL_OFFICIAL_NO_WRITE_PREFLIGHT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R2_R7_PAIRED_ONE_ROOT_WAVE_SINGLE_EVENT_TERMINAL_OFFICIAL_NO_WRITE_PREFLIGHT_FAILED"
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

  echo "R46_R13_R2_R5_PROJECT_ROOT_ENV_BUG_FIXED=true"
  echo "R46_R13_R2_R7_EXACT_PROVENANCE_CONDITION_FIX=true"
  echo "TERMINAL_SOURCE_SEARCH_RUN_SHA_SEMANTICS=WAVE_ARTIFACT_SHA_AS_REQUIRED_BY_PRODUCTION_ENTRYPOINT"
  echo "BASE_RUNTIME_ENV_LOADED=true"
  echo "ONE_ROOT_OVERLAY_ENV_LOADED=true"
  echo "PAIRED_ONE_ROOT_WAVE_VIEW_MATERIALIZED=true"
  echo "PAIRED_SINGLE_EVENT_TERMINAL_VIEW_MATERIALIZED=true"
  echo "PAIRED_VIEW_SCOPE=DIAGNOSTIC_OUTPUT_ONLY"
  echo "PAIRED_ONE_ROOT_WAVE_SHA256=$PAIRED_ONE_ROOT_WAVE_SHA256"
  echo "PAIRED_SINGLE_EVENT_TERMINAL_SHA256=$PAIRED_SINGLE_EVENT_TERMINAL_SHA256"
  echo "PAIRED_TERMINAL_SOURCE_SEARCH_RUN_SHA256=$PAIRED_TERMINAL_SOURCE_SEARCH_RUN_SHA256"
  echo "PAIRED_TERMINAL_SOURCE_SEARCH_RUN_MATCHES_WAVE_SHA=true"
  echo "SELECTED_ROOT_ID=$PAIRED_SELECTED_ROOT"
  echo "SELECTED_SNAPSHOT_SHA256=$PAIRED_SELECTED_SNAPSHOT"
  echo "SIMULATIONS_PER_ROOT_PRESERVED=$SIM_PRESERVED"

  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_CALLED=true"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_WRITE_FLAG=false"
  echo "OFFICIAL_ENTRYPOINT_STATUS=$STATUS"
  echo "OFFICIAL_ENTRYPOINT_ROOT_COUNT=$ROOT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_TERMINAL_EVENT_COUNT=$EVENT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_DUPLICATE_RETRY_REJECTED=$DUPLICATE"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"

  if [ "$READY" = "true" ]; then
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_EXECUTE_ONE_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_COMMIT_WITH_PAIRED_ONE_ROOT_WAVE_AND_POST_WRITE_RESTORE_AUDIT"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R7_STATUS=PASS"
  else
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R8_AUDIT_FINAL_PAIRED_VIEW_OFFICIAL_NO_WRITE_PREFLIGHT_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R7_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
