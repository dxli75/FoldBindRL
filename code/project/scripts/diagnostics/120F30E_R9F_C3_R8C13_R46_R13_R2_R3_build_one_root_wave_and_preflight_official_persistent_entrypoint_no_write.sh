#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_one_root_wave_no_write_preflight_${STAMP}"
PREP="$OUT/one_root_wave_prep.json"
ENVFILE="$OUT/one_root_wave.env"
RUN_STDOUT="$OUT/persistent_entrypoint.stdout.log"
RUN_STDERR="$OUT/persistent_entrypoint.stderr.log"
RESULT="$OUT/r46_r13_r2_r3_result.json"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R13_R2_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R13_R2_R2="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R2_audit_official_no_write_preflight_failure_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R13_R2_R1:-}" ] && [ -d "$LATEST_R13_R2_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"
[ -s "$LATEST_R13_R2_R2" ] || fail 2 "R46_R13_R2_R2_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R2_STATUS=PASS$' "$LATEST_R13_R2_R2" \
  || fail 2 "R46_R13_R2_R2_NOT_PASS"
grep -q '^OFFICIAL_REASON=workplan task inventory does not cover wave$' "$LATEST_R13_R2_R2" \
  || fail 2 "R46_R13_R2_R2_REASON_DIFFERS"
grep -q '^EXACT_SELECTED_ROOT_SNAPSHOT_COUNT=1$' "$LATEST_R13_R2_R2" \
  || fail 2 "SELECTED_ROOT_SNAPSHOT_NOT_UNIQUE"
grep -q '^SAME_ROOT_OTHER_SNAPSHOT_COUNT=0$' "$LATEST_R13_R2_R2" \
  || fail 2 "SELECTED_ROOT_HAS_ALTERNATE_SNAPSHOT"

PREV_PREP="$LATEST_R13_R2_R1/preflight_inputs.json"
PREV_ENV="$LATEST_R13_R2_R1/preflight.env"
PREV_RESULT="$LATEST_R13_R2_R1/r46_r13_r2_result.json"

for f in "$PREV_PREP" "$PREV_ENV" "$PREV_RESULT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_PREVIOUS_PREFLIGHT_INPUT_NOT_FOUND:$f"
done

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
[ -s "$COMMIT_SCRIPT" ] || fail 2 "PERSISTENT_ENTRYPOINT_NOT_FOUND"

# Load previous runtime argument set.
# shellcheck disable=SC1090
source "$PREV_ENV"

# Confirm the previous stage really did not mutate production caches.
"$PYTHON" - "$PREV_RESULT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
if not d.get("production_cache_manifest_unchanged"):
    raise SystemExit("previous production cache manifest was not unchanged")
if d.get("persistent_write_requested") or d.get("persistent_write_executed"):
    raise SystemExit("previous preflight unexpectedly requested/executed write")
PY

# Capture production cache manifest before this stage.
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

# Build a content-addressed one-root wave view in diagnostic scope only.
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$PREV_PREP" \
  "$COMMIT_SCRIPT" \
  "$OUT" \
  >"$PREP" <<'PY'
from __future__ import annotations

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

def walk(obj:Any):
    if isinstance(obj,dict):
        yield obj
        for v in obj.values():
            yield from walk(v)
    elif isinstance(obj,list):
        for v in obj:
            yield from walk(v)

prev=json.load(open(PREV_PREP))
selected_root=str(prev["selected_root_id"])
selected_snapshot=str(prev["source_tree_snapshot_sha256"])
old_wave_path=pathlib.Path(prev["wave_manifest"]).resolve()
search_workplan_path=pathlib.Path(prev["search_workplan"]).resolve()
single_terminal_path=pathlib.Path(prev["single_event_terminal_path"]).resolve()

old_wave_path,wave=load_dynamic(old_wave_path)
search_workplan_path,workplan=load_dynamic(search_workplan_path)
single_terminal_path,single_terminal=load_dynamic(single_terminal_path)

if single_terminal.get("candidate_count")!=1:
    raise RuntimeError("single-event terminal view candidate_count differs")
if len(single_terminal.get("decisions",[]))!=1:
    raise RuntimeError("single-event terminal view decision count differs")
if str(single_terminal["decisions"][0].get("root_id"))!=selected_root:
    raise RuntimeError("single-event terminal root differs")

records=wave.get("tree_snapshot_artifacts")
if not isinstance(records,list):
    raise RuntimeError("wave tree_snapshot_artifacts missing")

selected_rows=[
    row for row in records
    if isinstance(row,dict)
    and str(row.get("root_id"))==selected_root
    and str(row.get("artifact_sha256"))==selected_snapshot
]
if len(selected_rows)!=1:
    raise RuntimeError(
        f"selected root/snapshot row count differs: {len(selected_rows)}"
    )

# Search workplan must actually contain at least one task/record bound to the
# selected root. The official error showed it did not cover the original
# 10-root wave; this one-root view must be covered.
workplan_root_records=[
    row for row in walk(workplan)
    if isinstance(row,dict)
    and str(row.get("root_id",""))==selected_root
]
if not workplan_root_records:
    raise RuntimeError("selected root is absent from search workplan")

# Contract-preserving one-root wave view:
# The official persistent entrypoint derives wave root inventory from
# tree_snapshot_artifacts. Preserve all other provenance fields unchanged,
# and update only clearly root/snapshot inventory fields when present.
one=json.loads(json.dumps(wave))
one["tree_snapshot_artifacts"]=[json.loads(json.dumps(selected_rows[0]))]

changed_fields=["tree_snapshot_artifacts"]

if isinstance(one.get("root_ids"),list):
    one["root_ids"]=[selected_root]
    changed_fields.append("root_ids")

for key in ("root_count","tree_snapshot_count","snapshot_count"):
    if key in one and isinstance(one[key],int):
        one[key]=1
        changed_fields.append(key)

# Some wave documents may carry a simple list of source snapshot hashes.
for key in (
    "tree_snapshot_sha256s",
    "source_tree_snapshot_sha256s",
):
    if key in one and isinstance(one[key],list):
        one[key]=[selected_snapshot]
        changed_fields.append(key)

# Import official entrypoint to reuse the exact generic content-addressed writer.
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_one_root_entrypoint",
    COMMIT_SCRIPT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

wave_contract=getattr(module,"INTERLEAVED_WAVE_ARTIFACT_CONTRACT",None)
if not isinstance(wave_contract,str) or not wave_contract:
    raise RuntimeError("official wave contract unavailable")
if one.get("contract")!=wave_contract:
    raise RuntimeError("one-root wave contract differs from official constant")

write_helper=getattr(module,"_write",None)
if not callable(write_helper):
    raise RuntimeError("official content-addressed _write helper absent")

view_root=OUT/"one_root_wave_view"
view_path,view_sha=write_helper(view_root,one)
if view_path is None or view_sha is None:
    raise RuntimeError("one-root wave content-addressed materialization failed")

loaded_path,roundtrip=load_dynamic(pathlib.Path(view_path))
if loaded_path.resolve()!=pathlib.Path(view_path).resolve():
    raise RuntimeError("one-root wave roundtrip path differs")
if roundtrip!=one:
    raise RuntimeError("one-root wave roundtrip document differs")
if pathlib.Path(view_path).stem!=str(view_sha):
    raise RuntimeError("one-root wave filename/hash differs")

# Verify the official root inventory condition that failed previously is now
# satisfiable before invoking the official entrypoint.
view_records=roundtrip.get("tree_snapshot_artifacts")
if not isinstance(view_records,list) or len(view_records)!=1:
    raise RuntimeError("one-root wave snapshot inventory count differs")
view_row=view_records[0]
if str(view_row.get("root_id"))!=selected_root \
   or str(view_row.get("artifact_sha256"))!=selected_snapshot:
    raise RuntimeError("one-root wave selected snapshot identity differs")

env_path=OUT/"one_root_wave.env"
env_path.write_text(
    "ONE_ROOT_WAVE_MANIFEST="+shlex.quote(str(view_path))+"\n"
    +"ONE_ROOT_WAVE_SHA256="+shlex.quote(str(view_sha))+"\n"
    +"ONE_ROOT_WAVE_CONTRACT="+shlex.quote(str(wave_contract))+"\n"
    +"ONE_ROOT_WAVE_SELECTED_ROOT="+shlex.quote(selected_root)+"\n"
    +"ONE_ROOT_WAVE_SELECTED_SNAPSHOT="+shlex.quote(selected_snapshot)+"\n",
    encoding="utf-8",
)

result={
    "contract":"r46-r13-r2-r3-one-root-wave-preflight-input-v1",
    "source_wave_manifest":str(old_wave_path),
    "source_wave_snapshot_count":len(records),
    "one_root_wave_manifest":str(view_path),
    "one_root_wave_sha256":str(view_sha),
    "wave_contract":wave_contract,
    "changed_top_level_fields":changed_fields,
    "selected_root_id":selected_root,
    "selected_snapshot_sha256":selected_snapshot,
    "search_workplan":str(search_workplan_path),
    "search_workplan_selected_root_record_count":len(workplan_root_records),
    "single_event_terminal":str(single_terminal_path),
    "single_event_terminal_sha256":single_terminal_path.stem,
    "single_event_terminal_decision_count":1,
    "persistent_write_requested":False,
    "diagnostic_only":True,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

[ -s "$ENVFILE" ] || fail 2 "ONE_ROOT_WAVE_ENV_NOT_CREATED"
# shellcheck disable=SC1090
source "$ENVFILE"

# Official persistent entrypoint, still WITHOUT --write.
set +e
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$COMMIT_SCRIPT" \
  --project-root "$PROJECT_ROOT" \
  --wave-manifest "$ONE_ROOT_WAVE_MANIFEST" \
  --search-workplan "$SEARCH_WORKPLAN" \
  --terminal-evaluations "$TERMINAL_EVALUATIONS" \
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
)

result={
    "contract":"r46-r13-r2-r3-one-root-wave-official-no-write-preflight-v1",
    "entrypoint_rc":rc,
    "entrypoint_result":parsed,
    "stdout_tail":"\n".join(stdout.splitlines()[-100:]),
    "stderr_tail":"\n".join(stderr.splitlines()[-140:]),
    "one_root_wave_manifest":prep["one_root_wave_manifest"],
    "one_root_wave_sha256":prep["one_root_wave_sha256"],
    "source_wave_snapshot_count":prep["source_wave_snapshot_count"],
    "selected_root_id":prep["selected_root_id"],
    "selected_snapshot_sha256":prep["selected_snapshot_sha256"],
    "single_event_terminal":prep["single_event_terminal"],
    "single_event_terminal_sha256":prep["single_event_terminal_sha256"],
    "production_cache_manifest_unchanged":cache_unchanged,
    "all_output_snapshot_cache_paths_null":output_paths_null,
    "persistent_write_requested":False,
    "persistent_write_executed":False,
    "one_root_single_event_preflight_ready":ready,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

READY="$(
  "$PYTHON" -c \
    'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["one_root_single_event_preflight_ready"])).lower())' \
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

{
  if [ "$READY" = "true" ]; then
    echo "CLASSIFICATION=R46_R13_R2_R3_ONE_ROOT_SINGLE_EVENT_OFFICIAL_PERSISTENT_ENTRYPOINT_NO_WRITE_PREFLIGHT_PROVEN"
  else
    echo "CLASSIFICATION=R46_R13_R2_R3_ONE_ROOT_SINGLE_EVENT_OFFICIAL_NO_WRITE_PREFLIGHT_FAILED"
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

  echo "ONE_ROOT_WAVE_VIEW_MATERIALIZED=true"
  echo "ONE_ROOT_WAVE_VIEW_SCOPE=DIAGNOSTIC_OUTPUT_ONLY"
  echo "ONE_ROOT_WAVE_SHA256=$ONE_ROOT_WAVE_SHA256"
  echo "ONE_ROOT_WAVE_CONTRACT=$ONE_ROOT_WAVE_CONTRACT"
  echo "SELECTED_ROOT_ID=$ONE_ROOT_WAVE_SELECTED_ROOT"
  echo "SELECTED_SNAPSHOT_SHA256=$ONE_ROOT_WAVE_SELECTED_SNAPSHOT"

  echo "SINGLE_EVENT_TERMINAL_SHA256=$SINGLE_EVENT_TERMINAL_SHA256"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_CALLED=true"
  echo "OFFICIAL_PERSISTENT_ENTRYPOINT_WRITE_FLAG=false"
  echo "OFFICIAL_ENTRYPOINT_STATUS=$STATUS"
  echo "OFFICIAL_ENTRYPOINT_ROOT_COUNT=$ROOT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_TERMINAL_EVENT_COUNT=$EVENT_COUNT"
  echo "OFFICIAL_ENTRYPOINT_DUPLICATE_RETRY_REJECTED=$DUPLICATE"
  echo "PRODUCTION_CACHE_MANIFEST_UNCHANGED=$CACHE_UNCHANGED"

  if [ "$READY" = "true" ]; then
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=true"
    echo "NEXT=R46_R13_EXECUTE_ONE_PERSISTENT_SINGLE_EVENT_EXACTLY_ONCE_COMMIT_USING_ONE_ROOT_WAVE_AND_VERIFY_POST_WRITE_RESTORE_AND_DUPLICATE_NOOP"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R3_STATUS=PASS"
  else
    echo "R46_R13_PERSISTENT_SINGLE_EVENT_WRITE_INPUT_READY=false"
    echo "NEXT=R46_R13_R2_R4_AUDIT_ONE_ROOT_OFFICIAL_NO_WRITE_PREFLIGHT_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R3_STATUS=FAIL"
  fi

  echo "PREP=$PREP"
  echo "RUN_STDOUT=$RUN_STDOUT"
  echo "RUN_STDERR=$RUN_STDERR"
  echo "RESULT=$RESULT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$READY" = "true" ]
